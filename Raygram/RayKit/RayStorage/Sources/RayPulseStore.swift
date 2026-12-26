import Foundation
import RayContracts
import RayAutonomy

extension RayDatabase {
    func createPulseTable() throws {
        try execute("""
            CREATE TABLE IF NOT EXISTS ray_pulse (
                profile TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
                address TEXT NOT NULL, model TEXT NOT NULL, running INTEGER NOT NULL, payload BLOB NOT NULL,
                PRIMARY KEY(profile,address,model)
            )
            """)
    }

    func interruptPulse() throws {
        for row in try query("SELECT rowid AS id,payload FROM ray_pulse WHERE running=1") {
            guard let id = row["id"]?.intValue, case let .blob(data)? = row["payload"] else { continue }
            var book = try JSONDecoder().decode(RayPulseBook.self, from: data)
            book.interrupt()
            try execute("UPDATE ray_pulse SET running=0,payload=? WHERE rowid=?",
                        [.blob(try JSONEncoder().encode(book)), .int(id)])
        }
    }
}

extension RayStorage {
    /// Fetch, compare the rule/slot, reserve the budget and record the request
    /// in one transaction. Never hold the SQL lock across a provider call.
    public func pulse(_ domain: RayMemoryDomain, model: String,
                      update: @Sendable (inout RayPulseBook) throws -> Void = { _ in }) async throws -> RayPulseBook {
        try withMemoryDatabase { db, account in
            var book = RayPulseBook()
            try db.transaction {
                guard domain.accountID == account, !model.isEmpty, !model.utf8.contains(0),
                      !domain.profileID.rawValue.utf8.contains(0), !domain.baseURL.utf8.contains(0),
                      let profile = try db.query("SELECT base_url,model FROM profiles WHERE id=?", [.text(domain.profileID.rawValue)]).first,
                      profile["model"]?.stringValue == model, let url = profile["base_url"]?.stringValue,
                      RayEndpoint.address(url) == domain.baseURL else { throw RayPulseError.unavailable }
                let key: [RaySQLValue] = [.text(domain.profileID.rawValue), .text(domain.baseURL), .text(model)]
                if let row = try db.query("SELECT payload FROM ray_pulse WHERE profile=? AND address=? AND model=?", key).first {
                    guard case let .blob(data)? = row["payload"], data.count <= 1_000_000 else { throw RayPulseError.invalid }
                    book = try JSONDecoder().decode(RayPulseBook.self, from: data)
                }
                let prior = book
                try update(&book)
                guard book != prior else { return }
                let data = try JSONEncoder().encode(book)
                guard data.count <= 1_000_000 else { throw RayPulseError.invalid }
                let running = book.runs.contains { $0.status == .running }
                try db.execute("""
                    INSERT INTO ray_pulse(profile,address,model,running,payload) VALUES(?,?,?,?,?)
                    ON CONFLICT(profile,address,model) DO UPDATE SET running=excluded.running,payload=excluded.payload
                    """, key + [.int(running ? 1 : 0), .blob(data)])
            }
            return book
        }
    }
}
