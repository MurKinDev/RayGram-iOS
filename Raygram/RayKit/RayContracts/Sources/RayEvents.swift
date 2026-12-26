import Foundation

public struct RayUsage: Codable, Equatable, Sendable {
    public var inputTokens: Int
    public var outputTokens: Int
    public var totalTokens: Int
    public var cacheReadTokens: Int?

    public init(inputTokens: Int = 0, outputTokens: Int = 0, totalTokens: Int = 0, cacheReadTokens: Int? = nil) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.totalTokens = totalTokens
        self.cacheReadTokens = cacheReadTokens
    }

    public static let zero = RayUsage()

    public mutating func add(_ other: RayUsage) {
        self.inputTokens += other.inputTokens
        self.outputTokens += other.outputTokens
        self.totalTokens += other.totalTokens
        if let cache = other.cacheReadTokens {
            self.cacheReadTokens = (self.cacheReadTokens ?? 0) + cache
        }
    }

    public var hasAnyValue: Bool {
        return self.inputTokens > 0 || self.outputTokens > 0 || self.totalTokens > 0
    }
}

public enum RayFailureReason: String, Codable, Sendable {
    case provider
    case invalidResponse
    case unauthorized
    case rateLimited
    case modelUnavailable
    case timeout
    case contextOverflow
    case budgetExhausted
    case loopGuard
    case interrupted
    case cancelled
    case storage
    case configuration
}

public struct RayFailure: Error, Codable, Equatable, Sendable {
    public let reason: RayFailureReason
    public let message: String
    /// Short, sanitized detail for diagnostics. Never contains request bodies, keys or chat text.
    public let detail: String?

    public init(reason: RayFailureReason, message: String, detail: String? = nil) {
        self.reason = reason
        self.message = message
        self.detail = detail
    }

    public var localizedDescription: String { self.message }
}

public enum RayTurnOutcome: Codable, Equatable, Sendable {
    case done
    case cancelled
    case failed(RayFailure)
}

public struct RayTurnResult: Codable, Equatable, Sendable {
    public let turnID: RayTurnID
    public let sessionID: RaySessionID
    public let text: String
    public let outcome: RayTurnOutcome
    public let iterations: Int
    public let usage: RayUsage
    public let model: String
    public let startedAt: Date
    public let finishedAt: Date

    public init(turnID: RayTurnID, sessionID: RaySessionID, text: String, outcome: RayTurnOutcome, iterations: Int, usage: RayUsage, model: String, startedAt: Date, finishedAt: Date) {
        self.turnID = turnID
        self.sessionID = sessionID
        self.text = text
        self.outcome = outcome
        self.iterations = iterations
        self.usage = usage
        self.model = model
        self.startedAt = startedAt
        self.finishedAt = finishedAt
    }

    public var failure: RayFailure? {
        if case let .failed(failure) = self.outcome {
            return failure
        }
        return nil
    }
}

/// High-level activity shown to the owner. Internal reasoning never enters this type.
public enum RayAgentActivity: String, Codable, Sendable {
    case searchingMessages
    case readingHistory
    case analyzing
    case preparingReply
    case waitingApproval
    case executingAction
    case finished
    case failed
    case cancelled
}

public struct RayCompactionInfo: Codable, Equatable, Sendable {
    public let tokensBefore: Int
    public let tokensAfter: Int
    public let prunedCount: Int
    public let compactedCount: Int
    public let usedFallback: Bool

    public init(tokensBefore: Int, tokensAfter: Int, prunedCount: Int, compactedCount: Int, usedFallback: Bool) {
        self.tokensBefore = tokensBefore
        self.tokensAfter = tokensAfter
        self.prunedCount = prunedCount
        self.compactedCount = compactedCount
        self.usedFallback = usedFallback
    }
}

public struct RayApprovalUpdate: Codable, Equatable, Sendable {
    public let cardID: RayApprovalID
    public let outcome: RayApprovalDecisionOutcome
    public let reason: String?

    public init(cardID: RayApprovalID, outcome: RayApprovalDecisionOutcome, reason: String? = nil) {
        self.cardID = cardID
        self.outcome = outcome
        self.reason = reason
    }
}

public enum RayRunEvent: Sendable {
    case iteration(Int)
    case activity(RayAgentActivity)
    case textDelta(String)
    case reasoningDelta(String)
    case toolStarted(RayToolCall)
    case approvalRequired(RayApprovalCard)
    case approvalResolved(RayApprovalUpdate)
    case toolFinished(RayToolResult)
    case compaction(RayCompactionInfo)
    case usage(RayUsage)
    case finished(RayTurnResult)
}
