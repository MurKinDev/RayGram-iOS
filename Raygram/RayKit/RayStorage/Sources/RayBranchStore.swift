import Foundation
import RayContracts
import RaySubagents

extension RayDatabase {
    func createBranchTable() throws {
        try execute("""
            CREATE TABLE IF NOT EXISTS ray_branches (
                child TEXT PRIMARY KEY, parent TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
                batch TEXT NOT NULL, position INTEGER NOT NULL, state TEXT NOT NULL,
                UNIQUE(batch,position)
            );
            CREATE INDEX IF NOT EXISTS ray_branch_parent ON ray_branches(parent);
            """)
    }
}

extension RayStorage: RayBranchStore {
    public func enqueueBranches(parent: RaySessionID, children: [UUID]) throws {
        guard (2...4).contains(children.count) else { throw RayStorageError.invalidRecord("branches") }
        let batch = UUID().uuidString
        try withMemoryDatabase { db, _ in
            try db.transaction {
                for (index, child) in children.enumerated() {
                    try Task.checkCancellation()
                    try db.execute("INSERT INTO ray_branches(child,parent,batch,position,state) VALUES(?,?,?,?,'queued')",
                        [.text(child.uuidString), .text(parent.rawValue), .text(batch), .int(Int64(index))])
                }
            }
        }
    }

    public func transitionBranch(_ id: UUID, to state: RayBranchState) throws {
        try withMemoryDatabase { db, _ in
            let from: String
            switch state {
            case .running: from = "state='queued'"
            case .done, .failed: from = "state='running'"
            case .cancelled: from = "state IN ('queued','running')"
            }
            try db.execute("UPDATE ray_branches SET state=? WHERE child=? AND \(from)", [.text(state.rawValue), .text(id.uuidString)])
            if state == .running || state == .done {
                guard try db.query("SELECT changes() AS n").first?["n"]?.intValue == 1 else { throw CancellationError() }
            }
        }
    }
}
