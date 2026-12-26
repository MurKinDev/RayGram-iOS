import Foundation
import RayContracts
import RayMemory

private typealias MemoryRow = [String: RaySQLValue]

extension RayDatabase {
    func createMemoryTables() throws {
        try self.execute("""
        CREATE TABLE IF NOT EXISTS memory_domains (
            id INTEGER PRIMARY KEY, profile TEXT NOT NULL, address TEXT NOT NULL,
            revision INTEGER NOT NULL, epoch TEXT NOT NULL, enabled INTEGER NOT NULL,
            model TEXT, UNIQUE(profile,address)
        );
        CREATE TABLE IF NOT EXISTS owner_facts (
            row_id INTEGER PRIMARY KEY, domain INTEGER NOT NULL REFERENCES memory_domains(id) ON DELETE CASCADE,
            id TEXT NOT NULL, canonical TEXT NOT NULL, record TEXT NOT NULL,
            UNIQUE(domain,id), UNIQUE(domain,canonical)
        );
        CREATE TRIGGER IF NOT EXISTS memory_profile_change AFTER UPDATE OF model,base_url ON profiles
        WHEN OLD.model <> NEW.model OR OLD.base_url <> NEW.base_url
        BEGIN
            UPDATE memory_domains SET model=NULL, revision=revision+1, epoch=lower(hex(randomblob(16)))
            WHERE profile=OLD.id;
        END;
        """)
        try self.ensureOwnerIndex()
    }

    func ensureOwnerIndex() throws {
        do {
            try self.execute("CREATE VIRTUAL TABLE IF NOT EXISTS owner_facts_fts USING fts5(body, tokenize='unicode61')")
        } catch let RayDatabaseError.executeFailed(_, message) where message.contains("no such module: fts5") {
            // Keep the main database accessible. Never turn a migration failure into a reset.
            return
        }
        // If a profile was deleted on a host without FTS, remove its orphaned tokens
        // before any new insert can reuse an integer rowid.
        if try !self.query("SELECT name FROM sqlite_master WHERE name='memory_index_cleanup'").isEmpty,
           try self.memorySearchAvailable() {
            try self.execute("DELETE FROM owner_facts_fts WHERE rowid IN (SELECT row_id FROM memory_index_cleanup)")
            try self.execute("DROP TABLE memory_index_cleanup")
        }
    }

    fileprivate func memorySearchAvailable() throws -> Bool {
        do {
            _ = try self.query("SELECT rowid FROM owner_facts_fts LIMIT 0")
            return true
        } catch let RayDatabaseError.prepareFailed(_, message)
            where message.contains("no such module: fts5") || message.contains("no such table: owner_facts_fts") {
            return false
        } catch let RayDatabaseError.executeFailed(_, message) where message.contains("no such module: fts5") {
            return false
        }
    }

    func deleteProfileMemory(_ profile: RayProfileID) throws {
        let binding = [RaySQLValue.text(profile.rawValue)]
        if try self.memorySearchAvailable() {
            try self.execute("DELETE FROM owner_facts_fts WHERE rowid IN (SELECT row_id FROM owner_facts JOIN memory_domains ON domain=memory_domains.id WHERE profile=?)", binding)
        } else {
            try self.execute("CREATE TABLE IF NOT EXISTS memory_index_cleanup(row_id INTEGER PRIMARY KEY)")
            try self.execute("INSERT OR IGNORE INTO memory_index_cleanup SELECT row_id FROM owner_facts JOIN memory_domains ON domain=memory_domains.id WHERE profile=?", binding)
        }
        try self.execute("DELETE FROM memory_domains WHERE profile=?", binding)
    }

    fileprivate func domainState(_ domain: RayMemoryDomain, account: RayAccountID) throws -> (Int64, RayMemoryAccess) {
        guard account == domain.accountID, !domain.profileID.rawValue.isEmpty,
              !domain.baseURL.isEmpty, !domain.baseURL.utf8.contains(0), !domain.profileID.rawValue.utf8.contains(0)
        else { throw RayMemoryError.denied }
        let bindings: [RaySQLValue] = [.text(domain.profileID.rawValue), .text(domain.baseURL)]
        let available = try self.memorySearchAvailable()
        guard let row = try self.query("SELECT * FROM memory_domains WHERE profile=? AND address=?", bindings).first else {
            return (0, RayMemoryAccess(domain: domain, revision: 0, enabled: false, model: nil, searchAvailable: available, epoch: ""))
        }
        guard let id = row["id"]?.intValue, let revision = row["revision"]?.intValue,
              let epoch = row["epoch"]?.stringValue, !epoch.isEmpty else { throw RayMemoryError.unsupported }
        return (id, RayMemoryAccess(domain: domain, revision: revision, enabled: row["enabled"]?.intValue == 1,
                                    model: row["model"]?.stringValue, searchAvailable: available, epoch: epoch))
    }

    fileprivate func checkedDomain(_ access: RayMemoryAccess, account: RayAccountID) throws -> Int64 {
        let (id, live) = try self.domainState(access.domain, account: account)
        guard live == access else { throw RayMemoryError.conflict }
        guard let raw = try self.query("SELECT base_url FROM profiles WHERE id=?", [.text(access.domain.profileID.rawValue)]).first?["base_url"]?.stringValue,
              RayEndpoint.address(raw) == access.domain.baseURL else { throw RayMemoryError.denied }
        return id
    }

    fileprivate func fact(_ row: MemoryRow) throws -> RayOwnerFact {
        guard let json = row["record"]?.stringValue,
              let fact = try? JSONDecoder().decode(RayOwnerFact.self, from: Data(json.utf8)),
              fact.formatVersion == 1, fact.origin == .owner, fact.audience == .ownerPrivate,
              fact.id == row["id"]?.stringValue else { throw RayMemoryError.unsupported }
        return fact
    }

    fileprivate func writeFact(domain: Int64, id: String, revision: Int64, created: Date, text: String, tags: [String]) throws {
        let (content, labels) = try RayMemoryText.validated(text, tags: tags)
        let canonical = RayMemoryText.canonical(content)
        guard try self.query("SELECT 1 FROM owner_facts WHERE domain=? AND canonical=?", [.int(domain), .text(canonical)]).isEmpty
        else { throw RayMemoryError.duplicate }
        let fact = RayOwnerFact(id: id, revision: revision, text: content, tags: labels, createdAt: created, updatedAt: Date())
        let record = String(decoding: try JSONEncoder().encode(fact), as: UTF8.self)
        try self.execute("INSERT INTO owner_facts(domain,id,canonical,record) VALUES(?,?,?,?)",
                         [.int(domain), .text(id), .text(canonical), .text(record)])
        let body = RayMemoryText.tokens(([content] + labels).joined(separator: " ")).joined(separator: " ")
        try self.execute("INSERT INTO owner_facts_fts(rowid,body) SELECT row_id,? FROM owner_facts WHERE domain=? AND id=?",
                         [.text(body), .int(domain), .text(id)])
    }

    fileprivate func removeFact(domain: Int64, id: String, revision: Int64) throws -> RayOwnerFact {
        guard let row = try self.query("SELECT * FROM owner_facts WHERE domain=? AND id=?", [.int(domain), .text(id)]).first,
              let rowID = row["row_id"]?.intValue else { throw RayMemoryError.conflict }
        let old = try self.fact(row)
        guard old.revision == revision else { throw RayMemoryError.conflict }
        try self.execute("DELETE FROM owner_facts_fts WHERE rowid=?", [.int(rowID)])
        try self.execute("DELETE FROM owner_facts WHERE row_id=? AND domain=?", [.int(rowID), .int(domain)])
        return old
    }
}

extension RayStorage: RayOwnerMemoryStore {
    public func memoryAccess(_ domain: RayMemoryDomain) async throws -> RayMemoryAccess {
        try self.withMemoryDatabase { try $0.domainState(domain, account: $1).1 }
    }

    public func listFacts(_ access: RayMemoryAccess) async throws -> [RayOwnerFact] {
        try self.withMemoryDatabase { db, account in
            let id = try db.checkedDomain(access, account: account)
            guard access.enabled else { throw RayMemoryError.denied }
            return try db.query("SELECT id,record FROM owner_facts WHERE domain=? ORDER BY row_id DESC", [.int(id)]).map(db.fact)
        }
    }

    public func searchFacts(_ query: String, access: RayMemoryAccess, limit: Int) async throws -> [RayOwnerFact] {
        guard limit > 0, let match = RayMemoryText.match(query) else { return [] }
        try Task.checkCancellation()
        return try self.withMemoryDatabase { db, account in
            let id = try db.checkedDomain(access, account: account)
            guard access.enabled, access.searchAvailable else { throw RayMemoryError.denied }
            let rows = try db.query("""
                SELECT f.id,f.record FROM owner_facts_fts JOIN owner_facts f ON f.row_id=owner_facts_fts.rowid
                WHERE f.domain=? AND owner_facts_fts MATCH ?
                ORDER BY bm25(owner_facts_fts),f.id LIMIT ?
                """, [.int(id), .text(match), .int(Int64(min(50, limit)))])
            try Task.checkCancellation()
            return try rows.map(db.fact)
        }
    }

    public func changeMemory(_ change: RayMemoryChange, expected: RayMemoryAccess) async throws -> RayMemoryAccess {
        try Task.checkCancellation()
        return try self.withMemoryDatabase { db, account in
            try db.transaction {
                let id = try db.checkedDomain(expected, account: account)
                var enabled = expected.enabled
                var grant = expected.model
                let domain = expected.domain
                switch change {
                case let .storage(value):
                    enabled = value
                    if !value { grant = nil }
                case let .consent(model):
                    if let model {
                        guard enabled, expected.searchAvailable, !model.isEmpty, !model.utf8.contains(0),
                              try !db.query("SELECT id FROM profiles WHERE id=? AND model=?", [.text(domain.profileID.rawValue), .text(model)]).isEmpty
                        else { throw RayMemoryError.denied }
                    }
                    grant = model
                case .clear:
                    guard expected.searchAvailable else { throw RayMemoryError.unavailable }
                    try db.execute("DELETE FROM owner_facts_fts WHERE rowid IN (SELECT row_id FROM owner_facts WHERE domain=?)", [.int(id)])
                    try db.execute("DELETE FROM owner_facts WHERE domain=?", [.int(id)])
                    grant = nil
                case .add, .replace, .forget:
                    guard enabled, expected.searchAvailable else { throw RayMemoryError.denied }
                    switch change {
                    case let .add(text, tags):
                        try db.writeFact(domain: id, id: UUID().uuidString, revision: 1, created: Date(), text: text, tags: tags)
                    case let .replace(key, revision, text, tags):
                        let old = try db.removeFact(domain: id, id: key, revision: revision)
                        try db.writeFact(domain: id, id: key, revision: old.revision + 1, created: old.createdAt, text: text, tags: tags)
                    case let .forget(key, revision):
                        _ = try db.removeFact(domain: id, id: key, revision: revision)
                    default:
                        throw RayMemoryError.unsupported
                    }
                }
                try Task.checkCancellation()
                try db.execute("""
                    INSERT INTO memory_domains(profile,address,enabled,model,revision,epoch) VALUES(?,?,?,?,?,?)
                    ON CONFLICT(profile,address) DO UPDATE SET enabled=excluded.enabled,model=excluded.model,
                        revision=excluded.revision,epoch=excluded.epoch
                    """, [.text(domain.profileID.rawValue), .text(domain.baseURL), .int(enabled ? 1 : 0),
                          grant.map(RaySQLValue.text) ?? .null, .int(expected.revision + 1), .text(UUID().uuidString)])
            }
            return try db.domainState(expected.domain, account: account).1
        }
    }
}

extension RayStorage {
    /// Called before switching to another profile. Returning to an old one requires fresh consent.
    public func revokeMemoryGrants() async throws {
        try self.withMemoryDatabase { database, _ in
            try database.execute("UPDATE memory_domains SET model=NULL, revision=revision+1, epoch=lower(hex(randomblob(16)))")
        }
    }
}
