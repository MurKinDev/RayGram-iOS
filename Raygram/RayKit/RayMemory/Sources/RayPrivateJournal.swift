import RayContracts

/// A memory turn has no effect-capable tools. Keep even provider-supplied call IDs in RAM.
/// Reject any future accidental attempt to add approvals or reserve an external action here.
public actor RayPrivateJournal: RayEffectJournalStore, RayApprovalStore {
    private var entries: [RayToolJournalEntry] = []

    public init() {}

    public func reserveEffect(_ entry: RayToolJournalEntry) throws -> Bool { throw RayMemoryError.denied }

    public func saveToolJournalEntry(_ entry: RayToolJournalEntry) throws {
        guard entry.effectKey == nil, !entry.effectClass.isMutating, entry.approvalID == nil else {
            throw RayMemoryError.denied
        }
        self.entries.removeAll { $0.turnID == entry.turnID && $0.iteration == entry.iteration && $0.callID == entry.callID }
        self.entries.append(entry)
    }

    public func toolJournalEntry(callID: RayToolCallID, turnID: RayTurnID, iteration: Int) -> RayToolJournalEntry? {
        self.entries.first { $0.turnID == turnID && $0.iteration == iteration && $0.callID == callID }
    }

    public func effectJournalEntry(for key: RayEffectKey) -> RayToolJournalEntry? { nil }
    public func journalEntries(in sessionID: RaySessionID) -> [RayToolJournalEntry] {
        self.entries.filter { $0.sessionID == sessionID }
    }
    public func markInterruptedJournalEntries() {}
    public func saveApproval(_ record: RayApprovalRecord, expectedVersion: Int?) throws -> Bool { throw RayMemoryError.denied }
    public func approval(id: RayApprovalID) -> RayApprovalRecord? { nil }
    public func pendingApprovals() -> [RayApprovalRecord] { [] }
    public func approvals(in sessionID: RaySessionID) -> [RayApprovalRecord] { [] }
    public func deleteApprovals(in sessionID: RaySessionID) {}
}
