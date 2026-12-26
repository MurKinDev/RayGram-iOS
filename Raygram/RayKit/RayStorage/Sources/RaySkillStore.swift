import Foundation
import RayContracts
import RaySkills

public struct RaySkillSnapshot: Sendable {
    public let domain: RayMemoryDomain
    public let catalog: RaySkillCatalog
    public let revision: String
}

extension RayDatabase {
    func createSkillTables() throws {
        try execute("""
            CREATE TABLE IF NOT EXISTS ray_skill_catalogs (
                profile TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
                address TEXT NOT NULL, revision TEXT NOT NULL, payload BLOB NOT NULL,
                PRIMARY KEY(profile,address)
            )
            """)
    }

    fileprivate func skillRow(_ domain: RayMemoryDomain, account: RayAccountID) throws -> [String: RaySQLValue]? {
        try Task.checkCancellation()
        guard domain.accountID == account, !domain.profileID.rawValue.isEmpty, !domain.baseURL.isEmpty,
              !domain.profileID.rawValue.utf8.contains(0), !domain.baseURL.utf8.contains(0),
              let raw = try query("SELECT base_url FROM profiles WHERE id=?", [.text(domain.profileID.rawValue)]).first?["base_url"]?.stringValue,
              RayEndpoint.address(raw) == domain.baseURL else { throw RaySkillError.unavailable }
        return try query("SELECT revision,payload FROM ray_skill_catalogs WHERE profile=? AND address=?",
                         [.text(domain.profileID.rawValue), .text(domain.baseURL)]).first
    }
}

extension RayStorage {
    public func skills(_ domain: RayMemoryDomain) async throws -> RaySkillSnapshot {
        try withMemoryDatabase { db, account in
            guard let row = try db.skillRow(domain, account: account) else {
                return RaySkillSnapshot(domain: domain, catalog: RaySkillCatalog(), revision: "")
            }
            guard let revision = row["revision"]?.stringValue, !revision.isEmpty,
                  case let .blob(data)? = row["payload"], data.count <= 512_000 else { throw RaySkillError.invalid }
            let catalog = try JSONDecoder().decode(RaySkillCatalog.self, from: data).validated()
            return RaySkillSnapshot(domain: domain, catalog: catalog, revision: revision)
        }
    }

    public func saveSkills(_ catalog: RaySkillCatalog, replacing snapshot: RaySkillSnapshot) async throws {
        let data = try JSONEncoder().encode(catalog.validated())
        guard data.count <= 512_000 else { throw RaySkillError.invalid }
        try withMemoryDatabase { db, account in
            try db.transaction {
                let domain = snapshot.domain
                let row = try db.skillRow(domain, account: account)
                guard (row?["revision"]?.stringValue ?? "") == snapshot.revision else { throw RaySkillError.conflict }
                try db.execute("""
                    INSERT INTO ray_skill_catalogs(profile,address,revision,payload) VALUES(?,?,?,?)
                    ON CONFLICT(profile,address) DO UPDATE SET revision=excluded.revision,payload=excluded.payload
                    """, [.text(domain.profileID.rawValue), .text(domain.baseURL), .text(UUID().uuidString), .blob(data)])
            }
        }
    }
}
