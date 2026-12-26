import Foundation
import RayContracts

/// Scripted provider for tests and for the synthetic scenarios of the alpha slice. Deterministic:
/// no time, no randomness, no network.
public final class RayFakeProvider: RayModelProvider, @unchecked Sendable {
    public struct Turn: Sendable {
        public var text: String?
        public var reasoning: String?
        public var toolCalls: [RayToolCall]
        public var usage: RayUsage?
        public var error: RayProviderFailure?
        public var finishReason: String?

        public init(text: String? = nil, reasoning: String? = nil, toolCalls: [RayToolCall] = [], usage: RayUsage? = nil, error: RayProviderFailure? = nil, finishReason: String? = nil) {
            self.text = text
            self.reasoning = reasoning
            self.toolCalls = toolCalls
            self.usage = usage
            self.error = error
            self.finishReason = finishReason
        }
    }

    public let id = "fake"
    public let model: String
    public let contextLength: Int? = nil
    public let supportsTools = true
    public private(set) var requests: [RayModelRequest] = []
    public var chunkSize: Int
    public var onRequest: (@Sendable (Int, RayModelRequest) -> Turn?)?

    private var turns: [Turn]
    private var index = 0
    private let lock = NSLock()

    public init(turns: [Turn], model: String = "fake-model", chunkSize: Int = 24) {
        self.turns = turns
        self.model = model
        self.chunkSize = chunkSize
    }

    public func record(_ request: RayModelRequest) -> Turn {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.requests.append(request)
        if let onRequest, let custom = onRequest(self.index, request) {
            self.index += 1
            return custom
        }
        guard !self.turns.isEmpty else {
            self.index += 1
            return Turn(text: "")
        }
        let turn = self.turns[min(self.index, self.turns.count - 1)]
        self.index += 1
        return turn
    }

    public func stream(_ request: RayModelRequest) -> AsyncThrowingStream<RayModelStreamEvent, Error> {
        let turn = self.record(request)
        let chunkSize = max(1, self.chunkSize)
        return AsyncThrowingStream { continuation in
            let task = Task {
                if let error = turn.error {
                    continuation.finish(throwing: error)
                    return
                }
                if !turn.toolCalls.isEmpty {
                    continuation.yield(.toolCalls(turn.toolCalls))
                }
                if let text = turn.text {
                    var start = text.startIndex
                    while start < text.endIndex {
                        if Task.isCancelled {
                            continuation.finish(throwing: RayProviderFailure(kind: .cancelled))
                            return
                        }
                        let end = text.index(start, offsetBy: chunkSize, limitedBy: text.endIndex) ?? text.endIndex
                        continuation.yield(.textDelta(String(text[start ..< end])))
                        start = end
                    }
                }
                if let reasoning = turn.reasoning {
                    continuation.yield(.reasoningDelta(reasoning))
                }
                if let usage = turn.usage {
                    continuation.yield(.usage(usage))
                }
                continuation.yield(.finished(reason: turn.finishReason))
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

public final class RaySequentialIDGenerator: RayIDGenerator, @unchecked Sendable {
    private var counter = 0
    private let lock = NSLock()
    private let prefix: String

    public init(prefix: String = "test") {
        self.prefix = prefix
    }

    private func next(_ kind: String) -> String {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.counter += 1
        return "\(self.prefix)-\(kind)-\(self.counter)"
    }

    public func turnID() -> RayTurnID { return RayTurnID(self.next("turn")) }
    public func sessionID() -> RaySessionID { return RaySessionID(self.next("session")) }
    public func operationID() -> RayOperationID { return RayOperationID(self.next("op")) }
    public func toolCallID() -> RayToolCallID { return RayToolCallID(self.next("call")) }
}

public final class RayTestClock: RayClock, @unchecked Sendable {
    public private(set) var current: Date
    private let lock = NSLock()

    public init(_ date: Date = Date(timeIntervalSince1970: 1_700_000_000)) {
        self.current = date
    }

    public var now: Date {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.current
    }

    public func advance(_ seconds: TimeInterval) {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.current = self.current.addingTimeInterval(seconds)
    }
}

/// Records every write so a test can prove that an ephemeral turn wrote nothing.
public actor RayRecordingConversationStore: RayConversationStore {
    public private(set) var appendedMessages: [RayMessage] = []
    public private(set) var turns: [RayTurn] = []
    private let inner: RayConversationStore

    public init(inner: RayConversationStore = RayMemoryConversationStore()) {
        self.inner = inner
    }

    public func createSession(_ session: RaySession) async throws {
        try await self.inner.createSession(session)
    }

    public func listSessions() async throws -> [RaySession] {
        return try await self.inner.listSessions()
    }

    public func session(id: RaySessionID) async throws -> RaySession? {
        return try await self.inner.session(id: id)
    }

    public func deleteSession(id: RaySessionID) async throws {
        try await self.inner.deleteSession(id: id)
    }

    public func renameSession(id: RaySessionID, title: String) async throws {
        try await self.inner.renameSession(id: id, title: title)
    }

    public func appendMessage(_ message: RayMessage, to sessionID: RaySessionID) async throws {
        self.appendedMessages.append(message)
        try await self.inner.appendMessage(message, to: sessionID)
    }

    public func messages(in sessionID: RaySessionID) async throws -> [RayMessage] {
        return try await self.inner.messages(in: sessionID)
    }

    public func messageCount(in sessionID: RaySessionID) async throws -> Int {
        return try await self.inner.messageCount(in: sessionID)
    }

    public func createTurn(_ turn: RayTurn) async throws {
        self.turns.append(turn)
        try await self.inner.createTurn(turn)
    }

    public func updateTurn(_ turn: RayTurn) async throws {
        self.turns.append(turn)
        try await self.inner.updateTurn(turn)
    }

    public func openTurns() async throws -> [RayTurn] {
        return try await self.inner.openTurns()
    }

    public func recordToolCall(_ record: RayToolCallRecord) async throws {
        try await self.inner.recordToolCall(record)
    }

    public func updateToolCall(_ record: RayToolCallRecord) async throws {
        try await self.inner.updateToolCall(record)
    }

    public func contextMessages(in sessionID: RaySessionID) async throws -> [RayMessage] {
        return try await self.inner.contextMessages(in: sessionID)
    }

    public func applyCompaction(_ commit: RayCompactionCommit) async throws -> Bool {
        return try await self.inner.applyCompaction(commit)
    }

    public func searchArchive(sessionID: RaySessionID, query: String, limit: Int) async throws -> [RayArchiveHit] {
        return try await self.inner.searchArchive(sessionID: sessionID, query: query, limit: limit)
    }

    public func deleteAllSessions() async throws {
        try await self.inner.deleteAllSessions()
    }
}
