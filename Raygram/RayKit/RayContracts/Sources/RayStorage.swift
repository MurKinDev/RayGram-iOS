import Foundation

/// Persistence boundary used by the runner. The app supplies a SQLite-backed store for persistent
/// sessions and an in-memory store for ephemeral ones.
public protocol RayConversationStore: Sendable {
    func createSession(_ session: RaySession) async throws
    func listSessions() async throws -> [RaySession]
    func listSessions(profileID: RayProfileID, baseURL: String) async throws -> [RaySession]
    func session(id: RaySessionID) async throws -> RaySession?
    func deleteSession(id: RaySessionID) async throws
    func renameSession(id: RaySessionID, title: String) async throws

    func appendMessage(_ message: RayMessage, to sessionID: RaySessionID) async throws
    func messages(in sessionID: RaySessionID) async throws -> [RayMessage]
    func messageCount(in sessionID: RaySessionID) async throws -> Int

    func createTurn(_ turn: RayTurn) async throws
    func updateTurn(_ turn: RayTurn) async throws
    func openTurns() async throws -> [RayTurn]

    func recordToolCall(_ record: RayToolCallRecord) async throws
    func updateToolCall(_ record: RayToolCallRecord) async throws

    // Context window and archive (defaults keep simple stores compatible).
    /// Messages of the active context window: compacted rows are hidden, the summary row is
    /// included. The default falls back to the whole transcript.
    func contextMessages(in sessionID: RaySessionID) async throws -> [RayMessage]
    /// Atomically archives the old part and inserts the summary. Returns false on a CAS conflict
    /// without changing anything.
    func applyCompaction(_ commit: RayCompactionCommit) async throws -> Bool
    func searchArchive(sessionID: RaySessionID, query: String, limit: Int) async throws -> [RayArchiveHit]
    func deleteAllSessions() async throws
}

public extension RayConversationStore {
    func contextMessages(in sessionID: RaySessionID) async throws -> [RayMessage] {
        return try await self.messages(in: sessionID)
    }

    func applyCompaction(_ commit: RayCompactionCommit) async throws -> Bool {
        return false
    }

    func searchArchive(sessionID: RaySessionID, query: String, limit: Int) async throws -> [RayArchiveHit] {
        return []
    }

    func deleteAllSessions() async throws {
        let sessions = try await self.listSessions()
        for session in sessions {
            try await self.deleteSession(id: session.id)
        }
    }
}

/// Durable tool journal used by the pipeline. A failed save aborts execution: an effect must never
/// happen without a journal row (I-05).
public protocol RayEffectJournalStore: Sendable {
    /// Atomically claim the effect and record its started entry before dispatch.
    /// Requires a non-nil key. A prior claim returns false, even after interruption.
    /// Ordinary journal writes must never create, release or transfer a claim.
    func reserveEffect(_ entry: RayToolJournalEntry) async throws -> Bool
    func saveToolJournalEntry(_ entry: RayToolJournalEntry) async throws
    func toolJournalEntry(callID: RayToolCallID, turnID: RayTurnID, iteration: Int) async throws -> RayToolJournalEntry?
    func effectJournalEntry(for key: RayEffectKey) async throws -> RayToolJournalEntry?
    func journalEntries(in sessionID: RaySessionID) async throws -> [RayToolJournalEntry]
    func markInterruptedJournalEntries() async throws
}

/// Durable approval cards. `saveApproval` performs the optimistic CAS: it succeeds only when the
/// existing row has `version == expectedVersion` (or does not exist when expectedVersion is nil).
public protocol RayApprovalStore: Sendable {
    func saveApproval(_ record: RayApprovalRecord, expectedVersion: Int?) async throws -> Bool
    func approval(id: RayApprovalID) async throws -> RayApprovalRecord?
    func pendingApprovals() async throws -> [RayApprovalRecord]
    func approvals(in sessionID: RaySessionID) async throws -> [RayApprovalRecord]
    func deleteApprovals(in sessionID: RaySessionID) async throws
}

/// Optional store behind the memory interface of stage 09. Currently unused by production code.
public protocol RayProfileStore: Sendable {
    func listProfiles() async throws -> [RayProfile]
    func profile(id: RayProfileID) async throws -> RayProfile?
    func saveProfile(_ profile: RayProfile) async throws
    func deleteProfile(id: RayProfileID) async throws
}

public protocol RayClock: Sendable {
    var now: Date { get }
}

public struct RaySystemClock: RayClock {
    public init() {}
    public var now: Date { return Date() }
}

public protocol RayIDGenerator: Sendable {
    func turnID() -> RayTurnID
    func sessionID() -> RaySessionID
    func operationID() -> RayOperationID
    func toolCallID() -> RayToolCallID
}

public struct RayUUIDGenerator: RayIDGenerator {
    public init() {}
    public func turnID() -> RayTurnID { return RayTurnID("turn-\(UUID().uuidString.lowercased())") }
    public func sessionID() -> RaySessionID { return RaySessionID("session-\(UUID().uuidString.lowercased())") }
    public func operationID() -> RayOperationID { return RayOperationID("op-\(UUID().uuidString.lowercased())") }
    public func toolCallID() -> RayToolCallID { return RayToolCallID("call-\(UUID().uuidString.lowercased())") }
}

/// In-memory store for ephemeral sessions. Nothing is written to disk, logs or caches.
public actor RayMemoryConversationStore: RayConversationStore {
    private var sessions: [RaySessionID: RaySession] = [:]
    private var messagesBySession: [RaySessionID: [RayMessage]] = [:]
    private var inactiveSequences: [RaySessionID: Set<Int64>] = [:]
    private var archiveBySession: [RaySessionID: [RayArchiveHit]] = [:]
    private var turns: [RayTurnID: RayTurn] = [:]
    private var toolCalls: [RayToolCallID: RayToolCallRecord] = [:]

    public init() {}

    public func createSession(_ session: RaySession) async throws {
        self.sessions[session.id] = session
        self.messagesBySession[session.id] = []
        self.inactiveSequences[session.id] = []
        self.archiveBySession[session.id] = []
    }

    public func listSessions() async throws -> [RaySession] {
        return self.sessions.values.sorted { $0.updatedAt > $1.updatedAt }
    }

    public func listSessions(profileID: RayProfileID, baseURL: String) async throws -> [RaySession] {
        return self.sessions.values.filter { $0.profileID == profileID && $0.baseURL == baseURL }.sorted { $0.updatedAt > $1.updatedAt }
    }

    public func session(id: RaySessionID) async throws -> RaySession? {
        return self.sessions[id]
    }

    public func deleteSession(id: RaySessionID) async throws {
        self.sessions[id] = nil
        self.messagesBySession[id] = nil
        self.inactiveSequences[id] = nil
        self.archiveBySession[id] = nil
    }

    public func deleteAllSessions() async throws {
        self.sessions.removeAll()
        self.messagesBySession.removeAll()
        self.inactiveSequences.removeAll()
        self.archiveBySession.removeAll()
        self.turns.removeAll()
        self.toolCalls.removeAll()
    }

    public func contextMessages(in sessionID: RaySessionID) async throws -> [RayMessage] {
        let inactive = self.inactiveSequences[sessionID] ?? []
        return (self.messagesBySession[sessionID] ?? [])
            .filter { !inactive.contains($0.sequence.value) }
            .sorted { $0.sequence < $1.sequence }
    }

    public func applyCompaction(_ commit: RayCompactionCommit) async throws -> Bool {
        let inactive = self.inactiveSequences[commit.sessionID] ?? []
        let active = (self.messagesBySession[commit.sessionID] ?? []).filter { !inactive.contains($0.sequence.value) }
        guard active.count == commit.expectedActiveCount else {
            return false
        }
        let activeSequences = Set(active.map(\.sequence.value))
        for message in commit.archiveMessages where activeSequences.contains(message.sequence.value) {
            self.inactiveSequences[commit.sessionID, default: []].insert(message.sequence.value)
            let text = message.text
            self.archiveBySession[commit.sessionID, default: []].append(RayArchiveHit(
                sessionID: commit.sessionID,
                sequence: message.sequence,
                role: message.role,
                snippet: String(text.prefix(240)),
                createdAt: message.createdAt
            ))
        }
        self.messagesBySession[commit.sessionID, default: []].append(commit.summaryMessage)
        self.inactiveSequences[commit.sessionID, default: []].remove(commit.summaryMessage.sequence.value)
        self.archiveBySession[commit.sessionID, default: []].append(RayArchiveHit(
            sessionID: commit.sessionID,
            sequence: commit.summaryMessage.sequence,
            role: commit.summaryMessage.role,
            snippet: String(commit.summaryText.prefix(240)),
            createdAt: commit.summaryMessage.createdAt
        ))
        if var session = self.sessions[commit.sessionID] {
            session.updatedAt = commit.summaryMessage.createdAt
            self.sessions[commit.sessionID] = session
        }
        return true
    }

    public func searchArchive(sessionID: RaySessionID, query: String, limit: Int) async throws -> [RayArchiveHit] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return [] }
        let hits = (self.archiveBySession[sessionID] ?? []).filter { hit in
            return hit.snippet.lowercased().contains(needle)
        }
        return Array(hits.suffix(max(0, limit)))
    }

    public func renameSession(id: RaySessionID, title: String) async throws {
        guard var session = self.sessions[id] else { return }
        session.title = title
        self.sessions[id] = session
    }

    public func appendMessage(_ message: RayMessage, to sessionID: RaySessionID) async throws {
        self.messagesBySession[sessionID, default: []].append(message)
        if var session = self.sessions[sessionID] {
            session.messageCount = self.messagesBySession[sessionID]?.count ?? 0
            session.updatedAt = message.createdAt
            self.sessions[sessionID] = session
        }
    }

    public func messages(in sessionID: RaySessionID) async throws -> [RayMessage] {
        return (self.messagesBySession[sessionID] ?? []).sorted { $0.sequence < $1.sequence }
    }

    public func messageCount(in sessionID: RaySessionID) async throws -> Int {
        return self.messagesBySession[sessionID]?.count ?? 0
    }

    public func createTurn(_ turn: RayTurn) async throws {
        self.turns[turn.id] = turn
    }

    public func updateTurn(_ turn: RayTurn) async throws {
        self.turns[turn.id] = turn
    }

    public func openTurns() async throws -> [RayTurn] {
        return self.turns.values.filter { $0.status == .running || $0.status == .waitingApproval }
    }

    public func recordToolCall(_ record: RayToolCallRecord) async throws {
        self.toolCalls[record.callID] = record
    }

    public func updateToolCall(_ record: RayToolCallRecord) async throws {
        self.toolCalls[record.callID] = record
    }
}


public extension RayConversationStore {
    func listSessions(profileID: RayProfileID, baseURL: String) async throws -> [RaySession] {
        let all = try await self.listSessions()
        return all.filter { $0.profileID == profileID && $0.baseURL == baseURL }
    }
}
