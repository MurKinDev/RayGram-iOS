import Foundation
import RayContracts

public enum RayStorageError: Error, Equatable, Sendable {
    case database(RayDatabaseError)
    case keychain(RayKeychainError)
    case invalidRecord(String)
    case keyUnavailable
    case accountDirectoryUnavailable

    public var safeMessage: String {
        switch self {
        case let .database(error): return error.safeMessage
        case let .keychain(error):
            switch error {
            case .missingKeyForExistingDatabase: return "the database key is missing; the file was kept"
            case let .unavailable(status): return "the keychain is unavailable (\(status))"
            case let .writeFailed(status): return "the keychain rejected the key (\(status))"
            case .corruptKey: return "the stored database key is corrupt"
            }
        case let .invalidRecord(field): return "stored record is not valid: \(field)"
        case .keyUnavailable: return "database key is unavailable"
        case .accountDirectoryUnavailable: return "account directory is unavailable"
        }
    }
}

/// One SQLCipher database per account. The v9 schema keeps Pulse, analysis branches, skills, people, owner facts, profiles (without secrets), sessions
/// scoped to a profile and API address, full message history plus active-window/archive indexes,
/// turns, tool-call accounting and the durable effect journal, effect claims and approval cards.
///
/// All access is serialized by one lock: the single-writer rule is enforced here. The lock is taken
/// only inside synchronous helpers, never directly from an async context.
public final class RayStorage: RayConversationStore, RayProfileStore, RayEffectJournalStore, RayApprovalStore, @unchecked Sendable {
    public static let schemaVersion = 9

    private let accountID: RayAccountID
    private let database: RayDatabase
    private let lock = NSLock()

    // MARK: - Lifecycle

    public static func databaseURL(accountID: RayAccountID, basePath: String) -> URL {
        return URL(fileURLWithPath: basePath, isDirectory: true)
            .appendingPathComponent("raykit", isDirectory: true)
            .appendingPathComponent(accountID.rawValue, isDirectory: true)
            .appendingPathComponent("ray.sqlite", isDirectory: false)
    }

    public static func open(accountID: RayAccountID, basePath: String) throws -> RayStorage {
        let url = self.databaseURL(accountID: accountID, basePath: basePath)
        let databaseExists = FileManager.default.fileExists(atPath: url.path)
        let key: Data
        do {
            key = try RayKeychain.databaseKey(account: accountID, databaseExists: databaseExists)
        } catch let error as RayKeychainError {
            throw RayStorageError.keychain(error)
        }
        return try self.open(accountID: accountID, basePath: basePath, key: key)
    }

    /// Test seam: opens with an explicit key. The keychain is not touched.
    public static func open(accountID: RayAccountID, basePath: String, key: Data) throws -> RayStorage {
        guard key.count == 48 else {
            throw RayStorageError.keychain(.corruptKey)
        }
        let url = self.databaseURL(accountID: accountID, basePath: basePath)
        let directory = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: nil)
            #if os(iOS)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: directory.path)
            #endif
        } catch {
            throw RayStorageError.accountDirectoryUnavailable
        }
        let hexKey = key.map { String(format: "%02x", $0) }.joined()
        let database: RayDatabase
        do {
            database = try RayDatabase(path: url.path, hexKey: hexKey)
        } catch let error as RayDatabaseError {
            throw RayStorageError.database(error)
        }
        let storage = RayStorage(accountID: accountID, database: database)
        try storage.migrate()
        return storage
    }

    private init(accountID: RayAccountID, database: RayDatabase) {
        self.accountID = accountID
        self.database = database
    }

    public func close() {
        self.locked {
            self.database.close()
        }
    }

    /// Removes the database, its WAL side files and the account's keychain items. Called when the
    /// Telegram account is removed.
    public static func removeAllData(accountID: RayAccountID, basePath: String, profileIDs: [RayProfileID], addresses: [String]) {
        let url = self.databaseURL(accountID: accountID, basePath: basePath)
        let directory = url.deletingLastPathComponent()
        try? FileManager.default.removeItem(at: directory)
        RayKeychain.deleteAccount(accountID, profileIDs: profileIDs, addresses: addresses)
    }

    func withMemoryDatabase<T>(_ body: (RayDatabase, RayAccountID) throws -> T) rethrows -> T {
        try self.locked { try body(self.database, self.accountID) }
    }

    // MARK: - Schema and migrations

    private func migrate() throws {
        try self.locked {
            let version = try self.database.readUserVersion()
            if version > RayStorage.schemaVersion {
                throw RayDatabaseError.executeFailed(code: 0, message: "database schema is newer than this build")
            }
            if version == 0 {
                if try self.hasExistingTables() {
                    try self.migrateSchema()
                } else {
                    try self.createCurrentSchema()
                }
            } else if version < RayStorage.schemaVersion {
                try self.migrateSchema()
            } else {
                // A database may have been created on a build without FTS5.
                try self.database.transaction { try self.database.ensureOwnerIndex() }
            }
            // Recovery also runs when a caller explicitly invokes markInterruptedJournalEntries().
            try self.performRecovery()
        }
    }

    private func hasExistingTables() throws -> Bool {
        let rows = try self.database.query(
            "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' LIMIT 1"
        )
        return !rows.isEmpty
    }

    private func createCurrentSchema() throws {
        try self.database.transaction {
            try self.database.execute("""
            CREATE TABLE IF NOT EXISTS profiles (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                base_url TEXT NOT NULL,
                model TEXT NOT NULL,
                streaming INTEGER NOT NULL,
                tools_mode TEXT NOT NULL,
                temperature REAL,
                max_output_tokens INTEGER,
                system_prompt TEXT NOT NULL,
                max_iterations INTEGER NOT NULL,
                is_local INTEGER NOT NULL,
                created_at INTEGER NOT NULL,
                updated_at INTEGER NOT NULL
            )
            """)
            try self.database.execute("""
            CREATE TABLE IF NOT EXISTS sessions (
                id TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                retention TEXT NOT NULL,
                created_at INTEGER NOT NULL,
                updated_at INTEGER NOT NULL,
                profile_id TEXT,
                base_url TEXT
            )
            """)
            try self.database.execute("""
            CREATE TABLE IF NOT EXISTS messages (
                session_id TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
                seq INTEGER NOT NULL,
                role TEXT NOT NULL,
                blocks TEXT NOT NULL,
                created_at INTEGER NOT NULL,
                active INTEGER NOT NULL DEFAULT 1,
                compacted INTEGER NOT NULL DEFAULT 0,
                is_summary INTEGER NOT NULL DEFAULT 0,
                order_key INTEGER NOT NULL DEFAULT 0,
                PRIMARY KEY (session_id, seq)
            )
            """)
            try self.database.execute("""
            CREATE TABLE IF NOT EXISTS turns (
                id TEXT PRIMARY KEY,
                session_id TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
                status TEXT NOT NULL,
                started_at INTEGER NOT NULL DEFAULT 0,
                finished_at INTEGER,
                failure_code TEXT,
                state_version INTEGER NOT NULL DEFAULT 0
            )
            """)
            try self.createToolCallsTable()
            try self.createV4Tables()
            try self.database.createMemoryTables()
            try self.database.createPeopleTables()
            try self.database.createSkillTables()
            try self.database.createBranchTable()
            try self.database.createPulseTable()
            try self.database.execute("CREATE INDEX IF NOT EXISTS idx_messages_session_seq ON messages(session_id, seq)")
            try self.database.execute("CREATE INDEX IF NOT EXISTS idx_messages_active_order ON messages(session_id, active, order_key)")
            try self.database.execute("CREATE INDEX IF NOT EXISTS idx_turns_session ON turns(session_id)")
            try self.database.setUserVersion(RayStorage.schemaVersion)
        }
    }

    private func migrateSchema() throws {
        try self.database.transaction {
            // Legacy v1/v2 test databases may only contain sessions, turns and tool_calls.
            try self.database.execute("""
            CREATE TABLE IF NOT EXISTS profiles (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                base_url TEXT NOT NULL,
                model TEXT NOT NULL,
                streaming INTEGER NOT NULL,
                tools_mode TEXT NOT NULL,
                temperature REAL,
                max_output_tokens INTEGER,
                system_prompt TEXT NOT NULL,
                max_iterations INTEGER NOT NULL,
                is_local INTEGER NOT NULL,
                created_at INTEGER NOT NULL,
                updated_at INTEGER NOT NULL
            )
            """)
            try self.database.execute("""
            CREATE TABLE IF NOT EXISTS sessions (
                id TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                retention TEXT NOT NULL,
                created_at INTEGER NOT NULL,
                updated_at INTEGER NOT NULL,
                profile_id TEXT,
                base_url TEXT
            )
            """)
            _ = try self.ensureColumn(table: "sessions", column: "profile_id", definition: "TEXT")
            _ = try self.ensureColumn(table: "sessions", column: "base_url", definition: "TEXT")

            try self.database.execute("""
            CREATE TABLE IF NOT EXISTS messages (
                session_id TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
                seq INTEGER NOT NULL,
                role TEXT NOT NULL,
                blocks TEXT NOT NULL,
                created_at INTEGER NOT NULL,
                active INTEGER NOT NULL DEFAULT 1,
                compacted INTEGER NOT NULL DEFAULT 0,
                is_summary INTEGER NOT NULL DEFAULT 0,
                order_key INTEGER NOT NULL DEFAULT 0,
                PRIMARY KEY (session_id, seq)
            )
            """)
            _ = try self.ensureColumn(table: "messages", column: "active", definition: "INTEGER NOT NULL DEFAULT 1")
            _ = try self.ensureColumn(table: "messages", column: "compacted", definition: "INTEGER NOT NULL DEFAULT 0")
            _ = try self.ensureColumn(table: "messages", column: "is_summary", definition: "INTEGER NOT NULL DEFAULT 0")
            let addedOrderKey = try self.ensureColumn(table: "messages", column: "order_key", definition: "INTEGER NOT NULL DEFAULT 0")
            if addedOrderKey {
                try self.database.execute("UPDATE messages SET order_key = seq WHERE order_key = 0")
            }

            try self.database.execute("""
            CREATE TABLE IF NOT EXISTS turns (
                id TEXT PRIMARY KEY,
                session_id TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
                status TEXT NOT NULL,
                started_at INTEGER NOT NULL DEFAULT 0,
                finished_at INTEGER,
                failure_code TEXT,
                state_version INTEGER NOT NULL DEFAULT 0
            )
            """)
            _ = try self.ensureColumn(table: "turns", column: "started_at", definition: "INTEGER NOT NULL DEFAULT 0")
            _ = try self.ensureColumn(table: "turns", column: "finished_at", definition: "INTEGER")
            _ = try self.ensureColumn(table: "turns", column: "failure_code", definition: "TEXT")
            _ = try self.ensureColumn(table: "turns", column: "state_version", definition: "INTEGER NOT NULL DEFAULT 0")

            let existingToolColumns = try self.tableColumns("tool_calls")
            if !existingToolColumns.isEmpty && !existingToolColumns.contains("iteration") {
                // Legacy v1/v2 tool_calls had a different primary key and no iteration column.
                // Rebuild losslessly, preserving the legacy session id when it was recorded.
                let hasSessionColumn = existingToolColumns.contains("session_id")
                let startedExpression = existingToolColumns.contains("started_at") ? "COALESCE(t.started_at, 0)" : "0"
                let finishedExpression = existingToolColumns.contains("finished_at") ? "t.finished_at" : "NULL"
                let sessionExpression = hasSessionColumn ? "COALESCE(t.session_id, s.session_id)" : "s.session_id"
                try self.database.execute("DROP INDEX IF EXISTS idx_tool_calls_session")
                try self.database.execute("ALTER TABLE tool_calls RENAME TO previous_tool_calls")
                try self.createToolCallsTable()
                try self.database.execute("""
                INSERT INTO tool_calls (id, session_id, turn_id, iteration, name, arguments_digest, status, started_at, finished_at)
                SELECT t.id, \(sessionExpression), t.turn_id, 0, t.name, t.arguments_digest, t.status, \(startedExpression), \(finishedExpression)
                FROM previous_tool_calls t JOIN turns s ON s.id = t.turn_id
                """)
                try self.database.execute("DROP TABLE previous_tool_calls")
            }

            try self.createToolCallsTable()

            try self.createV4Tables()
            try self.database.createMemoryTables()
            try self.database.createPeopleTables()
            try self.database.createSkillTables()
            try self.database.createBranchTable()
            try self.database.createPulseTable()
            try self.database.execute("CREATE INDEX IF NOT EXISTS idx_messages_session_seq ON messages(session_id, seq)")
            try self.database.execute("CREATE INDEX IF NOT EXISTS idx_messages_active_order ON messages(session_id, active, order_key)")
            try self.database.execute("CREATE INDEX IF NOT EXISTS idx_turns_session ON turns(session_id)")
            try self.database.setUserVersion(RayStorage.schemaVersion)
        }
    }

    private func createToolCallsTable() throws {
        try self.database.execute("""
        CREATE TABLE IF NOT EXISTS tool_calls (
            id TEXT NOT NULL,
            session_id TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
            turn_id TEXT NOT NULL REFERENCES turns(id) ON DELETE CASCADE,
            iteration INTEGER NOT NULL,
            name TEXT NOT NULL,
            arguments_digest TEXT NOT NULL,
            status TEXT NOT NULL,
            started_at INTEGER NOT NULL,
            finished_at INTEGER,
            PRIMARY KEY (turn_id, iteration, id)
        )
        """)
        try self.database.execute("CREATE INDEX IF NOT EXISTS idx_tool_calls_session ON tool_calls(session_id)")
    }

    private func createV4Tables() throws {
        try self.createToolCallsTable()
        try self.database.execute("""
        CREATE TABLE IF NOT EXISTS session_summaries (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            session_id TEXT NOT NULL,
            summary TEXT NOT NULL,
            summary_sequence INTEGER NOT NULL,
            compacted_through INTEGER NOT NULL,
            archived_count INTEGER NOT NULL,
            created_at INTEGER NOT NULL
        )
        """)
        try self.database.execute("CREATE INDEX IF NOT EXISTS idx_session_summaries_session ON session_summaries(session_id)")
        try self.database.execute("""
        CREATE TABLE IF NOT EXISTS message_archive (
            session_id TEXT NOT NULL,
            seq INTEGER NOT NULL,
            role TEXT NOT NULL,
            content TEXT NOT NULL,
            created_at INTEGER NOT NULL,
            PRIMARY KEY (session_id, seq)
        )
        """)
        do {
        try self.database.execute("""
        CREATE VIRTUAL TABLE IF NOT EXISTS message_archive_fts USING fts5(
            session_id UNINDEXED,
            seq UNINDEXED,
            content,
            tokenize='unicode61'
        )
        """)
        } catch let RayDatabaseError.executeFailed(_, message) where message.contains("no such module: fts5") {
            // Archive search already uses message_archive. Keep its auxiliary writes working
            // on a new database without the optional FTS module.
            try self.database.execute("CREATE TABLE IF NOT EXISTS message_archive_fts(session_id TEXT, seq INTEGER, content TEXT)")
        }
        try self.database.execute("""
        CREATE TABLE IF NOT EXISTS ray_tool_journal (
            turn_id TEXT NOT NULL,
            iteration INTEGER NOT NULL,
            call_id TEXT NOT NULL,
            session_id TEXT NOT NULL,
            effect_key_storage TEXT,
            status TEXT NOT NULL,
            started_at INTEGER NOT NULL,
            entry_json TEXT NOT NULL,
            PRIMARY KEY (turn_id, iteration, call_id)
        )
        """)
        try self.database.execute("CREATE INDEX IF NOT EXISTS idx_ray_tool_journal_session ON ray_tool_journal(session_id)")
        try self.database.execute("CREATE INDEX IF NOT EXISTS idx_ray_tool_journal_effect ON ray_tool_journal(effect_key_storage)")
        try self.database.execute("""
        CREATE TABLE IF NOT EXISTS ray_effect_claims (
            storage_key TEXT PRIMARY KEY,
            call_id TEXT NOT NULL,
            session_id TEXT NOT NULL,
            turn_id TEXT NOT NULL,
            iteration INTEGER NOT NULL,
            claimed_at INTEGER NOT NULL
        )
        """)
        try self.database.execute("CREATE INDEX IF NOT EXISTS idx_ray_effect_claims_call ON ray_effect_claims(turn_id, iteration, call_id)")
        try self.database.execute("CREATE INDEX IF NOT EXISTS idx_ray_effect_claims_session ON ray_effect_claims(session_id)")
        try self.database.execute("""
        CREATE TABLE IF NOT EXISTS approvals (
            id TEXT PRIMARY KEY,
            session_id TEXT NOT NULL,
            state TEXT NOT NULL,
            version INTEGER NOT NULL,
            created_at INTEGER NOT NULL,
            record_json TEXT NOT NULL
        )
        """)
        try self.database.execute("CREATE INDEX IF NOT EXISTS idx_approvals_session ON approvals(session_id)")
        try self.database.execute("CREATE INDEX IF NOT EXISTS idx_approvals_state ON approvals(state)")
    }

    private func tableColumns(_ table: String) throws -> Set<String> {
        let rows = try self.database.query("PRAGMA table_info(\(table))")
        return Set(rows.compactMap { $0["name"]?.stringValue })
    }

    private func ensureColumn(table: String, column: String, definition: String) throws -> Bool {
        let columns = try self.tableColumns(table)
        guard !columns.contains(column) else { return false }
        try self.database.execute("ALTER TABLE \(table) ADD COLUMN \(column) \(definition)")
        return true
    }

    // MARK: - Recovery

    /// Recovery runs only when no live runner owns the database. Stored previews can
    /// survive for history, but a decision must never resume a dead runner.
    public func markInterruptedJournalEntries() async throws {
        try self.locked {
            try self.performRecovery()
        }
    }

    private func performRecovery() throws {
        try self.database.transaction {
            try self.database.execute("UPDATE ray_branches SET state='interrupted' WHERE state IN ('queued','running')")
            try self.database.interruptPulse()
            let now = Date()
            let nowMs = self.milliseconds(now)
            // Legacy compatibility rows.
            try self.database.execute(
                "UPDATE tool_calls SET status = 'interrupted', finished_at = COALESCE(finished_at, ?) WHERE status = 'started'",
                [.int(nowMs)]
            )
            try self.database.execute(
                "UPDATE turns SET status = 'interrupted', finished_at = COALESCE(finished_at, ?) WHERE status IN ('running', 'waiting_approval')",
                [.int(nowMs)]
            )

            let journalRows = try self.database.query("SELECT turn_id, iteration, call_id, entry_json FROM ray_tool_journal")
            for row in journalRows {
                guard let json = row["entry_json"]?.stringValue, var entry = self.decodeJSON(RayToolJournalEntry.self, from: json) else {
                    if let turnID = row["turn_id"]?.stringValue,
                       let iteration = row["iteration"]?.intValue,
                       let callID = row["call_id"]?.stringValue {
                        try self.database.execute(
                            "UPDATE ray_tool_journal SET status = 'interrupted' WHERE turn_id = ? AND iteration = ? AND call_id = ?",
                            [.text(turnID), .int(iteration), .text(callID)]
                        )
                    }
                    continue
                }
                let claimed = try self.claimExists(turnID: entry.turnID, iteration: entry.iteration, callID: entry.callID)
                var changed = false
                if entry.effectClass.isMutating {
                    let isNonTerminal: Bool
                    switch entry.status {
                    case .started, .gated, .approved:
                        isNonTerminal = true
                    case .ok, .error, .timeout, .denied, .interrupted, .blocked, .unavailable:
                        isNonTerminal = false
                    }
                    if entry.status == .started || (claimed && isNonTerminal) {
                        if let key = entry.effectKey {
                            try self.ensureClaim(for: entry, storageKey: key.storageKey)
                        }
                        entry.status = .interrupted
                        entry.receipt = .uncertain
                        if entry.finishedAt == nil {
                            entry.finishedAt = now
                        }
                        changed = true
                    }
                } else if entry.status == .started {
                    entry.status = .interrupted
                    if entry.finishedAt == nil {
                        entry.finishedAt = now
                    }
                    changed = true
                }
                if changed {
                    try self.updateJournalRow(entry)
                }
            }

            let approvalRows = try self.database.query("SELECT id, record_json FROM approvals WHERE state = 'pending'")
            for row in approvalRows {
                guard let json = row["record_json"]?.stringValue, var record = self.decodeJSON(RayApprovalRecord.self, from: json) else {
                    if let id = row["id"]?.stringValue {
                        try self.database.execute(
                            "UPDATE approvals SET state = 'withdrawn', version = version + 1 WHERE id = ? AND state = 'pending'",
                            [.text(id)]
                        )
                    }
                    continue
                }
                let previousVersion = record.version
                record.state = .withdrawn
                record.decision = .withdraw
                record.decidedBy = "recovery"
                record.decidedAt = now
                record.version = previousVersion + 1
                let updatedJSON = try self.encodeJSON(record)
                try self.database.execute(
                    "UPDATE approvals SET state = 'withdrawn', version = ?, record_json = ? WHERE id = ? AND version = ?",
                    [
                        .int(Int64(record.version)),
                        .text(updatedJSON),
                        .text(record.id.rawValue),
                        .int(Int64(previousVersion))
                    ]
                )
            }
        }
    }

    private func claimExists(turnID: RayTurnID, iteration: Int, callID: RayToolCallID) throws -> Bool {
        let rows = try self.database.query(
            "SELECT 1 AS found FROM ray_effect_claims WHERE turn_id = ? AND iteration = ? AND call_id = ? LIMIT 1",
            [.text(turnID.rawValue), .int(Int64(iteration)), .text(callID.rawValue)]
        )
        return !rows.isEmpty
    }

    /// Recovery-only safety net: a mutation row that was already started before a crash blocks
    /// its effect key even if it was written through an ordinary journal save. This is not used
    /// by `saveToolJournalEntry`; ordinary writes never create claims.
    private func ensureClaim(for entry: RayToolJournalEntry, storageKey: String) throws {
        let existing = try self.database.query("""
        SELECT 1 AS found FROM ray_effect_claims
        WHERE storage_key = ? OR (turn_id = ? AND iteration = ? AND call_id = ?)
        LIMIT 1
        """, [
            .text(storageKey),
            .text(entry.turnID.rawValue),
            .int(Int64(entry.iteration)),
            .text(entry.callID.rawValue)
        ])
        guard existing.isEmpty else { return }
        try self.database.execute("""
        INSERT INTO ray_effect_claims (storage_key, call_id, session_id, turn_id, iteration, claimed_at)
        VALUES (?, ?, ?, ?, ?, ?)
        """, [
            .text(storageKey),
            .text(entry.callID.rawValue),
            .text(entry.sessionID.rawValue),
            .text(entry.turnID.rawValue),
            .int(Int64(entry.iteration)),
            .int(self.milliseconds(Date()))
        ])
    }

    private func updateJournalRow(_ entry: RayToolJournalEntry) throws {
        let json = try self.encodeJSON(entry)
        let keyStorage: RaySQLValue = entry.effectKey.map { RaySQLValue.text($0.storageKey) } ?? RaySQLValue.null
        try self.database.execute("""
        UPDATE ray_tool_journal
        SET session_id = ?, effect_key_storage = ?, status = ?, started_at = ?, entry_json = ?
        WHERE turn_id = ? AND iteration = ? AND call_id = ?
        """, [
            .text(entry.sessionID.rawValue),
            keyStorage,
            .text(entry.status.rawValue),
            .int(self.milliseconds(entry.startedAt)),
            .text(json),
            .text(entry.turnID.rawValue),
            .int(Int64(entry.iteration)),
            .text(entry.callID.rawValue)
        ])
    }

    // MARK: - Profiles

    public func listProfiles() async throws -> [RayProfile] {
        return try self.locked {
            let rows = try self.database.query("SELECT * FROM profiles ORDER BY created_at ASC")
            return rows.compactMap { self.profile(from: $0) }
        }
    }

    public func profile(id: RayProfileID) async throws -> RayProfile? {
        return try self.locked {
            let rows = try self.database.query("SELECT * FROM profiles WHERE id = ?", [.text(id.rawValue)])
            return rows.first.flatMap { self.profile(from: $0) }
        }
    }

    public func saveProfile(_ profile: RayProfile) async throws {
        try self.locked {
            let now = self.milliseconds(Date())
            try self.database.execute("""
            INSERT INTO profiles (id, name, base_url, model, streaming, tools_mode, temperature, max_output_tokens, system_prompt, max_iterations, is_local, created_at, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                name = excluded.name,
                base_url = excluded.base_url,
                model = excluded.model,
                streaming = excluded.streaming,
                tools_mode = excluded.tools_mode,
                temperature = excluded.temperature,
                max_output_tokens = excluded.max_output_tokens,
                system_prompt = excluded.system_prompt,
                max_iterations = excluded.max_iterations,
                is_local = excluded.is_local,
                updated_at = excluded.updated_at
            """, [
                .text(profile.id.rawValue),
                .text(profile.name),
                .text(profile.baseURL),
                .text(profile.model),
                .int(profile.streaming ? 1 : 0),
                .text(profile.toolsMode.rawValue),
                profile.temperature.map { RaySQLValue.double($0) } ?? RaySQLValue.null,
                profile.maxOutputTokens.map { RaySQLValue.int(Int64($0)) } ?? RaySQLValue.null,
                .text(profile.systemPrompt),
                .int(Int64(profile.maxIterations)),
                .int(profile.isLocal ? 1 : 0),
                .int(now),
                .int(now)
            ])
        }
    }

    public func deleteProfile(id: RayProfileID) async throws {
        try self.locked {
            try self.database.transaction {
                try self.database.deleteProfileMemory(id)
                try self.database.execute("DELETE FROM profiles WHERE id = ?", [.text(id.rawValue)])
            }
        }
    }

    private func profile(from row: [String: RaySQLValue]) -> RayProfile? {
        guard
            let id = row["id"]?.stringValue,
            let name = row["name"]?.stringValue,
            let baseURL = row["base_url"]?.stringValue,
            let model = row["model"]?.stringValue,
            let systemPrompt = row["system_prompt"]?.stringValue
        else {
            return nil
        }
        let streaming = (row["streaming"]?.intValue ?? 0) != 0
        let toolsMode = RayToolsMode(rawValue: row["tools_mode"]?.stringValue ?? "") ?? .auto
        let temperature = row["temperature"]?.doubleValue
        let maxOutputTokens = row["max_output_tokens"]?.intValue.map { Int($0) }
        let maxIterations = Int(row["max_iterations"]?.intValue ?? 20)
        let isLocal = (row["is_local"]?.intValue ?? 0) != 0
        return RayProfile(id: RayProfileID(id), name: name, baseURL: baseURL, model: model, streaming: streaming, toolsMode: toolsMode, temperature: temperature, maxOutputTokens: maxOutputTokens, systemPrompt: systemPrompt, maxIterations: maxIterations, isLocal: isLocal)
    }

    // MARK: - Sessions

    public func createSession(_ session: RaySession) async throws {
        try self.locked {
            try self.database.execute("""
            INSERT INTO sessions (id, title, retention, created_at, updated_at, profile_id, base_url)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                title = excluded.title,
                retention = excluded.retention,
                updated_at = excluded.updated_at
            """, [
                .text(session.id.rawValue),
                .text(session.title),
                .text(session.retention.rawValue),
                .int(self.milliseconds(session.createdAt)),
                .int(self.milliseconds(session.updatedAt)),
                session.profileID.map { RaySQLValue.text($0.rawValue) } ?? RaySQLValue.null,
                session.baseURL.map { RaySQLValue.text($0) } ?? RaySQLValue.null
            ])
        }
    }

    public func listSessions() async throws -> [RaySession] {
        return try self.locked {
            let rows = try self.database.query("""
            SELECT s.id, s.title, s.retention, s.created_at, s.updated_at, s.profile_id, s.base_url,
                   (SELECT count(*) FROM messages m WHERE m.session_id = s.id) AS message_count
            FROM sessions s ORDER BY s.updated_at DESC
            """)
            return rows.compactMap { self.session(from: $0, messageCount: true) }
        }
    }

    public func listSessions(profileID: RayProfileID, baseURL: String) async throws -> [RaySession] {
        return try self.locked {
            let rows = try self.database.query("""
            SELECT s.id, s.title, s.retention, s.created_at, s.updated_at, s.profile_id, s.base_url,
                   (SELECT count(*) FROM messages m WHERE m.session_id = s.id) AS message_count
            FROM sessions s WHERE s.profile_id = ? AND s.base_url = ? ORDER BY s.updated_at DESC
            """, [.text(profileID.rawValue), .text(baseURL)])
            return rows.compactMap { self.session(from: $0, messageCount: true) }
        }
    }

    public func session(id: RaySessionID) async throws -> RaySession? {
        return try self.locked {
            let rows = try self.database.query("SELECT * FROM sessions WHERE id = ?", [.text(id.rawValue)])
            return rows.first.flatMap { self.session(from: $0, messageCount: false) }
        }
    }

    private func session(from row: [String: RaySQLValue], messageCount: Bool) -> RaySession? {
        guard let id = row["id"]?.stringValue, let title = row["title"]?.stringValue else { return nil }
        let retention = RayRetention(rawValue: row["retention"]?.stringValue ?? "") ?? .persistent
        let profileID = row["profile_id"]?.stringValue.map { RayProfileID($0) }
        let baseURL = row["base_url"]?.stringValue
        return RaySession(
            id: RaySessionID(id),
            title: title,
            createdAt: Date(timeIntervalSince1970: Double(row["created_at"]?.intValue ?? 0) / 1000.0),
            updatedAt: Date(timeIntervalSince1970: Double(row["updated_at"]?.intValue ?? 0) / 1000.0),
            retention: retention,
            messageCount: messageCount ? Int(row["message_count"]?.intValue ?? 0) : 0,
            profileID: profileID,
            baseURL: baseURL
        )
    }

    public func deleteSession(id: RaySessionID) async throws {
        try self.locked {
            try self.database.transaction {
                try self.deleteArchiveRows(sessionID: id)
                try self.database.execute("DELETE FROM session_summaries WHERE session_id = ?", [.text(id.rawValue)])
                try self.database.execute("DELETE FROM approvals WHERE session_id = ?", [.text(id.rawValue)])
                try self.database.execute("DELETE FROM ray_effect_claims WHERE session_id = ?", [.text(id.rawValue)])
                try self.database.execute("DELETE FROM ray_tool_journal WHERE session_id = ?", [.text(id.rawValue)])
                try self.database.execute("DELETE FROM tool_calls WHERE session_id = ?", [.text(id.rawValue)])
                try self.database.execute("DELETE FROM messages WHERE session_id = ?", [.text(id.rawValue)])
                try self.database.execute("DELETE FROM turns WHERE session_id = ?", [.text(id.rawValue)])
                try self.database.execute("DELETE FROM sessions WHERE id = ?", [.text(id.rawValue)])
            }
        }
    }

    public func deleteAllSessions() async throws {
        try self.locked {
            try self.database.transaction {
                let archiveRows = try self.database.query("SELECT rowid FROM message_archive")
                for row in archiveRows {
                    if let rowid = row["rowid"]?.intValue {
                        try self.database.execute("DELETE FROM message_archive_fts WHERE rowid = ?", [.int(rowid)])
                    }
                }
                try self.database.execute("DELETE FROM message_archive")
                try self.database.execute("DELETE FROM session_summaries")
                try self.database.execute("DELETE FROM approvals")
                try self.database.execute("DELETE FROM ray_effect_claims")
                try self.database.execute("DELETE FROM ray_tool_journal")
                try self.database.execute("DELETE FROM tool_calls")
                try self.database.execute("DELETE FROM messages")
                try self.database.execute("DELETE FROM turns")
                try self.database.execute("DELETE FROM sessions")
            }
        }
    }

    public func renameSession(id: RaySessionID, title: String) async throws {
        try self.locked {
            try self.database.execute("UPDATE sessions SET title = ?, updated_at = ? WHERE id = ?", [
                .text(title),
                .int(self.milliseconds(Date())),
                .text(id.rawValue)
            ])
        }
    }

    // MARK: - Messages and active window

    public func appendMessage(_ message: RayMessage, to sessionID: RaySessionID) async throws {
        try self.locked {
            let blocks = try self.encodeBlocks(message.blocks)
            try self.database.transaction {
                let nextRows = try self.database.query(
                    "SELECT COALESCE(MAX(order_key), -1) + 1 AS next_key FROM messages WHERE session_id = ?",
                    [.text(sessionID.rawValue)]
                )
                let orderKey = nextRows.first?["next_key"]?.intValue ?? 0
                try self.database.execute("""
                INSERT INTO messages (session_id, seq, role, blocks, created_at, active, compacted, is_summary, order_key)
                VALUES (?, ?, ?, ?, ?, 1, 0, 0, ?)
                """, [
                    .text(sessionID.rawValue),
                    .int(message.sequence.value),
                    .text(message.role.rawValue),
                    .text(blocks),
                    .int(self.milliseconds(message.createdAt)),
                    .int(orderKey)
                ])
                try self.database.execute("UPDATE sessions SET updated_at = ? WHERE id = ?", [
                    .int(self.milliseconds(message.createdAt)),
                    .text(sessionID.rawValue)
                ])
            }
        }
    }

    public func messages(in sessionID: RaySessionID) async throws -> [RayMessage] {
        return try self.locked {
            let rows = try self.database.query(
                "SELECT seq, role, blocks, created_at FROM messages WHERE session_id = ? ORDER BY seq ASC",
                [.text(sessionID.rawValue)]
            )
            return self.decodeMessages(rows)
        }
    }

    public func contextMessages(in sessionID: RaySessionID) async throws -> [RayMessage] {
        return try self.locked {
            let rows = try self.database.query(
                "SELECT seq, role, blocks, created_at FROM messages WHERE session_id = ? AND active = 1 ORDER BY order_key ASC, seq ASC",
                [.text(sessionID.rawValue)]
            )
            return self.decodeMessages(rows)
        }
    }

    public func applyCompaction(_ commit: RayCompactionCommit) async throws -> Bool {
        try self.locked {
            var committed = false
            try self.database.transaction {
                let activeRows = try self.database.query(
                    "SELECT seq, role, blocks, created_at FROM messages WHERE session_id = ? AND active = 1 ORDER BY order_key ASC, seq ASC",
                    [.text(commit.sessionID.rawValue)]
                )
                guard activeRows.count == commit.expectedActiveCount else {
                    return
                }
                let activeMessages = self.decodeMessages(activeRows)
                guard activeMessages.count == activeRows.count else {
                    return
                }
                let activeSeqs: [Int64] = activeMessages.map { $0.sequence.value }
                let archiveSeqs: [Int64] = commit.archiveMessages.map { $0.sequence.value }
                guard !archiveSeqs.isEmpty else {
                    return
                }
                guard Set(archiveSeqs).count == archiveSeqs.count else {
                    return
                }
                guard let start = activeSeqs.firstIndex(of: archiveSeqs[0]) else {
                    return
                }
                let end = start + archiveSeqs.count
                guard end <= activeSeqs.count else {
                    return
                }
                guard Array(activeSeqs[start ..< end]) == archiveSeqs else {
                    return
                }
                guard commit.compactedThrough.value == archiveSeqs[archiveSeqs.count - 1] else {
                    return
                }
                let canonicalArchive = Array(activeMessages[start ..< end])
                for (stored, supplied) in zip(canonicalArchive, commit.archiveMessages) {
                    guard stored.sequence == supplied.sequence, stored.role == supplied.role, stored.blocks == supplied.blocks else {
                        return
                    }
                }
                let summarySeq = commit.summaryMessage.sequence.value
                let maxRows = try self.database.query(
                    "SELECT COALESCE(MAX(seq), -1) AS max_seq FROM messages WHERE session_id = ?",
                    [.text(commit.sessionID.rawValue)]
                )
                let maxSeq = maxRows.first?["max_seq"]?.intValue ?? -1
                guard summarySeq > maxSeq else {
                    return
                }
                let summaryBlocks = try self.encodeBlocks(commit.summaryMessage.blocks)

                for seq in archiveSeqs {
                    try self.database.execute(
                        "UPDATE messages SET active = 0, compacted = 1 WHERE session_id = ? AND seq = ? AND active = 1",
                        [.text(commit.sessionID.rawValue), .int(seq)]
                    )
                }
                let insertOrder = activeSeqs.count + 1
                try self.database.execute("""
                INSERT INTO messages (session_id, seq, role, blocks, created_at, active, compacted, is_summary, order_key)
                VALUES (?, ?, ?, ?, ?, 1, 0, 1, ?)
                """, [
                    .text(commit.sessionID.rawValue),
                    .int(summarySeq),
                    .text(commit.summaryMessage.role.rawValue),
                    .text(summaryBlocks),
                    .int(self.milliseconds(commit.summaryMessage.createdAt)),
                    .int(Int64(insertOrder))
                ])

                var orderedActive: [Int64] = Array(activeSeqs[0 ..< start])
                orderedActive.append(summarySeq)
                orderedActive.append(contentsOf: activeSeqs[end...])
                for (index, seq) in orderedActive.enumerated() {
                    try self.database.execute(
                        "UPDATE messages SET order_key = ? WHERE session_id = ? AND seq = ?",
                        [.int(Int64(index)), .text(commit.sessionID.rawValue), .int(seq)]
                    )
                }

                for message in canonicalArchive {
                    try self.upsertArchive(
                        sessionID: commit.sessionID,
                        sequence: message.sequence,
                        role: message.role,
                        content: self.searchableText(of: message),
                        createdAt: message.createdAt
                    )
                }
                try self.upsertArchive(
                    sessionID: commit.sessionID,
                    sequence: commit.summaryMessage.sequence,
                    role: commit.summaryMessage.role,
                    content: commit.summaryText,
                    createdAt: commit.summaryMessage.createdAt
                )
                try self.database.execute("""
                INSERT INTO session_summaries (session_id, summary, summary_sequence, compacted_through, archived_count, created_at)
                VALUES (?, ?, ?, ?, ?, ?)
                """, [
                    .text(commit.sessionID.rawValue),
                    .text(commit.summaryText),
                    .int(summarySeq),
                    .int(commit.compactedThrough.value),
                    .int(Int64(archiveSeqs.count)),
                    .int(self.milliseconds(commit.summaryMessage.createdAt))
                ])
                try self.database.execute(
                    "UPDATE sessions SET updated_at = MAX(updated_at, ?) WHERE id = ?",
                    [.int(self.milliseconds(commit.summaryMessage.createdAt)), .text(commit.sessionID.rawValue)]
                )
                committed = true
            }
            return committed
        }
    }

    public func searchArchive(sessionID: RaySessionID, query: String, limit: Int) async throws -> [RayArchiveHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, limit > 0 else {
            return []
        }
        let needle = trimmed.lowercased()
        return try self.locked {
            let rows = try self.database.query(
                "SELECT seq, role, content, created_at FROM message_archive WHERE session_id = ? ORDER BY rowid ASC",
                [.text(sessionID.rawValue)]
            )
            var hits: [RayArchiveHit] = []
            for row in rows {
                guard
                    let seq = row["seq"]?.intValue,
                    let roleRaw = row["role"]?.stringValue,
                    let role = RayRole(rawValue: roleRaw),
                    let content = row["content"]?.stringValue,
                    content.lowercased().contains(needle)
                else {
                    continue
                }
                let createdAt = Date(timeIntervalSince1970: Double(row["created_at"]?.intValue ?? 0) / 1000.0)
                hits.append(RayArchiveHit(
                    sessionID: sessionID,
                    sequence: RayMessageSequence(seq),
                    role: role,
                    snippet: String(content.prefix(240)),
                    createdAt: createdAt
                ))
            }
            if hits.count > limit {
                hits = Array(hits.suffix(limit))
            }
            return hits
        }
    }

    public func messageCount(in sessionID: RaySessionID) async throws -> Int {
        return try self.locked {
            let rows = try self.database.query("SELECT count(*) AS n FROM messages WHERE session_id = ?", [.text(sessionID.rawValue)])
            return Int(rows.first?["n"]?.intValue ?? 0)
        }
    }

    private func decodeMessages(_ rows: [[String: RaySQLValue]]) -> [RayMessage] {
        return rows.compactMap { row in
            guard
                let seq = row["seq"]?.intValue,
                let roleRaw = row["role"]?.stringValue,
                let role = RayRole(rawValue: roleRaw),
                let blocksRaw = row["blocks"]?.stringValue,
                let blocksData = blocksRaw.data(using: .utf8),
                let blocks = try? JSONDecoder().decode([RayContentBlock].self, from: blocksData)
            else {
                return nil
            }
            let createdAt = Date(timeIntervalSince1970: Double(row["created_at"]?.intValue ?? 0) / 1000.0)
            return RayMessage(sequence: RayMessageSequence(seq), role: role, blocks: blocks, createdAt: createdAt)
        }
    }

    private func encodeBlocks(_ blocks: [RayContentBlock]) throws -> String {
        let data = try JSONEncoder().encode(blocks)
        guard let string = String(data: data, encoding: .utf8) else {
            throw RayStorageError.invalidRecord("blocks")
        }
        return string
    }

    private func searchableText(of message: RayMessage) -> String {
        var parts: [String] = []
        for block in message.blocks {
            switch block {
            case let .text(value):
                if !value.isEmpty {
                    parts.append(value)
                }
            case let .toolResult(result):
                if !result.output.isEmpty {
                    parts.append(result.output)
                }
            case .reasoning, .toolCall:
                break
            }
        }
        return parts.joined(separator: "\n")
    }

    private func upsertArchive(sessionID: RaySessionID, sequence: RayMessageSequence, role: RayRole, content: String, createdAt: Date) throws {
        let createdAtMs = self.milliseconds(createdAt)
        let existing = try self.database.query(
            "SELECT rowid FROM message_archive WHERE session_id = ? AND seq = ?",
            [.text(sessionID.rawValue), .int(sequence.value)]
        )
        if let rowid = existing.first?["rowid"]?.intValue {
            try self.database.execute(
                "UPDATE message_archive SET role = ?, content = ?, created_at = ? WHERE session_id = ? AND seq = ?",
                [.text(role.rawValue), .text(content), .int(createdAtMs), .text(sessionID.rawValue), .int(sequence.value)]
            )
            try self.database.execute("DELETE FROM message_archive_fts WHERE rowid = ?", [.int(rowid)])
            try self.database.execute(
                "INSERT INTO message_archive_fts (rowid, session_id, seq, content) VALUES (?, ?, ?, ?)",
                [.int(rowid), .text(sessionID.rawValue), .int(sequence.value), .text(content)]
            )
        } else {
            try self.database.execute(
                "INSERT INTO message_archive (session_id, seq, role, content, created_at) VALUES (?, ?, ?, ?, ?)",
                [.text(sessionID.rawValue), .int(sequence.value), .text(role.rawValue), .text(content), .int(createdAtMs)]
            )
            let inserted = try self.database.query("SELECT last_insert_rowid() AS rowid")
            let rowid = inserted.first?["rowid"]?.intValue ?? 0
            try self.database.execute(
                "INSERT INTO message_archive_fts (rowid, session_id, seq, content) VALUES (?, ?, ?, ?)",
                [.int(rowid), .text(sessionID.rawValue), .int(sequence.value), .text(content)]
            )
        }
    }

    private func deleteArchiveRows(sessionID: RaySessionID) throws {
        let existing = try self.database.query(
            "SELECT rowid FROM message_archive WHERE session_id = ?",
            [.text(sessionID.rawValue)]
        )
        for row in existing {
            if let rowid = row["rowid"]?.intValue {
                try self.database.execute("DELETE FROM message_archive_fts WHERE rowid = ?", [.int(rowid)])
            }
        }
        try self.database.execute("DELETE FROM message_archive WHERE session_id = ?", [.text(sessionID.rawValue)])
    }

    // MARK: - Turns and tool calls

    public func createTurn(_ turn: RayTurn) async throws {
        try self.locked {
            try self.database.execute(
                "INSERT OR IGNORE INTO turns (id, session_id, status, started_at, finished_at, failure_code, state_version) VALUES (?, ?, ?, ?, ?, ?, ?)",
                [
                    .text(turn.id.rawValue),
                    .text(turn.sessionID.rawValue),
                    .text(turn.status.rawValue),
                    .int(self.milliseconds(turn.startedAt)),
                    turn.finishedAt.map { RaySQLValue.int(self.milliseconds($0)) } ?? RaySQLValue.null,
                    turn.failureCode.map { RaySQLValue.text($0) } ?? RaySQLValue.null,
                    .int(Int64(turn.stateVersion))
                ]
            )
        }
    }

    public func updateTurn(_ turn: RayTurn) async throws {
        try self.locked {
            try self.database.execute("""
            INSERT INTO turns (id, session_id, status, started_at, finished_at, failure_code, state_version)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                status = excluded.status,
                finished_at = excluded.finished_at,
                failure_code = excluded.failure_code,
                state_version = excluded.state_version
            """, [
                .text(turn.id.rawValue),
                .text(turn.sessionID.rawValue),
                .text(turn.status.rawValue),
                .int(self.milliseconds(turn.startedAt)),
                turn.finishedAt.map { RaySQLValue.int(self.milliseconds($0)) } ?? RaySQLValue.null,
                turn.failureCode.map { RaySQLValue.text($0) } ?? RaySQLValue.null,
                .int(Int64(turn.stateVersion))
            ])
        }
    }

    public func openTurns() async throws -> [RayTurn] {
        return try self.locked {
            let rows = try self.database.query("SELECT * FROM turns WHERE status IN ('running', 'waiting_approval')")
            return rows.compactMap { row in
                guard let id = row["id"]?.stringValue, let sessionID = row["session_id"]?.stringValue, let statusRaw = row["status"]?.stringValue, let status = RayTurnStatus(rawValue: statusRaw) else {
                    return nil
                }
                let started = Date(timeIntervalSince1970: Double(row["started_at"]?.intValue ?? 0) / 1000.0)
                let finished = row["finished_at"]?.intValue.map { Date(timeIntervalSince1970: Double($0) / 1000.0) }
                return RayTurn(
                    id: RayTurnID(id),
                    sessionID: RaySessionID(sessionID),
                    status: status,
                    startedAt: started,
                    finishedAt: finished,
                    failureCode: row["failure_code"]?.stringValue,
                    stateVersion: Int(row["state_version"]?.intValue ?? 0)
                )
            }
        }
    }

    public func recordToolCall(_ record: RayToolCallRecord) async throws {
        try self.locked {
            try self.database.execute("""
            INSERT INTO tool_calls (id, session_id, turn_id, iteration, name, arguments_digest, status, started_at, finished_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(turn_id, iteration, id) DO UPDATE SET
                session_id = excluded.session_id,
                name = excluded.name,
                arguments_digest = excluded.arguments_digest,
                status = excluded.status,
                finished_at = excluded.finished_at
            """, [
                .text(record.callID.rawValue),
                .text(record.sessionID.rawValue),
                .text(record.turnID.rawValue),
                .int(Int64(record.iteration)),
                .text(record.name),
                .text(record.argumentsDigest),
                .text(record.status.rawValue),
                .int(self.milliseconds(record.startedAt)),
                record.finishedAt.map { RaySQLValue.int(self.milliseconds($0)) } ?? RaySQLValue.null
            ])
        }
    }

    public func updateToolCall(_ record: RayToolCallRecord) async throws {
        try await self.recordToolCall(record)
    }

    public func toolCalls(in turnID: RayTurnID) async throws -> [RayToolCallRecord] {
        return try self.locked {
            let rows = try self.database.query("SELECT * FROM tool_calls WHERE turn_id = ? ORDER BY iteration, started_at", [.text(turnID.rawValue)])
            return rows.compactMap { row in
                guard
                    let id = row["id"]?.stringValue,
                    let sessionID = row["session_id"]?.stringValue,
                    let name = row["name"]?.stringValue,
                    let digest = row["arguments_digest"]?.stringValue,
                    let statusRaw = row["status"]?.stringValue
                else {
                    return nil
                }
                return RayToolCallRecord(
                    callID: RayToolCallID(id),
                    sessionID: RaySessionID(sessionID),
                    turnID: turnID,
                    iteration: Int(row["iteration"]?.intValue ?? 0),
                    name: name,
                    argumentsDigest: digest,
                    status: RayToolResultStatus(rawValue: statusRaw) ?? .error,
                    startedAt: Date(timeIntervalSince1970: Double(row["started_at"]?.intValue ?? 0) / 1000.0),
                    finishedAt: row["finished_at"]?.intValue.map { Date(timeIntervalSince1970: Double($0) / 1000.0) }
                )
            }
        }
    }

    public func toolCallCount(in sessionID: RaySessionID) async throws -> Int {
        return try self.locked {
            let rows = try self.database.query("SELECT count(*) AS n FROM tool_calls WHERE session_id = ?", [.text(sessionID.rawValue)])
            return Int(rows.first?["n"]?.intValue ?? 0)
        }
    }

    // MARK: - Effect journal

    public func reserveEffect(_ entry: RayToolJournalEntry) async throws -> Bool {
        guard let key = entry.effectKey else {
            throw RayStorageError.invalidRecord("effectKey")
        }
        let storageKey = key.storageKey
        var startedEntry = entry
        startedEntry.status = .started
        return try self.locked {
            var claimed = false
            try self.database.transaction {
                let priorClaims = try self.database.query("""
                SELECT storage_key FROM ray_effect_claims
                WHERE storage_key = ? OR (turn_id = ? AND iteration = ? AND call_id = ?)
                LIMIT 1
                """, [
                    .text(storageKey),
                    .text(startedEntry.turnID.rawValue),
                    .int(Int64(startedEntry.iteration)),
                    .text(startedEntry.callID.rawValue)
                ])
                if !priorClaims.isEmpty {
                    return
                }
                let existingRows = try self.database.query(
                    "SELECT effect_key_storage FROM ray_tool_journal WHERE turn_id = ? AND iteration = ? AND call_id = ?",
                    [.text(startedEntry.turnID.rawValue), .int(Int64(startedEntry.iteration)), .text(startedEntry.callID.rawValue)]
                )
                if let existingKey = existingRows.first?["effect_key_storage"]?.stringValue, !existingKey.isEmpty, existingKey != storageKey {
                    throw RayStorageError.invalidRecord("effectKey")
                }
                try self.database.execute("""
                INSERT INTO ray_effect_claims (storage_key, call_id, session_id, turn_id, iteration, claimed_at)
                VALUES (?, ?, ?, ?, ?, ?)
                """, [
                    .text(storageKey),
                    .text(startedEntry.callID.rawValue),
                    .text(startedEntry.sessionID.rawValue),
                    .text(startedEntry.turnID.rawValue),
                    .int(Int64(startedEntry.iteration)),
                    .int(self.milliseconds(Date()))
                ])
                let json = try self.encodeJSON(startedEntry)
                if existingRows.isEmpty {
                    try self.database.execute("""
                    INSERT INTO ray_tool_journal (turn_id, iteration, call_id, session_id, effect_key_storage, status, started_at, entry_json)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                    """, [
                        .text(startedEntry.turnID.rawValue),
                        .int(Int64(startedEntry.iteration)),
                        .text(startedEntry.callID.rawValue),
                        .text(startedEntry.sessionID.rawValue),
                        .text(storageKey),
                        .text(startedEntry.status.rawValue),
                        .int(self.milliseconds(startedEntry.startedAt)),
                        .text(json)
                    ])
                } else {
                    try self.updateJournalRow(startedEntry)
                }
                claimed = true
            }
            return claimed
        }
    }

    public func saveToolJournalEntry(_ entry: RayToolJournalEntry) async throws {
        try self.locked {
            try self.database.transaction {
                let existingRows = try self.database.query(
                    "SELECT effect_key_storage, session_id, entry_json FROM ray_tool_journal WHERE turn_id = ? AND iteration = ? AND call_id = ?",
                    [.text(entry.turnID.rawValue), .int(Int64(entry.iteration)), .text(entry.callID.rawValue)]
                )
                let callClaims = try self.database.query(
                    "SELECT storage_key, session_id FROM ray_effect_claims WHERE turn_id = ? AND iteration = ? AND call_id = ?",
                    [.text(entry.turnID.rawValue), .int(Int64(entry.iteration)), .text(entry.callID.rawValue)]
                )
                if let row = existingRows.first, let storedSession = row["session_id"]?.stringValue, storedSession != entry.sessionID.rawValue {
                    throw RayStorageError.invalidRecord("sessionID")
                }
                if let row = existingRows.first,
                   let existingJSON = row["entry_json"]?.stringValue,
                   let existing = self.decodeJSON(RayToolJournalEntry.self, from: existingJSON),
                   existing.status == .interrupted,
                   existing.receipt == .uncertain,
                   entry.status != .interrupted || entry.receipt != .uncertain {
                    throw RayStorageError.invalidRecord("status")
                }
                if let claim = callClaims.first {
                    guard let claimedKey = claim["storage_key"]?.stringValue,
                          let incomingKey = entry.effectKey?.storageKey,
                          incomingKey == claimedKey else {
                        throw RayStorageError.invalidRecord("effectKey")
                    }
                    if let claimedSession = claim["session_id"]?.stringValue, claimedSession != entry.sessionID.rawValue {
                        throw RayStorageError.invalidRecord("sessionID")
                    }
                }
                let json = try self.encodeJSON(entry)
                let keyStorage: RaySQLValue = entry.effectKey.map { RaySQLValue.text($0.storageKey) } ?? RaySQLValue.null
                if existingRows.isEmpty {
                    try self.database.execute("""
                    INSERT INTO ray_tool_journal (turn_id, iteration, call_id, session_id, effect_key_storage, status, started_at, entry_json)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                    """, [
                        .text(entry.turnID.rawValue),
                        .int(Int64(entry.iteration)),
                        .text(entry.callID.rawValue),
                        .text(entry.sessionID.rawValue),
                        keyStorage,
                        .text(entry.status.rawValue),
                        .int(self.milliseconds(entry.startedAt)),
                        .text(json)
                    ])
                } else {
                    try self.updateJournalRow(entry)
                }
            }
        }
    }

    public func toolJournalEntry(callID: RayToolCallID, turnID: RayTurnID, iteration: Int) async throws -> RayToolJournalEntry? {
        return try self.locked {
            let rows = try self.database.query(
                "SELECT entry_json FROM ray_tool_journal WHERE turn_id = ? AND iteration = ? AND call_id = ?",
                [.text(turnID.rawValue), .int(Int64(iteration)), .text(callID.rawValue)]
            )
            guard let json = rows.first?["entry_json"]?.stringValue else {
                return nil
            }
            return self.decodeJSON(RayToolJournalEntry.self, from: json)
        }
    }

    public func effectJournalEntry(for key: RayEffectKey) async throws -> RayToolJournalEntry? {
        let storageKey = key.storageKey
        return try self.locked {
            let claimRows = try self.database.query(
                "SELECT call_id, turn_id, iteration FROM ray_effect_claims WHERE storage_key = ?",
                [.text(storageKey)]
            )
            if let claim = claimRows.first,
               let callID = claim["call_id"]?.stringValue,
               let turnID = claim["turn_id"]?.stringValue,
               let iteration = claim["iteration"]?.intValue {
                let journalRows = try self.database.query(
                    "SELECT entry_json FROM ray_tool_journal WHERE turn_id = ? AND iteration = ? AND call_id = ?",
                    [.text(turnID), .int(iteration), .text(callID)]
                )
                if let json = journalRows.first?["entry_json"]?.stringValue {
                    return self.decodeJSON(RayToolJournalEntry.self, from: json)
                }
            }
            let rows = try self.database.query(
                "SELECT entry_json FROM ray_tool_journal WHERE effect_key_storage = ? ORDER BY started_at DESC LIMIT 1",
                [.text(storageKey)]
            )
            guard let json = rows.first?["entry_json"]?.stringValue else {
                return nil
            }
            return self.decodeJSON(RayToolJournalEntry.self, from: json)
        }
    }

    public func journalEntries(in sessionID: RaySessionID) async throws -> [RayToolJournalEntry] {
        return try self.locked {
            let rows = try self.database.query(
                "SELECT entry_json FROM ray_tool_journal WHERE session_id = ? ORDER BY started_at ASC, turn_id ASC, iteration ASC, call_id ASC",
                [.text(sessionID.rawValue)]
            )
            return rows.compactMap { row in
                guard let json = row["entry_json"]?.stringValue else { return nil }
                return self.decodeJSON(RayToolJournalEntry.self, from: json)
            }
        }
    }

    // MARK: - Approvals

    public func saveApproval(_ record: RayApprovalRecord, expectedVersion: Int?) async throws -> Bool {
        try self.locked {
            var saved = false
            try self.database.transaction {
                let existingRows = try self.database.query(
                    "SELECT version FROM approvals WHERE id = ?",
                    [.text(record.id.rawValue)]
                )
                if let expectedVersion {
                    guard
                        let row = existingRows.first,
                        let currentVersion = row["version"]?.intValue,
                        currentVersion == Int64(expectedVersion),
                        record.version > expectedVersion
                    else {
                        return
                    }
                } else {
                    guard existingRows.isEmpty else {
                        return
                    }
                }
                let stored = try self.approvalForStorage(record)
                let json = try self.encodeJSON(stored)
                let createdAtMs = self.milliseconds(stored.createdAt)
                if existingRows.isEmpty {
                    try self.database.execute("""
                    INSERT INTO approvals (id, session_id, state, version, created_at, record_json)
                    VALUES (?, ?, ?, ?, ?, ?)
                    """, [
                        .text(stored.id.rawValue),
                        .text(stored.binding.sessionID.rawValue),
                        .text(stored.state.rawValue),
                        .int(Int64(stored.version)),
                        .int(createdAtMs),
                        .text(json)
                    ])
                } else {
                    try self.database.execute("""
                    UPDATE approvals SET session_id = ?, state = ?, version = ?, created_at = ?, record_json = ?
                    WHERE id = ? AND version = ?
                    """, [
                        .text(stored.binding.sessionID.rawValue),
                        .text(stored.state.rawValue),
                        .int(Int64(stored.version)),
                        .int(createdAtMs),
                        .text(json),
                        .text(stored.id.rawValue),
                        .int(Int64(expectedVersion ?? 0))
                    ])
                }
                saved = true
            }
            return saved
        }
    }

    public func approval(id: RayApprovalID) async throws -> RayApprovalRecord? {
        return try self.locked {
            let rows = try self.database.query(
                "SELECT record_json FROM approvals WHERE id = ?",
                [.text(id.rawValue)]
            )
            guard let json = rows.first?["record_json"]?.stringValue else {
                return nil
            }
            return self.decodeJSON(RayApprovalRecord.self, from: json)
        }
    }

    public func pendingApprovals() async throws -> [RayApprovalRecord] {
        return try self.locked {
            let rows = try self.database.query(
                "SELECT record_json FROM approvals WHERE state = 'pending' ORDER BY created_at ASC, id ASC"
            )
            return rows.compactMap { row in
                guard let json = row["record_json"]?.stringValue else { return nil }
                return self.decodeJSON(RayApprovalRecord.self, from: json)
            }
        }
    }

    public func approvals(in sessionID: RaySessionID) async throws -> [RayApprovalRecord] {
        return try self.locked {
            let rows = try self.database.query(
                "SELECT record_json FROM approvals WHERE session_id = ? ORDER BY created_at ASC, id ASC",
                [.text(sessionID.rawValue)]
            )
            return rows.compactMap { row in
                guard let json = row["record_json"]?.stringValue else { return nil }
                return self.decodeJSON(RayApprovalRecord.self, from: json)
            }
        }
    }

    public func deleteApprovals(in sessionID: RaySessionID) async throws {
        try self.locked {
            try self.database.execute(
                "DELETE FROM approvals WHERE session_id = ?",
                [.text(sessionID.rawValue)]
            )
        }
    }

    private func approvalForStorage(_ record: RayApprovalRecord) throws -> RayApprovalRecord {
        let rows = try self.database.query(
            "SELECT retention FROM sessions WHERE id = ?",
            [.text(record.binding.sessionID.rawValue)]
        )
        let retention: RayRetention?
        if let rawRetention = rows.first?["retention"]?.stringValue {
            retention = RayRetention(rawValue: rawRetention)
        } else {
            retention = nil
        }
        let ephemeral = retention == nil || retention == .ephemeral
        guard ephemeral else {
            return record
        }
        // Ephemeral sessions have no row on disk. Keep only metadata/digests and a neutral subject;
        // the preview and arguments (full text, chat titles, recipient names) never reach storage.
        return RayApprovalRecord(
            id: record.id,
            binding: record.binding,
            subject: "[redacted]",
            preview: nil,
            arguments: nil,
            createdAt: record.createdAt,
            deadline: record.deadline,
            state: record.state,
            decision: record.decision,
            decidedBy: record.decidedBy,
            decidedAt: record.decidedAt,
            version: record.version
        )
    }

    // MARK: - Helpers

    private func milliseconds(_ date: Date) -> Int64 {
        return Int64(date.timeIntervalSince1970 * 1000.0)
    }

    private func encodeJSON<T: Encodable>(_ value: T) throws -> String {
        let data = try JSONEncoder().encode(value)
        guard let string = String(data: data, encoding: .utf8) else {
            throw RayStorageError.invalidRecord("json")
        }
        return string
    }

    private func decodeJSON<T: Decodable>(_ type: T.Type, from string: String) -> T? {
        guard let data = string.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        self.lock.lock()
        defer { self.lock.unlock() }
        return try body()
    }
}
