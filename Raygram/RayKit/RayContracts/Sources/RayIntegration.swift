import CryptoKit
import Foundation

/// Supplied by the app. A turn is invalidated on account, provider, scope or permission changes.
public typealias RayValidityCheck = @Sendable () async -> Bool

public enum RayApprovalInput: Sendable {
    case decide(RayApprovalDecisionKind)
    case editText(String)
}

/// A response belongs to exactly one version of one card. Editing requires a fresh confirmation.
public protocol RayApprovalResponding: Sendable {
    func respond(to card: RayApprovalCard, input: RayApprovalInput) async throws -> RayApprovalDecisionOutcome
}

/// Shared boundary between the runner and context preparation. Includes the pending user message
/// exactly once. History is already filtered for the active account, profile and permissions.
public struct RayPreparedContext: Sendable {
    public let messages: [RayMessage]
    public let compaction: RayCompactionInfo?
    public let includedFacts: [RayMemoryItem]

    public init(messages: [RayMessage], compaction: RayCompactionInfo? = nil, includedFacts: [RayMemoryItem] = []) {
        self.messages = messages
        self.compaction = compaction
        self.includedFacts = includedFacts
    }
}

public protocol RayContextPreparing: Sendable {
    func prepare(
        history: [RayMessage], tools: [RayToolDefinition], profile: RayProfile,
        trusted: RayTrustedContext, snapshot: RayClientContextSnapshot?,
        sessionID: RaySessionID, store: RayConversationStore, provider: RayModelProvider,
        now: Date, timeZone: TimeZone, locale: Locale, isValid: @escaping RayValidityCheck
    ) async throws -> RayPreparedContext
}

public enum RayArgumentDigest {
    /// Input must already be schema-checked. Both preview and dispatch use the same arguments.
    public static func make(_ arguments: RayJSONValue) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let bytes = try encoder.encode(arguments)
        return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }
}

/// The app provides a fresh set for each run. Durable receipts remain available when transcript
/// retention is disabled. Neither approval metadata nor the journal should contain raw text then.
public struct RayRunServices: Sendable {
    public let context: RayContextPreparing
    public let snapshot: RayClientContextSnapshot?
    public let journal: RayEffectJournalStore
    public let approvals: RayApprovalStore
    public let isValid: RayValidityCheck
    public let memoryUnconfirmed: (@Sendable () -> Void)?
    public let memorySent: (@Sendable ([RayMemoryItem]) -> Void)?

    public init(context: RayContextPreparing, snapshot: RayClientContextSnapshot?,
                journal: RayEffectJournalStore, approvals: RayApprovalStore,
                memoryUnconfirmed: (@Sendable () -> Void)? = nil,
                memorySent: (@Sendable ([RayMemoryItem]) -> Void)? = nil,
                isValid: @escaping RayValidityCheck) {
        self.context = context
        self.snapshot = snapshot
        self.journal = journal
        self.approvals = approvals
        self.isValid = isValid
        self.memorySent = memorySent
        self.memoryUnconfirmed = memoryUnconfirmed
    }
}
