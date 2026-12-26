import Foundation
import RayContracts

extension RayDatabase {
    func createPeopleTables() throws {
        try execute("""
            CREATE TABLE IF NOT EXISTS ray_people (
                peer INTEGER PRIMARY KEY CHECK(peer != 0), payload BLOB NOT NULL
            );
            CREATE TABLE IF NOT EXISTS ray_observations (
                id TEXT NOT NULL UNIQUE, peer INTEGER NOT NULL REFERENCES ray_people(peer) ON DELETE CASCADE,
                payload BLOB NOT NULL
            );
            CREATE INDEX IF NOT EXISTS ray_observation_peer ON ray_observations(peer);
            CREATE TABLE IF NOT EXISTS ray_agreements (
                id TEXT NOT NULL UNIQUE, peer INTEGER NOT NULL REFERENCES ray_people(peer) ON DELETE CASCADE,
                author TEXT NOT NULL, status TEXT NOT NULL, payload BLOB NOT NULL
            );
            CREATE INDEX IF NOT EXISTS ray_agreement_peer ON ray_agreements(peer, author, status);
            """)
    }
}

private func payload<T: Encodable>(_ value: T) throws -> RaySQLValue {
    .blob(try JSONEncoder().encode(value))
}

private func decodePeopleRow<T: Decodable>(_ row: [String: RaySQLValue]) throws -> T {
    guard case let .blob(data)? = row["payload"] else { throw RayPeopleError.invalid }
    return try JSONDecoder().decode(T.self, from: data)
}

private func checkedText(_ text: String, max: Int = 1024) throws -> String {
    let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.isEmpty, value.utf8.count <= max * 4, value.count <= max,
          !value.utf8.contains(0) else { throw RayPeopleError.invalid }
    return value
}

private func card(_ db: RayDatabase, _ peer: Int64) throws -> RayPerson? {
    guard let row = try db.query("SELECT payload FROM ray_people WHERE peer=?", [.int(peer)]).first else { return nil }
    let result: RayPerson = try decodePeopleRow(row)
    guard result.peerID == peer else { throw RayPeopleError.invalid }
    return result
}

private func saveCard(_ db: RayDatabase, _ person: RayPerson) throws {
    // REPLACE would delete the previous row and cascade to its agreements.
    try db.execute("""
        INSERT INTO ray_people(peer,payload) VALUES(?,?)
        ON CONFLICT(peer) DO UPDATE SET payload=excluded.payload
        """, [.int(person.peerID), try payload(person)])
}

private func permittedPeers(_ scope: RayPeopleScope) throws -> String {
    guard !scope.allowedPeerIDs.isEmpty, scope.allowedPeerIDs.count <= 512,
          !scope.allowedPeerIDs.contains(0) else { throw RayPeopleError.denied }
    // Only canonical Int64 literals can enter this list.
    return scope.allowedPeerIDs.map { String($0) }.joined(separator: ",")
}

private func checkedAgreement(_ row: [String: RaySQLValue], _ scope: RayPeopleScope) throws -> RayAgreement {
    let value: RayAgreement = try decodePeopleRow(row)
    guard let peer = row["peer"]?.intValue, scope.permits(peer),
          value.id == row["id"]?.stringValue, value.author.rawValue == row["author"]?.stringValue,
          value.status.rawValue == row["status"]?.stringValue,
          value.authorPeerID == (value.author == .owner ? nil : peer),
          value.recipientPeerID == (value.author == .owner ? peer : nil),
          let source = value.source, source.accountID == scope.accountID, source.peerID == peer,
          source.messageID > 0 else { throw RayPeopleError.denied }
    return value
}

extension RayStorage: RayPeopleStore {
    private func withPeople<T>(_ scope: RayPeopleScope, peer: Int64? = nil, _ body: (RayDatabase) throws -> T) throws -> T {
        try withMemoryDatabase { db, account in
            try Task.checkCancellation()
            guard scope.accountID == account, !scope.allowedPeerIDs.isEmpty,
                  peer.map(scope.permits) ?? true else { throw RayPeopleError.denied }
            return try body(db)
        }
    }

    public func people(scope: RayPeopleScope, limit: Int) async throws -> [RayPerson] {
        try withPeople(scope) { db in
            try db.query("SELECT * FROM ray_people WHERE peer IN (\(try permittedPeers(scope))) ORDER BY peer LIMIT ?",
                         [.int(Int64(max(0, min(limit, 512))))]).map { row in
                let person: RayPerson = try decodePeopleRow(row)
                guard person.peerID == row["peer"]?.intValue else { throw RayPeopleError.invalid }
                return person
            }
        }
    }

    public func person(peerID: Int64, scope: RayPeopleScope) async throws -> RayPerson? {
        try withPeople(scope, peer: peerID) { try card($0, peerID) }
    }

    public func upsertPerson(peerID: Int64, displayName: String?, username: String?, scope: RayPeopleScope) async throws -> RayPerson {
        try withPeople(scope, peer: peerID) { db in
            var person = try card(db, peerID) ?? RayPerson(peerID: peerID, updatedAt: Date())
            person.displayName = try displayName.map { try checkedText($0, max: 256) }
            person.username = try username.map { try checkedText($0, max: 64) }
            person.updatedAt = Date()
            try saveCard(db, person)
            return person
        }
    }

    public func replaceAliases(peerID: Int64, aliases: [String], scope: RayPeopleScope) async throws -> RayPerson {
        try withPeople(scope, peer: peerID) { db in
            guard var person = try card(db, peerID) else { throw RayPeopleError.conflict }
            guard aliases.count <= 16 else { throw RayPeopleError.invalid }
            var seen = Set<String>()
            person.aliases = try aliases.map { raw in
                let name = try checkedText(raw, max: 80)
                guard !name.hasPrefix("@"), Int64(name) == nil,
                      seen.insert(name.lowercased()).inserted else { throw RayPeopleError.invalid }
                return name
            }
            person.updatedAt = Date()
            try saveCard(db, person)
            return person
        }
    }

    public func deletePerson(peerID: Int64, scope: RayPeopleScope) async throws {
        try withPeople(scope, peer: peerID) { try $0.execute("DELETE FROM ray_people WHERE peer=?", [.int(peerID)]) }
    }

    public func observations(peerID: Int64, scope: RayPeopleScope) async throws -> [RayPersonObservation] {
        try withPeople(scope, peer: peerID) { db in
            try db.query("SELECT * FROM ray_observations WHERE peer=? ORDER BY rowid DESC LIMIT 20", [.int(peerID)]).map { row in
                let observation: RayPersonObservation = try decodePeopleRow(row)
                guard observation.peerID == peerID, observation.id == row["id"]?.stringValue,
                      observation.source.accountID == scope.accountID, observation.source.peerID == peerID else { throw RayPeopleError.invalid }
                return observation
            }
        }
    }

    public func setObservationsEnabled(_ enabled: Bool, peerID: Int64, scope: RayPeopleScope) async throws {
        try withPeople(scope, peer: peerID) { db in
            guard var person = try card(db, peerID) else { throw RayPeopleError.conflict }
            person.observationsEnabled = enabled
            try saveCard(db, person)
        }
    }

    public func addObservation(source: RayTelegramMessageRef, text: String, kind: RayObservationKind, scope: RayPeopleScope) async throws -> RayPersonObservation? {
        let peerID = source.peerID
        return try withPeople(scope, peer: peerID) { db in
            guard var person = try card(db, peerID), person.observationsEnabled,
                  source.accountID == scope.accountID, source.namespace == 0, source.messageID > 0,
                  source.threadID == nil, kind != .ownerCorrection else { throw RayPeopleError.denied }
            guard source.messageID > (person.lastObservedMessageID ?? 0) else { return nil }
            person.lastObservedMessageID = source.messageID
            let item = RayPersonObservation(id: UUID().uuidString, peerID: peerID, text: try checkedText(text), kind: kind, source: source, createdAt: Date())
            try db.transaction {
                try saveCard(db, person)
                try db.execute("INSERT INTO ray_observations VALUES(?,?,?)", [.text(item.id), .int(peerID), try payload(item)])
                try db.execute("""
                    DELETE FROM ray_observations WHERE peer=? AND rowid NOT IN
                    (SELECT rowid FROM ray_observations WHERE peer=? ORDER BY rowid DESC LIMIT 20)
                    """, [.int(peerID), .int(peerID)])
            }
            return item
        }
    }

    public func correctObservation(_ item: RayPersonObservation, text: String, scope: RayPeopleScope) async throws {
        try withPeople(scope, peer: item.peerID) { db in
            let keys: [RaySQLValue] = [.text(try checkedText(item.id, max: 64)), .int(item.peerID)]
            guard item.source.accountID == scope.accountID, item.source.peerID == item.peerID,
                  let row = try db.query("SELECT payload FROM ray_observations WHERE id=? AND peer=?", keys).first else {
                throw RayPeopleError.conflict
            }
            let current: RayPersonObservation = try decodePeopleRow(row)
            guard current == item else { throw RayPeopleError.conflict }
            let updated = RayPersonObservation(id: item.id, peerID: item.peerID, text: try checkedText(text),
                                               kind: .ownerCorrection, source: item.source, createdAt: item.createdAt)
            try db.execute("UPDATE ray_observations SET payload=? WHERE id=? AND peer=?", [try payload(updated)] + keys)
        }
    }

    public func deleteObservation(id: String, peerID: Int64, scope: RayPeopleScope) async throws {
        try withPeople(scope, peer: peerID) { db in
            try db.execute("DELETE FROM ray_observations WHERE peer=? AND id=?", [.int(peerID), .text(try checkedText(id, max: 64))])
        }
    }

    public func agreements(scope: RayPeopleScope, author: RayAgreementAuthor?, status: RayAgreementStatus?, peerID: Int64?, limit: Int) async throws -> [RayAgreement] {
        try withPeople(scope, peer: peerID) { db in
            var sql = "SELECT * FROM ray_agreements WHERE peer IN (\(try permittedPeers(scope)))"
            var args: [RaySQLValue] = []
            if let peerID { sql += " AND peer=?"; args.append(.int(peerID)) }
            if let author { sql += " AND author=?"; args.append(.text(author.rawValue)) }
            if let status { sql += " AND status=?"; args.append(.text(status.rawValue)) }
            args.append(.int(Int64(max(0, min(limit, 100)))))
            return try db.query(sql + " ORDER BY rowid DESC LIMIT ?", args).map { try checkedAgreement($0, scope) }
        }
    }

    public func addAgreement(text: String, author: RayAgreementAuthor, authorPeerID: Int64?, recipientPeerID: Int64?, dueAt: Date?, source: RayTelegramMessageRef?, scope: RayPeopleScope) async throws -> RayAgreement {
        guard let source, source.accountID == scope.accountID, source.messageID > 0, source.namespace == 0,
              source.threadID == nil, authorPeerID == (author == .owner ? nil : source.peerID),
              recipientPeerID == (author == .owner ? source.peerID : nil) else { throw RayPeopleError.denied }
        return try withPeople(scope, peer: source.peerID) { db in
            guard try card(db, source.peerID) != nil else { throw RayPeopleError.conflict }
            let now = Date()
            let value = RayAgreement(id: UUID().uuidString, text: try checkedText(text), author: author,
                                     authorPeerID: authorPeerID, recipientPeerID: recipientPeerID, dueAt: dueAt,
                                     source: source, createdAt: now, updatedAt: now, revision: 1)
            try db.execute("INSERT INTO ray_agreements VALUES(?,?,?,?,?)",
                           [.text(value.id), .int(source.peerID), .text(author.rawValue), .text(value.status.rawValue), try payload(value)])
            return value
        }
    }

    public func updateAgreement(id: String, revision: Int64, text: String, dueAt: Date?, status: RayAgreementStatus, scope: RayPeopleScope) async throws -> RayAgreement {
        try withPeople(scope) { db in
            guard let row = try db.query("SELECT * FROM ray_agreements WHERE id=? AND peer IN (\(try permittedPeers(scope)))",
                                         [.text(try checkedText(id, max: 64))]).first else { throw RayPeopleError.conflict }
            let old = try checkedAgreement(row, scope)
            guard old.revision == revision, revision < Int64.max, old.id == id else { throw RayPeopleError.conflict }
            let value = RayAgreement(id: id, text: try checkedText(text), author: old.author, authorPeerID: old.authorPeerID,
                                     recipientPeerID: old.recipientPeerID, dueAt: dueAt, status: status, source: old.source,
                                     createdAt: old.createdAt, updatedAt: Date(), revision: revision + 1)
            try db.execute("UPDATE ray_agreements SET status=?,payload=? WHERE id=?", [.text(status.rawValue), try payload(value), .text(id)])
            return value
        }
    }

    public func deleteAgreement(id: String, scope: RayPeopleScope) async throws {
        try withPeople(scope) { db in
            try db.execute("DELETE FROM ray_agreements WHERE id=? AND peer IN (\(try permittedPeers(scope)))",
                           [.text(try checkedText(id, max: 64))])
        }
    }
}
