import Foundation
import RayContracts
import RayMemory

private func archiveSearchTerms(_ query: String) -> [String] {
    var seen = Set<String>()
    var terms: [String] = []
    for token in RayMemoryText.tokens(query) {
        let clean = String(token.prefix(64))
        guard !clean.isEmpty, seen.insert(clean).inserted else { continue }
        terms.append(clean)
        if terms.count >= 16 { break }
    }
    return terms
}

private func archiveMatchExpression(_ terms: [String]) -> String? {
    guard !terms.isEmpty else { return nil }
    // Tokens consist only of letters and digits, so barewords are safe FTS5 syntax. The trailing
    // wildcard matches Russian/English inflections of the raw tokens indexed in message_archive_fts.
    return terms.map { "\"\($0)\"*" }.joined(separator: " OR ")
}

private func validateArchiveScope(_ database: RayDatabase, scope: RayArchiveScope, account: RayAccountID, requirePrefix: Bool) throws {
    guard scope.accountID == account, !scope.profileID.rawValue.isEmpty, !scope.baseURL.isEmpty,
          !scope.profileID.rawValue.utf8.contains(0), !scope.baseURL.utf8.contains(0),
          scope.sessionPrefix.count <= 160, scope.sessionPrefix.utf8.count <= 256,
          !scope.sessionPrefix.utf8.contains(0) else {
        throw RayArchiveError.denied
    }
    if requirePrefix {
        guard !scope.sessionPrefix.isEmpty else { throw RayArchiveError.denied }
    }
    guard let raw = try database.query("SELECT base_url FROM profiles WHERE id=?", [.text(scope.profileID.rawValue)]).first?["base_url"]?.stringValue,
          RayEndpoint.address(raw) == scope.baseURL else {
        throw RayArchiveError.denied
    }
}

private func archiveFTSReady(_ database: RayDatabase) throws -> Bool {
    let rows = try database.query("SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'message_archive_fts'")
    guard let sql = rows.first?["sql"]?.stringValue else { return false }
    let lower = sql.lowercased()
    return lower.contains("virtual table") && lower.contains("fts5")
}

private func archiveRecord(_ row: [String: RaySQLValue], scope: RayArchiveScope) -> RayArchiveRecord? {
    guard let rawSession = row["session_id"]?.stringValue,
          let sequence = row["seq"]?.intValue, sequence >= 0,
          let roleRaw = row["role"]?.stringValue, let role = RayRole(rawValue: roleRaw),
          let content = row["content"]?.stringValue else {
        return nil
    }
    let sessionID = RaySessionID(rawSession)
    guard scope.permits(sessionID) else { return nil }
    let createdAt = Date(timeIntervalSince1970: Double(row["created_at"]?.intValue ?? 0) / 1000.0)
    return RayArchiveRecord(
        reference: RayArchiveReference(sessionID: sessionID, sequence: RayMessageSequence(sequence)),
        sessionTitle: row["title"]?.stringValue ?? "",
        role: role,
        snippet: String(content.prefix(240)),
        createdAt: createdAt
    )
}

extension RayStorage: RayArchiveStore {
    public func containsArchiveReference(_ ref: RayArchiveReference, scope: RayArchiveScope) async throws -> Bool {
        try self.withMemoryDatabase { database, account in
            try validateArchiveScope(database, scope: scope, account: account, requirePrefix: true)
            guard scope.permits(ref.sessionID), !Task.isCancelled else { return false }
            return try !database.query("""
                SELECT 1 FROM message_archive a JOIN sessions s ON s.id=a.session_id
                WHERE a.session_id=? AND a.seq=? AND s.profile_id=? AND s.base_url=? AND s.retention='persistent'
                LIMIT 1
                """, [.text(ref.sessionID.rawValue), .int(ref.sequence.value), .text(scope.profileID.rawValue), .text(scope.baseURL)]).isEmpty
        }
    }

    public func searchRayArchive(query: String, scope: RayArchiveScope, limit: Int) async throws -> [RayArchiveRecord] {
        try Task.checkCancellation()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, limit > 0 else { return [] }
        let bounded = min(limit, 8)
        let terms = archiveSearchTerms(trimmed)
        guard !terms.isEmpty else { return [] }
        let records: [RayArchiveRecord] = try self.withMemoryDatabase { database, account in
            try validateArchiveScope(database, scope: scope, account: account, requirePrefix: true)
            let scopeBindings: [RaySQLValue] = [
                .text(scope.profileID.rawValue), .text(scope.baseURL),
                .text(scope.sessionPrefix), .text(scope.sessionPrefix)
            ]
            if try archiveFTSReady(database), let match = archiveMatchExpression(terms) {
                let rows = try database.query("""
                    SELECT a.session_id AS session_id, a.seq AS seq, a.role AS role,
                           a.content AS content, a.created_at AS created_at, s.title AS title
                    FROM message_archive_fts
                    JOIN message_archive a ON a.rowid = message_archive_fts.rowid
                    JOIN sessions s ON s.id = a.session_id
                    WHERE message_archive_fts MATCH ?
                      AND s.profile_id = ? AND s.base_url = ? AND s.retention = 'persistent'
                      AND substr(s.id, 1, length(?)) = ?
                    ORDER BY bm25(message_archive_fts), a.session_id, a.seq
                    LIMIT ?
                    """, [.text(match)] + scopeBindings + [.int(Int64(bounded))])
                return rows.compactMap { archiveRecord($0, scope: scope) }
            }
            // Hosts without FTS5 keep the plain auxiliary table; scan the scoped archive rows.
            let rows = try database.query("""
                SELECT a.session_id AS session_id, a.seq AS seq, a.role AS role,
                       a.content AS content, a.created_at AS created_at, s.title AS title
                FROM message_archive a
                JOIN sessions s ON s.id = a.session_id
                WHERE s.profile_id = ? AND s.base_url = ? AND s.retention = 'persistent'
                  AND substr(s.id, 1, length(?)) = ?
                ORDER BY a.created_at DESC, a.session_id, a.seq
                """, scopeBindings)
            var result: [RayArchiveRecord] = []
            for row in rows {
                guard let content = row["content"]?.stringValue else { continue }
                let normalized = content.precomposedStringWithCanonicalMapping.lowercased().replacingOccurrences(of: "ё", with: "е")
                guard terms.contains(where: { normalized.contains($0) }) else { continue }
                guard let record = archiveRecord(row, scope: scope) else { continue }
                result.append(record)
                if result.count >= bounded { break }
            }
            return result
        }
        try Task.checkCancellation()
        return records
    }

    public func deleteRayArchiveDerivatives(scope: RayArchiveScope) async throws {
        try Task.checkCancellation()
        try self.withMemoryDatabase { database, account in
            try validateArchiveScope(database, scope: scope, account: account, requirePrefix: false)
            let sessionFilter = "SELECT id FROM sessions WHERE profile_id = ? AND base_url = ? AND retention = 'persistent' AND (? = '' OR substr(id, 1, length(?)) = ?)"
            let filterBindings: [RaySQLValue] = [
                .text(scope.profileID.rawValue), .text(scope.baseURL),
                .text(scope.sessionPrefix), .text(scope.sessionPrefix), .text(scope.sessionPrefix)
            ]
            try database.transaction {
                try database.execute("DELETE FROM message_archive_fts WHERE rowid IN (SELECT a.rowid FROM message_archive a WHERE a.session_id IN (\(sessionFilter)))", filterBindings)
                try database.execute("DELETE FROM message_archive WHERE session_id IN (\(sessionFilter))", filterBindings)
                try database.execute("DELETE FROM session_summaries WHERE session_id IN (\(sessionFilter))", filterBindings)
            }
        }
    }
}
