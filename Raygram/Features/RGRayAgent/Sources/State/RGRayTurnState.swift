import Foundation
import RayContracts

// MARK: - Safe links
//
// Tool output and model answers may contain references in the stable short form
// `[[tg:PEER:NS:MSG:THREAD]]` or `[[tg:PEER:NS:MSG]]`. They carry no account id: the account
// always comes from the runtime, so a link can never point at another account. The UI treats a
// link as clickable only when the reference was confirmed by a successful tool result of this
// conversation and is re-validated right before navigation.

public enum RGRayLinkTarget: Equatable, Sendable {
    case telegram(RayTelegramMessageRef)
    case archive(RayArchiveReference)
}

public struct RGRayLinkToken: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case text(String)
        case link(RayTelegramMessageRef, raw: String)
        case archive(RayArchiveReference, raw: String)
    }

    public let kind: Kind
    public let raw: String

    public init(kind: Kind, raw: String) {
        self.kind = kind
        self.raw = raw
    }
}

public enum RGRayLinkParser {
    public static let prefix = "[[tg:"
    public static let archivePrefix = "[[ray:"
    public static let suffix = "]]"

    /// Parses `peer:namespace:message[:thread]` (the `RayTelegramMessageRef.modelReference` form)
    /// inside the given account. Returns nil for malformed or out-of-range references.
    public static func parseReference(_ raw: String, accountID: RayAccountID) -> RayTelegramMessageRef? {
        let parts = raw.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3 || parts.count == 4 else {
            return nil
        }
        guard let peerID = parseDecimal(parts[0], allowNegative: true), peerID != 0 else {
            return nil
        }
        guard let namespaceValue = parseDecimal(parts[1], allowNegative: false),
              namespaceValue >= 0, namespaceValue <= Int64(Int32.max) else {
            return nil
        }
        guard let messageIDValue = parseDecimal(parts[2], allowNegative: false),
              messageIDValue > 0, messageIDValue <= Int64(Int32.max) else {
            return nil
        }
        var threadID: Int64?
        if parts.count == 4 {
            guard let value = parseDecimal(parts[3], allowNegative: true), value != 0 else {
                return nil
            }
            threadID = value
        }
        return RayTelegramMessageRef(
            accountID: accountID,
            peerID: peerID,
            namespace: Int32(namespaceValue),
            messageID: Int32(messageIDValue),
            threadID: threadID
        )
    }

    /// Parses the inner `session:sequence` form of an archive link. Validity of the target still
    /// requires a confirmed archive tool result for this conversation.
    public static func parseArchiveReference(_ raw: String) -> RayArchiveReference? {
        return RayArchiveReference(modelReference: raw)
    }

    /// Splits arbitrary text into plain text and syntactically valid link tokens. Nothing is
    /// trusted here: validity of a target is decided by `RGRayTurnState.confirms(_:)` and
    /// `confirmsArchive(_:)`.
    public static func tokens(in text: String, accountID: RayAccountID) -> [RGRayLinkToken] {
        var tokens: [RGRayLinkToken] = []
        var searchStart = text.startIndex
        var pendingStart = text.startIndex

        while searchStart < text.endIndex {
            let searchRange = searchStart..<text.endIndex
            let nextTelegram = text.range(of: self.prefix, range: searchRange)
            let nextArchive = text.range(of: self.archivePrefix, range: searchRange)
            let open: Range<String.Index>
            let isArchive: Bool
            if let telegram = nextTelegram, let archive = nextArchive {
                if archive.lowerBound < telegram.lowerBound {
                    open = archive
                    isArchive = true
                } else {
                    open = telegram
                    isArchive = false
                }
            } else if let telegram = nextTelegram {
                open = telegram
                isArchive = false
            } else if let archive = nextArchive {
                open = archive
                isArchive = true
            } else {
                break
            }

            if let close = text.range(of: self.suffix, range: open.upperBound..<text.endIndex) {
                let inner = String(text[open.upperBound..<close.lowerBound])
                let raw = String(text[open.lowerBound..<close.upperBound])
                let kind: RGRayLinkToken.Kind?
                if isArchive {
                    kind = self.parseArchiveReference(inner).map { .archive($0, raw: raw) }
                } else {
                    kind = parseReference(inner, accountID: accountID).map { .link($0, raw: raw) }
                }
                if let kind {
                    if pendingStart < open.lowerBound {
                        let chunk = String(text[pendingStart..<open.lowerBound])
                        tokens.append(RGRayLinkToken(kind: .text(chunk), raw: chunk))
                    }
                    tokens.append(RGRayLinkToken(kind: kind, raw: raw))
                    pendingStart = close.upperBound
                    searchStart = close.upperBound
                    continue
                }
            }
            searchStart = open.upperBound
        }

        if pendingStart < text.endIndex {
            let rest = String(text[pendingStart..<text.endIndex])
            tokens.append(RGRayLinkToken(kind: .text(rest), raw: rest))
        }
        return tokens
    }

    static func references(in text: String, accountID: RayAccountID) -> [RayTelegramMessageRef] {
        var refs: [RayTelegramMessageRef] = []
        for token in self.tokens(in: text, accountID: accountID) {
            if case let .link(ref, _) = token.kind {
                refs.append(ref)
            }
        }
        return refs
    }

    static func archiveReferences(in text: String, accountID: RayAccountID) -> [RayArchiveReference] {
        var refs: [RayArchiveReference] = []
        for token in self.tokens(in: text, accountID: accountID) {
            if case let .archive(ref, _) = token.kind {
                refs.append(ref)
            }
        }
        return refs
    }

    private static func parseDecimal(_ value: Substring, allowNegative: Bool) -> Int64? {
        guard !value.isEmpty else { return nil }
        var digits = value
        var negative = false
        if digits.first == "-" {
            guard allowNegative else { return nil }
            negative = true
            digits = digits.dropFirst()
            guard !digits.isEmpty else { return nil }
        }
        for character in digits {
            guard character >= "0" && character <= "9" else { return nil }
        }
        guard let number = Int64(String(digits)) else { return nil }
        return negative ? -number : number
    }
}

/// A token after confirmation checks: a link is exposed as clickable only when the state holds a
/// confirmed reference of the same account; otherwise the raw text stays a plain string.
public enum RGRayRenderedToken: Equatable, Sendable {
    case text(String)
    case link(RayTelegramMessageRef, raw: String)
    case archive(RayArchiveReference, raw: String)

    public var raw: String {
        switch self {
        case let .text(value): return value
        case let .link(_, raw): return raw
        case let .archive(_, raw): return raw
        }
    }
}

// MARK: - Tool activity

public struct RGRayToolActivity: Equatable, Sendable {
    public enum Status: String, Equatable, Sendable {
        case started
        case ok
        case error
        case denied
        case timeout
        case unavailable
        case interrupted
    }

    public let callID: RayToolCallID
    public let name: String
    public var status: Status
    public var durationMilliseconds: Int?

    public init(callID: RayToolCallID, name: String, status: Status, durationMilliseconds: Int? = nil) {
        self.callID = callID
        self.name = name
        self.status = status
        self.durationMilliseconds = durationMilliseconds
    }

    public var isFinished: Bool {
        return self.status != .started
    }
}

// MARK: - Approval cards

public struct RGRayApprovalCardState: Equatable, Sendable {
    public var card: RayApprovalCard
    /// Local decision currently in flight; the card is locked while it is set.
    public var inFlightDecision: RayApprovalDecisionKind?
    /// An edited text is being validated; the card stays locked until the fresh preview arrives.
    public var isEditing: Bool
    /// A fresh preview was requested by editing; the card stays locked until it arrives.
    public var isAwaitingPreview: Bool
    /// The deadline passed locally; no new decision is accepted.
    public var isExpired: Bool
    /// Terminal outcome reported by the runner or by the local response.
    public var resolvedOutcome: RayApprovalDecisionOutcome?

    public init(card: RayApprovalCard) {
        self.card = card
        self.inFlightDecision = nil
        self.isEditing = false
        self.isAwaitingPreview = false
        self.isExpired = false
        self.resolvedOutcome = nil
    }

    /// True while the card accepts an owner decision. A repeated tap is rejected by this check.
    public var isActionable: Bool {
        return self.resolvedOutcome == nil && !self.isExpired && self.inFlightDecision == nil && !self.isEditing && !self.isAwaitingPreview
    }

    public var isLocked: Bool {
        return self.inFlightDecision != nil || self.isEditing || self.isAwaitingPreview
    }

    public var isPending: Bool {
        return self.resolvedOutcome == nil && !self.isExpired
    }

    public var previewText: String? {
        return self.card.preview?.fullText
    }

    public var canEdit: Bool {
        return self.card.isEditable && self.isActionable && (self.card.preview?.isEditable ?? false)
    }
}

// MARK: - Turn state

/// A non-sensitive explanation of why the current chat scope is not fully available. It never
/// contains chat titles, message text or identifiers.
public enum RGRayScopeNote: String, Equatable, Sendable {
    case chatProtected
    case chatNotAllowed
    case contextTransferDisabled
    case noChatContext
    case chatUnavailable
}

public enum RGRayTurnStatus: Equatable, Sendable {
    case idle
    case running
    case waitingApproval
    case done
    case cancelled
    case failed(RayFailure)
    case invalidated

    public var isActive: Bool {
        switch self {
        case .running, .waitingApproval: return true
        case .idle, .done, .cancelled, .failed, .invalidated: return false
        }
    }

    public var isInvalidated: Bool {
        if case .invalidated = self { return true }
        return false
    }
}

/// Pure, main-actor-agnostic state of one Ray conversation panel. It never performs I/O and never
/// stores internal reasoning: the model's reasoning deltas are deliberately dropped. Mutations are
/// driven by `RayRunEvent`s and by explicit owner intents; both are guarded here so a double tap
/// can not create a second decision or a second run.
public struct RGRayTurnState: Equatable, Sendable {
    public let accountID: RayAccountID
    public private(set) var status: RGRayTurnStatus
    public private(set) var turnActive: Bool
    public private(set) var userText: String?
    public private(set) var streamingText: String
    public private(set) var archivedAssistantTexts: [String]
    public private(set) var finalText: String?
    public private(set) var activity: RayAgentActivity?
    public private(set) var iteration: Int
    public private(set) var tools: [RGRayToolActivity]
    public private(set) var sources: [RayTelegramMessageRef]
    public private(set) var confirmedRefs: Set<RayTelegramMessageRef>
    public private(set) var archiveSources: [RayArchiveReference]
    public private(set) var confirmedArchiveRefs: Set<RayArchiveReference>
    public private(set) var compaction: RayCompactionInfo?
    public private(set) var usage: RayUsage?
    public private(set) var failure: RayFailure?
    public private(set) var approvals: [RGRayApprovalCardState]
    public private(set) var result: RayTurnResult?
    public private(set) var scopeNote: RGRayScopeNote?

    public init(accountID: RayAccountID) {
        self.accountID = accountID
        self.status = .idle
        self.turnActive = false
        self.userText = nil
        self.streamingText = ""
        self.archivedAssistantTexts = []
        self.finalText = nil
        self.activity = nil
        self.iteration = 0
        self.tools = []
        self.sources = []
        self.confirmedRefs = []
        self.archiveSources = []
        self.confirmedArchiveRefs = []
        self.compaction = nil
        self.usage = nil
        self.failure = nil
        self.approvals = []
        self.result = nil
        self.scopeNote = nil
    }

    // MARK: Derived view

    public var displayText: String {
        if let finalText, !finalText.isEmpty {
            return finalText
        }
        return self.streamingText
    }

    public var hasPendingApproval: Bool {
        return self.approvals.contains { $0.isPending }
    }

    public var pendingApprovals: [RGRayApprovalCardState] {
        return self.approvals.filter { $0.isPending }
    }

    public var canSend: Bool {
        return !self.turnActive && !self.status.isInvalidated && !self.hasPendingApproval
    }

    public func approval(cardID: RayApprovalID) -> RGRayApprovalCardState? {
        return self.approvals.first { $0.card.id == cardID }
    }

    /// A reference becomes clickable only when a successful message read result of this same
    /// account confirmed it. The account check makes a foreign-account ref impossible to match.
    public func confirms(_ ref: RayTelegramMessageRef) -> Bool {
        return ref.accountID == self.accountID && self.confirmedRefs.contains(ref)
    }

    /// Only actual reads supplied by the adapter, never markers in the excerpt
    /// or in a child's answer, can confirm a selected message.
    mutating func confirmSelection(_ refs: [RayTelegramMessageRef]) {
        guard turnActive else { return }
        for ref in refs where ref.accountID == accountID && confirmedRefs.insert(ref).inserted {
            sources.append(ref)
        }
    }

    public func confirmsArchive(_ ref: RayArchiveReference) -> Bool {
        return self.confirmedArchiveRefs.contains(ref)
    }

    /// Tokens safe for rendering: unconfirmed or malformed links stay plain text.
    public func renderedTokens(for text: String) -> [RGRayRenderedToken] {
        var result: [RGRayRenderedToken] = []
        for token in RGRayLinkParser.tokens(in: text, accountID: self.accountID) {
            let rendered: RGRayRenderedToken
            switch token.kind {
            case let .text(value):
                rendered = .text(value)
            case let .link(ref, raw):
                if self.confirms(ref) {
                    rendered = .link(ref, raw: raw)
                } else {
                    rendered = .text(raw)
                }
            case let .archive(ref, raw):
                if self.confirmsArchive(ref) {
                    rendered = .archive(ref, raw: raw)
                } else {
                    rendered = .text(raw)
                }
            }
            if case let .text(extra) = rendered, case let .some(.text(existing)) = result.last {
                result[result.count - 1] = .text(existing + extra)
            } else {
                result.append(rendered)
            }
        }
        return result
    }

    mutating func appendPluginDiagnostic(_ message: String) {
        guard self.status == .done, !self.turnActive else { return }
        self.finalText = self.displayText + "\n\n" + message
    }

    // MARK: Owner intents (synchronous guards)

    /// Reserves the single enqueue of a new request before the first await. Returns false while a
    /// turn is active or the state was invalidated, which also covers a double tap.
    public mutating func beginSend(_ text: String) -> Bool {
        guard !self.turnActive, !self.hasPendingApproval, !self.status.isInvalidated else {
            return false
        }
        self.turnActive = true
        self.status = .running
        self.userText = text
        self.streamingText = ""
        self.archivedAssistantTexts = []
        self.finalText = nil
        self.activity = nil
        self.iteration = 0
        self.tools = []
        self.sources = []
        self.confirmedRefs = []
        self.archiveSources = []
        self.confirmedArchiveRefs = []
        self.compaction = nil
        self.usage = nil
        self.failure = nil
        self.approvals = []
        self.result = nil
        self.scopeNote = nil
        return true
    }

    /// Records why the chat context is unavailable without publishing any chat data.
    public mutating func setScopeNote(_ note: RGRayScopeNote?) {
        guard !self.status.isInvalidated else { return }
        self.scopeNote = note
    }

    /// Locks the card for a decision and returns the exact card version that must be answered.
    /// Returns nil for a repeated tap, an expired card, a resolved card or an inactive turn.
    public mutating func beginDecision(cardID: RayApprovalID, kind: RayApprovalDecisionKind, at now: Date) -> RayApprovalCard? {
        guard let index = self.approvals.firstIndex(where: { $0.card.id == cardID }) else {
            return nil
        }
        guard self.approvals[index].isActionable else {
            return nil
        }
        if self.approvals[index].card.deadline <= now {
            self.approvals[index].isExpired = true
            return nil
        }
        self.approvals[index].inFlightDecision = kind
        return self.approvals[index].card
    }

    /// Locks the card for an edit and returns the exact card version. Editing requires a pending,
    /// unlocked card that allows text changes; an empty text is rejected before any request.
    public mutating func beginEdit(cardID: RayApprovalID, text: String, at now: Date) -> RayApprovalCard? {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        guard let index = self.approvals.firstIndex(where: { $0.card.id == cardID }) else {
            return nil
        }
        guard self.approvals[index].canEdit else {
            return nil
        }
        if self.approvals[index].card.deadline <= now {
            self.approvals[index].isExpired = true
            return nil
        }
        self.approvals[index].isEditing = true
        return self.approvals[index].card
    }

    /// Releases a local decision lock after a transport error without pretending the card resolved.
    public mutating func cancelDecision(cardID: RayApprovalID) {
        guard let index = self.approvals.firstIndex(where: { $0.card.id == cardID }) else {
            return
        }
        if self.approvals[index].resolvedOutcome == nil {
            self.approvals[index].inFlightDecision = nil
            self.approvals[index].isEditing = false
        }
    }

    /// Applies the outcome returned by `RayApprovalResponding.respond`. `originalVersion` is the
    /// version that was sent; if a newer preview already arrived, an `.edited` reply must not lock
    /// the fresh card again.
    public mutating func finishDecision(cardID: RayApprovalID, originalVersion: Int, outcome: RayApprovalDecisionOutcome) {
        guard let index = self.approvals.firstIndex(where: { $0.card.id == cardID }) else {
            return
        }
        switch outcome {
        case .edited:
            self.approvals[index].inFlightDecision = nil
            self.approvals[index].isEditing = false
            if self.approvals[index].card.version <= originalVersion {
                self.approvals[index].isAwaitingPreview = true
            }
        case .approved, .denied, .expired, .withdrawn, .cancelled:
            self.approvals[index].inFlightDecision = nil
            self.approvals[index].isEditing = false
            self.approvals[index].isAwaitingPreview = false
            self.approvals[index].resolvedOutcome = outcome
            if outcome == .expired {
                self.approvals[index].isExpired = true
            }
            self.refreshApprovalStatus()
        }
    }

    /// Returns cards whose deadline passed and that still need an `.expire` decision sent once.
    /// Each returned card is locked and marked expired immediately.
    public mutating func expiredCards(at now: Date) -> [RayApprovalCard] {
        var cards: [RayApprovalCard] = []
        for index in self.approvals.indices {
            guard self.approvals[index].resolvedOutcome == nil else { continue }
            guard self.approvals[index].card.deadline <= now else { continue }
            self.approvals[index].isExpired = true
            guard self.approvals[index].inFlightDecision == nil, !self.approvals[index].isEditing, !self.approvals[index].isAwaitingPreview else {
                continue
            }
            self.approvals[index].inFlightDecision = .expire
            cards.append(self.approvals[index].card)
        }
        return cards
    }

    // MARK: Events

    public mutating func apply(_ event: RayRunEvent) {
        guard !self.status.isInvalidated else {
            return
        }
        switch event {
        case let .iteration(value):
            if value > 0 && !self.streamingText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                self.archivedAssistantTexts.append(self.streamingText)
                self.streamingText = ""
            }
            self.iteration = value
        case let .activity(value):
            self.activity = value
        case let .textDelta(delta):
            self.streamingText += delta
        case .reasoningDelta:
            // Internal reasoning never enters the UI state.
            break
        case let .toolStarted(call):
            if let index = self.tools.firstIndex(where: { $0.callID == call.id }) {
                self.tools[index].status = .started
            } else {
                self.tools.append(RGRayToolActivity(callID: call.id, name: call.name, status: .started))
            }
        case let .toolFinished(toolResult):
            let mapped = RGRayToolActivity.Status(rawValue: toolResult.status.rawValue) ?? .error
            if let index = self.tools.firstIndex(where: { $0.callID == toolResult.callID }) {
                self.tools[index].status = mapped
                self.tools[index].durationMilliseconds = toolResult.durationMilliseconds
            } else {
                self.tools.append(RGRayToolActivity(callID: toolResult.callID, name: toolResult.name, status: mapped, durationMilliseconds: toolResult.durationMilliseconds))
            }
            if toolResult.status == .ok {
                if Self.sourceTools.contains(toolResult.name) {
                    self.confirmReferences(in: toolResult.output)
                }
                if toolResult.name == RGRayArchiveSearchTool.toolName {
                    self.confirmArchiveReferences(in: toolResult.output)
                }
            }
        case let .approvalRequired(card):
            self.upsertApproval(card)
            self.refreshApprovalStatus()
        case let .approvalResolved(update):
            self.applyApprovalUpdate(update)
        case let .compaction(info):
            self.compaction = info
        case let .usage(value):
            self.usage = value
        case let .finished(turnResult):
            self.applyFinished(turnResult)
        }
    }

    /// The stream failed without a `.finished` event (cancellation, invalidation or a thrown
    /// failure). Pending cards stop being actionable.
    public mutating func applyFailure(_ failure: RayFailure) {
        guard !self.status.isInvalidated else {
            return
        }
        self.turnActive = false
        self.status = .failed(failure)
        self.failure = failure
        for index in self.approvals.indices where self.approvals[index].resolvedOutcome == nil {
            self.approvals[index].inFlightDecision = nil
            self.approvals[index].isEditing = false
            self.approvals[index].isAwaitingPreview = false
            self.approvals[index].resolvedOutcome = .expired
            self.approvals[index].isExpired = true
        }
    }

    /// The owner stopped the turn. Partial text stays visible, pending cards are cancelled.
    public mutating func markCancelled() {
        guard !self.status.isInvalidated else {
            return
        }
        self.turnActive = false
        self.status = .cancelled
        for index in self.approvals.indices where self.approvals[index].resolvedOutcome == nil {
            self.approvals[index].inFlightDecision = nil
            self.approvals[index].isEditing = false
            self.approvals[index].isAwaitingPreview = false
            self.approvals[index].resolvedOutcome = .cancelled
        }
    }

    /// Account, provider, address, permission or scope change: withdraw everything, drop sensitive
    /// text and links, and keep only the invalidated status so the UI can explain what happened.
    public mutating func invalidate() {
        self.status = .invalidated
        self.turnActive = false
        self.userText = nil
        self.streamingText = ""
        self.archivedAssistantTexts = []
        self.finalText = nil
        self.activity = nil
        self.iteration = 0
        self.tools = []
        self.sources = []
        self.confirmedRefs = []
        self.archiveSources = []
        self.confirmedArchiveRefs = []
        self.compaction = nil
        self.usage = nil
        self.failure = nil
        self.result = nil
        self.scopeNote = nil
        for index in self.approvals.indices where self.approvals[index].isPending {
            self.approvals[index].inFlightDecision = nil
            self.approvals[index].isEditing = false
            self.approvals[index].isAwaitingPreview = false
            self.approvals[index].resolvedOutcome = .withdrawn
        }
        // Cards carry recipient and full text; they are cleared, not just marked withdrawn.
        self.approvals = []
    }

    // MARK: Private helpers

    // A preview or action result may echo arbitrary model text, including forged citations.
    private static let sourceTools: Set<String> = [
        "tg_read_messages", "tg_history", "tg_search", "tg_message_context",
        "tg_unread", "tg_my_messages"
    ]

    private mutating func confirmReferences(in output: String) {
        for ref in RGRayLinkParser.references(in: output, accountID: self.accountID) {
            guard ref.accountID == self.accountID else { continue }
            if !self.confirmedRefs.contains(ref) {
                self.confirmedRefs.insert(ref)
                self.sources.append(ref)
            }
        }
    }

    private mutating func confirmArchiveReferences(in output: String) {
        for ref in RGRayLinkParser.archiveReferences(in: output, accountID: self.accountID) {
            if !self.confirmedArchiveRefs.contains(ref) {
                self.confirmedArchiveRefs.insert(ref)
                self.archiveSources.append(ref)
            }
        }
    }

    private mutating func upsertApproval(_ card: RayApprovalCard) {
        if let index = self.approvals.firstIndex(where: { $0.card.id == card.id }) {
            let existing = self.approvals[index]
            if card.version < existing.card.version {
                return
            }
            if card.version == existing.card.version && card == existing.card {
                return
            }
            self.approvals[index].card = card
            self.approvals[index].resolvedOutcome = nil
            self.approvals[index].isExpired = false
            if existing.isEditing || existing.isAwaitingPreview || card.version > existing.card.version {
                // The edited preview arrived: unlock only the fresh version.
                self.approvals[index].inFlightDecision = nil
                self.approvals[index].isEditing = false
                self.approvals[index].isAwaitingPreview = false
            }
        } else {
            self.approvals.append(RGRayApprovalCardState(card: card))
        }
    }

    private mutating func applyApprovalUpdate(_ update: RayApprovalUpdate) {
        guard let index = self.approvals.firstIndex(where: { $0.card.id == update.cardID }) else {
            return
        }
        switch update.outcome {
        case .edited:
            self.approvals[index].inFlightDecision = nil
            self.approvals[index].isEditing = false
            self.approvals[index].isAwaitingPreview = true
        case .approved, .denied, .expired, .withdrawn, .cancelled:
            self.approvals[index].inFlightDecision = nil
            self.approvals[index].isEditing = false
            self.approvals[index].isAwaitingPreview = false
            self.approvals[index].resolvedOutcome = update.outcome
            if update.outcome == .expired {
                self.approvals[index].isExpired = true
            }
        }
        self.refreshApprovalStatus()
    }

    private mutating func refreshApprovalStatus() {
        guard self.turnActive else { return }
        if self.hasPendingApproval {
            self.status = .waitingApproval
        } else if case .waitingApproval = self.status {
            self.status = .running
        }
    }

    private mutating func applyFinished(_ turnResult: RayTurnResult) {
        self.turnActive = false
        self.result = turnResult
        switch turnResult.outcome {
        case .done:
            let text = turnResult.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                self.finalText = turnResult.text
            } else if !self.streamingText.isEmpty {
                self.finalText = self.streamingText
            }
            self.status = .done
            for index in self.approvals.indices where self.approvals[index].resolvedOutcome == nil {
                self.approvals[index].inFlightDecision = nil
                self.approvals[index].isEditing = false
                self.approvals[index].isAwaitingPreview = false
                self.approvals[index].resolvedOutcome = .expired
                self.approvals[index].isExpired = true
            }
        case .cancelled:
            self.status = .cancelled
            for index in self.approvals.indices where self.approvals[index].resolvedOutcome == nil {
                self.approvals[index].inFlightDecision = nil
                self.approvals[index].isEditing = false
                self.approvals[index].isAwaitingPreview = false
                self.approvals[index].resolvedOutcome = .cancelled
            }
        case let .failed(failure):
            self.status = .failed(failure)
            self.failure = failure
            for index in self.approvals.indices where self.approvals[index].resolvedOutcome == nil {
                self.approvals[index].inFlightDecision = nil
                self.approvals[index].isEditing = false
                self.approvals[index].isAwaitingPreview = false
                self.approvals[index].resolvedOutcome = .expired
                self.approvals[index].isExpired = true
            }
        }
    }
}
