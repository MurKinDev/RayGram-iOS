import Foundation

// MARK: - Access policy

/// Only the owner can grant Telegram access. Absence of settings grants no access.
public struct RayAccessPolicy: Codable, Equatable, Sendable {
    public var allowCurrentChat: Bool
    public var allowedPeerIDs: Set<Int64>
    /// Ordered, account-local indexes for a single turn. Membership always comes from allowedPeerIDs.
    public var chatOrder: [Int64]?
    public var unreadOrder: [Int64]?
    public var personalOrder: [Int64]?

    public var orderedAllowedPeers: [Int64] {
        self.chatOrder?.filter { self.allowedPeerIDs.contains($0) } ?? self.allowedPeerIDs.sorted()
    }
    public var allowSearchOutsideCurrentChat: Bool
    public var allowContextTransfer: Bool
    public var allowMutatingActions: Bool
    public var allowStorage: Bool
    public var enabledTools: Set<String>
    public var maxContextWindow: Int?
    public var maxHistoryLimit: Int

    public init(
        allowCurrentChat: Bool = false,
        allowedPeerIDs: Set<Int64> = [],
        allowSearchOutsideCurrentChat: Bool = false,
        allowContextTransfer: Bool = false,
        allowMutatingActions: Bool = false,
        allowStorage: Bool = false,
        enabledTools: Set<String> = [],
        maxContextWindow: Int? = nil,
        maxHistoryLimit: Int = 50
    ) {
        self.allowCurrentChat = allowCurrentChat
        self.allowedPeerIDs = allowedPeerIDs
        self.allowSearchOutsideCurrentChat = allowSearchOutsideCurrentChat
        self.allowContextTransfer = allowContextTransfer
        self.allowMutatingActions = allowMutatingActions
        self.allowStorage = allowStorage
        self.enabledTools = enabledTools
        self.maxContextWindow = maxContextWindow
        self.maxHistoryLimit = maxHistoryLimit
    }

    public static let standard = RayAccessPolicy()

    /// Whether content of the chat with `peerID` may be read by Ray. The current chat counts as
    /// allowed only while `allowCurrentChat` is on; every other chat needs an explicit grant.
    public func allowsChat(peerID: Int64, isCurrent: Bool) -> Bool {
        if isCurrent {
            return self.allowCurrentChat
        }
        return self.allowedPeerIDs.contains(peerID)
    }

    public func allowsTool(_ name: String) -> Bool {
        if self.enabledTools.isEmpty {
            return true
        }
        return self.enabledTools.contains(name)
    }
}

// MARK: - Client context

/// Snapshot of the client state at the start of a turn. L2 of the prompt is built from it; no
/// text of the history enters this structure, only identifiers, titles and selection references.
public struct RayClientContextSnapshot: Codable, Equatable, Sendable {
    public let accountID: RayAccountID
    public let capabilityGeneration: Int
    public let currentChat: RayTelegramChatInfo?
    public let currentThreadID: Int64?
    public let selectedMessages: [RayTelegramMessageRef]
    public let draftDigest: String?
    public let capturedAt: Date
    /// Revoked or changed permissions invalidate the snapshot; the runner checks this value.
    public let accessRevision: Int

    public init(accountID: RayAccountID, capabilityGeneration: Int, currentChat: RayTelegramChatInfo?, currentThreadID: Int64?, selectedMessages: [RayTelegramMessageRef], draftDigest: String?, capturedAt: Date, accessRevision: Int = 0) {
        self.accountID = accountID
        self.capabilityGeneration = capabilityGeneration
        self.currentChat = currentChat
        self.currentThreadID = currentThreadID
        self.selectedMessages = selectedMessages
        self.draftDigest = draftDigest
        self.capturedAt = capturedAt
        self.accessRevision = accessRevision
    }
}

public protocol RayClientContextProviding: Sendable {
    func snapshot(accountID: RayAccountID, accessRevision: Int) async -> RayClientContextSnapshot?
}

// MARK: - Memory extension points (stage 09 hooks)

/// A single memory item shown to the model. Stage 09 implements the provider; stage 05 only asks
/// for an allowed, sanitized digest and relevant items.
public struct RayMemoryItem: Codable, Equatable, Sendable {
    public let id: String
    public let category: String
    public let content: String
    public let source: String?
    public let origin: RayOrigin
    public let audience: RayAudience
    public let createdAt: Date

    public init(id: String, category: String, content: String, source: String?, origin: RayOrigin, audience: RayAudience, createdAt: Date) {
        self.id = id
        self.category = category
        self.content = content
        self.source = source
        self.origin = origin
        self.audience = audience
        self.createdAt = createdAt
    }
}

public struct RayMemoryDigest: Codable, Equatable, Sendable {
    public let text: String
    public let revision: String

    public init(text: String, revision: String) {
        self.text = text
        self.revision = revision
    }

    public static let empty = RayMemoryDigest(text: "", revision: "empty")
}

public protocol RayMemoryProviding: Sendable {
    /// Static allowed summary (L1). Must not include ephemeral or untrusted data.
    func digest(audience: RayAudience) async -> RayMemoryDigest
    /// Relevant items (L4). Skipped for greetings and for short triggers.
    func relevant(query: String, audience: RayAudience, limit: Int) async -> [RayMemoryItem]
}

public struct RayNoMemoryProvider: RayMemoryProviding {
    public init() {}
    public func digest(audience: RayAudience) async -> RayMemoryDigest { return .empty }
    public func relevant(query: String, audience: RayAudience, limit: Int) async -> [RayMemoryItem] { return [] }
}

// MARK: - Tool previews and approvals

public struct RayToolPreview: Codable, Equatable, Sendable {
    public let accountID: String?
    public let recipientName: String?
    public let recipientDescription: String?
    public let chatTitle: String?
    public let threadTitle: String?
    public let replyToDescription: String?
    public let fullText: String?
    public let consequences: String
    public let targetBinding: String
    public let sourceDescription: String?
    public let isEditable: Bool
    /// True when a previous identical send exists for another operation; the UI warns about a
    /// deliberate repeat.
    public let isRepeatWarning: Bool

    public init(accountID: String?, recipientName: String?, recipientDescription: String?, chatTitle: String?, threadTitle: String?, replyToDescription: String?, fullText: String?, consequences: String, targetBinding: String, sourceDescription: String? = nil, isEditable: Bool = true, isRepeatWarning: Bool = false) {
        self.accountID = accountID
        self.recipientName = recipientName
        self.recipientDescription = recipientDescription
        self.chatTitle = chatTitle
        self.threadTitle = threadTitle
        self.replyToDescription = replyToDescription
        self.fullText = fullText
        self.consequences = consequences
        self.targetBinding = targetBinding
        self.sourceDescription = sourceDescription
        self.isEditable = isEditable
        self.isRepeatWarning = isRepeatWarning
    }
}

public protocol RayPreviewableTool: RayTool {
    /// Builds the confirmation preview from arguments without changing any external state.
    func preview(arguments: RayJSONValue, context: RayToolExecutionContext) async -> RayToolPreview?
}

public enum RayApprovalState: String, Codable, Sendable {
    case pending
    case granted
    case denied
    case expired
    case withdrawn
    case cancelled
    case superseded
}

public enum RayApprovalDecisionKind: String, Codable, Sendable {
    case approve
    case deny
    case expire
    case withdraw
    case cancel
}

public struct RayApprovalBinding: Codable, Equatable, Sendable {
    public let accountID: RayAccountID
    public let accountGeneration: Int
    public let sessionID: RaySessionID
    public let turnID: RayTurnID
    public let toolCallID: RayToolCallID
    public let operationID: RayOperationID
    public let effectClass: RayEffectClass
    public let effectKind: String
    public let targetBinding: String
    public let argumentsDigest: String
    public let turnStateVersion: Int

    public init(accountID: RayAccountID, accountGeneration: Int, sessionID: RaySessionID, turnID: RayTurnID, toolCallID: RayToolCallID, operationID: RayOperationID, effectClass: RayEffectClass, effectKind: String, targetBinding: String, argumentsDigest: String, turnStateVersion: Int) {
        self.accountID = accountID
        self.accountGeneration = accountGeneration
        self.sessionID = sessionID
        self.turnID = turnID
        self.toolCallID = toolCallID
        self.operationID = operationID
        self.effectClass = effectClass
        self.effectKind = effectKind
        self.targetBinding = targetBinding
        self.argumentsDigest = argumentsDigest
        self.turnStateVersion = turnStateVersion
    }
}

/// Durable record of an approval card. The full preview and the arguments are stored only when
/// retention and the owner's storage permission allow it; in ephemeral mode only the redacted
/// subject and digests are on disk.
public struct RayApprovalRecord: Codable, Equatable, Identifiable, Sendable {
    public let id: RayApprovalID
    public let binding: RayApprovalBinding
    public let subject: String
    public let preview: RayToolPreview?
    public let arguments: RayJSONValue?
    public let createdAt: Date
    public let deadline: Date
    public var state: RayApprovalState
    public var decision: RayApprovalDecisionKind?
    public var decidedBy: String?
    public var decidedAt: Date?
    /// Increases on every edit or decision; CAS uses it.
    public var version: Int

    public init(id: RayApprovalID, binding: RayApprovalBinding, subject: String, preview: RayToolPreview?, arguments: RayJSONValue?, createdAt: Date, deadline: Date, state: RayApprovalState = .pending, decision: RayApprovalDecisionKind? = nil, decidedBy: String? = nil, decidedAt: Date? = nil, version: Int = 1) {
        self.id = id
        self.binding = binding
        self.subject = subject
        self.preview = preview
        self.arguments = arguments
        self.createdAt = createdAt
        self.deadline = deadline
        self.state = state
        self.decision = decision
        self.decidedBy = decidedBy
        self.decidedAt = decidedAt
        self.version = version
    }
}

public struct RayApprovalID: RawRepresentable, Hashable, Codable, Sendable, CustomStringConvertible {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public var description: String { self.rawValue }
}

public struct RayApprovalCard: Codable, Equatable, Identifiable, Sendable {
    public let id: RayApprovalID
    public let binding: RayApprovalBinding
    public let subject: String
    public let preview: RayToolPreview?
    public let createdAt: Date
    public let deadline: Date
    public let version: Int
    public let isEditable: Bool

    public init(id: RayApprovalID, binding: RayApprovalBinding, subject: String, preview: RayToolPreview?, createdAt: Date, deadline: Date, version: Int, isEditable: Bool) {
        self.id = id
        self.binding = binding
        self.subject = subject
        self.preview = preview
        self.createdAt = createdAt
        self.deadline = deadline
        self.version = version
        self.isEditable = isEditable
    }
}

public enum RayApprovalDecisionOutcome: Codable, Equatable, Sendable {
    case approved
    case denied
    case expired
    case withdrawn
    case cancelled
    /// The user edited the arguments; the card stays pending with a new digest/preview.
    case edited
}

// MARK: - Tool journal and effect keys

public enum RayEffectClass: String, Codable, CaseIterable, Sendable {
    /// Reading local data (Telegram read tools, builtins, local session data).
    case localRead
    /// Transfer of data to an external LLM (already controlled by context transfer policy).
    case llmTransfer
    /// Writing to Ray's own storage (memory, settings).
    case storageWrite
    /// Changing client state (opening a chat/message, selecting, notification prefs).
    case clientStateChange
    /// Changing the Telegram draft.
    case draftChange
    /// Sending a message/reply into a Telegram chat.
    case messageSend
    /// Any other external side effect (reaction, delete, forward, pin, archive, edit, schedule).
    case externalEffect

    public var isMutating: Bool {
        switch self {
        case .localRead, .llmTransfer:
            return false
        case .storageWrite, .clientStateChange, .draftChange, .messageSend, .externalEffect:
            return true
        }
    }

    /// ADR-IOS-009: in v1 every send, reaction, schedule and other Telegram mutation needs an
    /// explicit card. Navigation details are handled by the tool's own confirmation policy.
    public var requiresOwnerConfirmation: Bool {
        switch self {
        case .localRead, .llmTransfer:
            return false
        case .storageWrite:
            return false
        case .clientStateChange:
            return false
        case .draftChange, .messageSend, .externalEffect:
            return true
        }
    }
}

public enum RayConfirmationPolicy: String, Codable, Sendable {
    case none
    case always
}

public enum RayEffectReceipt: String, Codable, Sendable {
    case notStarted = "not_started"
    case readCompleted = "read_completed"
    case failedNoEffect = "failed_no_effect"
    case mutationCommitted = "mutation_committed"
    case uncertain
}

public enum RayToolJournalStatus: String, Codable, Sendable {
    case started
    case gated
    case approved
    case ok
    case error
    case timeout
    case denied
    case interrupted
    case blocked
    case unavailable
}

public struct RayEffectKey: Codable, Equatable, Hashable, Sendable {
    public let operationID: RayOperationID
    public let effectKind: String
    public let targetBinding: String
    public let argumentsDigest: String

    public init(operationID: RayOperationID, effectKind: String, targetBinding: String, argumentsDigest: String) {
        self.operationID = operationID
        self.effectKind = effectKind
        self.targetBinding = targetBinding
        self.argumentsDigest = argumentsDigest
    }

    public var storageKey: String {
        return [self.operationID.rawValue, self.effectKind, self.targetBinding, self.argumentsDigest]
            .map { String($0.utf8.count) + ":" + $0 }.joined()
    }
}

public struct RayToolJournalEntry: Codable, Equatable, Sendable {
    public let callID: RayToolCallID
    public let sessionID: RaySessionID
    public let turnID: RayTurnID
    public let iteration: Int
    public let name: String
    public let operationID: RayOperationID
    public let argumentsDigest: String
    public let effectClass: RayEffectClass
    public let effectKey: RayEffectKey?
    public var status: RayToolJournalStatus
    public var receipt: RayEffectReceipt?
    public var approvalID: RayApprovalID?
    public let startedAt: Date
    public var finishedAt: Date?

    public init(callID: RayToolCallID, sessionID: RaySessionID, turnID: RayTurnID, iteration: Int, name: String, operationID: RayOperationID, argumentsDigest: String, effectClass: RayEffectClass, effectKey: RayEffectKey?, status: RayToolJournalStatus, receipt: RayEffectReceipt?, approvalID: RayApprovalID? = nil, startedAt: Date, finishedAt: Date?) {
        self.callID = callID
        self.sessionID = sessionID
        self.turnID = turnID
        self.iteration = iteration
        self.name = name
        self.operationID = operationID
        self.argumentsDigest = argumentsDigest
        self.effectClass = effectClass
        self.effectKey = effectKey
        self.status = status
        self.receipt = receipt
        self.approvalID = approvalID
        self.startedAt = startedAt
        self.finishedAt = finishedAt
    }
}

// MARK: - Compaction and archive

public struct RayArchiveHit: Codable, Equatable, Sendable {
    public let sessionID: RaySessionID
    public let sequence: RayMessageSequence
    public let role: RayRole
    public let snippet: String
    public let createdAt: Date

    public init(sessionID: RaySessionID, sequence: RayMessageSequence, role: RayRole, snippet: String, createdAt: Date) {
        self.sessionID = sessionID
        self.sequence = sequence
        self.role = role
        self.snippet = snippet
        self.createdAt = createdAt
    }
}

public struct RayCompactionCommit: Codable, Equatable, Sendable {
    public let sessionID: RaySessionID
    /// Number of active messages the caller saw before compaction; CAS condition.
    public let expectedActiveCount: Int
    public let compactedThrough: RayMessageSequence
    public let archiveMessages: [RayMessage]
    public let summaryMessage: RayMessage
    /// The summary that produced this archive, for the durable summary table.
    public let summaryText: String

    public init(sessionID: RaySessionID, expectedActiveCount: Int, compactedThrough: RayMessageSequence, archiveMessages: [RayMessage], summaryMessage: RayMessage, summaryText: String) {
        self.sessionID = sessionID
        self.expectedActiveCount = expectedActiveCount
        self.compactedThrough = compactedThrough
        self.archiveMessages = archiveMessages
        self.summaryMessage = summaryMessage
        self.summaryText = summaryText
    }
}

// MARK: - Telegram boundary models

public enum RayTelegramChatType: String, Codable, Sendable {
    case privateChat
    case bot
    case group
    case supergroup
    case channel
    case savedMessages
    case secretChat
    case unknown
}

public enum RayTelegramMessageKind: String, Codable, Sendable {
    case text
    case photo
    case video
    case document
    case voice
    case audio
    case animation
    case sticker
    case poll
    case location
    case contact
    case album
    case service
    case other
}

public struct RayTelegramMessageRef: Hashable, Codable, Sendable, CustomStringConvertible {
    public let accountID: RayAccountID
    public let peerID: Int64
    public let namespace: Int32
    public let messageID: Int32
    public let threadID: Int64?

    public init(accountID: RayAccountID, peerID: Int64, namespace: Int32 = 0, messageID: Int32, threadID: Int64? = nil) {
        self.accountID = accountID
        self.peerID = peerID
        self.namespace = namespace
        self.messageID = messageID
        self.threadID = threadID
    }

    public var description: String {
        var parts = "\(self.peerID):\(self.namespace):\(self.messageID)"
        if let threadID {
            parts += "@\(threadID)"
        }
        return parts
    }

    /// Wire representation with a stable short reference for the model. Never a merged number.
    public var modelReference: String {
        var ref = "\(self.peerID):\(self.namespace):\(self.messageID)"
        if let threadID {
            ref += ":\(threadID)"
        }
        return ref
    }
}

public struct RayTelegramChatRef: Hashable, Codable, Sendable, CustomStringConvertible {
    public let accountID: RayAccountID
    public let peerID: Int64
    public let threadID: Int64?

    public init(accountID: RayAccountID, peerID: Int64, threadID: Int64? = nil) {
        self.accountID = accountID
        self.peerID = peerID
        self.threadID = threadID
    }

    public var description: String {
        if let threadID {
            return "\(self.peerID)@\(threadID)"
        }
        return "\(self.peerID)"
    }
}

public struct RayTelegramChatProtection: Codable, Equatable, Sendable {
    public let isSecretChat: Bool
    public let isProtectedByApp: Bool
    public let isPasscodeProtected: Bool
    public let hasAutoDelete: Bool
    public let disallowsCopying: Bool
    public let isBlocked: Bool
    public let isHidden: Bool
    public let reason: String?

    public init(isSecretChat: Bool = false, isProtectedByApp: Bool = false, isPasscodeProtected: Bool = false, hasAutoDelete: Bool = false, disallowsCopying: Bool = false, isBlocked: Bool = false, isHidden: Bool = false, reason: String? = nil) {
        self.isSecretChat = isSecretChat
        self.isProtectedByApp = isProtectedByApp
        self.isPasscodeProtected = isPasscodeProtected
        self.hasAutoDelete = hasAutoDelete
        self.disallowsCopying = disallowsCopying
        self.isBlocked = isBlocked
        self.isHidden = isHidden
        self.reason = reason
    }

    public static let open = RayTelegramChatProtection()

    public var isRestrictedForRay: Bool {
        return self.isSecretChat || self.isProtectedByApp || self.isPasscodeProtected || self.hasAutoDelete || self.disallowsCopying || self.isBlocked || self.isHidden
    }
}

public struct RayTelegramChatInfo: Codable, Equatable, Sendable {
    public let peerID: Int64
    public let type: RayTelegramChatType
    public let title: String
    public let username: String?
    public let isForum: Bool
    public let isMuted: Bool
    public let isArchived: Bool
    public let isPinned: Bool
    public let participantsCount: Int?
    public let unreadCount: Int
    public let canSendMessages: Bool
    public let canReadHistory: Bool
    public let protection: RayTelegramChatProtection
    public let restrictions: [String]
    public let isCurrent: Bool

    public init(peerID: Int64, type: RayTelegramChatType, title: String, username: String? = nil, isForum: Bool = false, isMuted: Bool = false, isArchived: Bool = false, isPinned: Bool = false, participantsCount: Int? = nil, unreadCount: Int = 0, canSendMessages: Bool = true, canReadHistory: Bool = true, protection: RayTelegramChatProtection = .open, restrictions: [String] = [], isCurrent: Bool = false) {
        self.peerID = peerID
        self.type = type
        self.title = title
        self.username = username
        self.isForum = isForum
        self.isMuted = isMuted
        self.isArchived = isArchived
        self.isPinned = isPinned
        self.participantsCount = participantsCount
        self.unreadCount = unreadCount
        self.canSendMessages = canSendMessages
        self.canReadHistory = canReadHistory
        self.protection = protection
        self.restrictions = restrictions
        self.isCurrent = isCurrent
    }
}

public struct RayTelegramMember: Codable, Equatable, Sendable {
    public let id: Int64
    public let displayName: String
    public let username: String?
    public let isAdmin: Bool
    public let isOwner: Bool

    public init(id: Int64, displayName: String, username: String? = nil, isAdmin: Bool = false, isOwner: Bool = false) {
        self.id = id
        self.displayName = displayName
        self.username = username
        self.isAdmin = isAdmin
        self.isOwner = isOwner
    }
}

public struct RayTelegramMessage: Codable, Equatable, Sendable {
    /// Aggregate reactions only. Never expose a list of reacting accounts.
    public var reactionSummary: String?
    public let ref: RayTelegramMessageRef
    public let authorID: Int64?
    public let authorName: String?
    public let isOutgoing: Bool
    public let isOwn: Bool
    /// nil for older snapshots where authorship cannot be verified.
    public let isForwarded: Bool?
    public let date: Date
    public let editDate: Date?
    public let kind: RayTelegramMessageKind
    public let text: String?
    public let caption: String?
    public let mediaDescription: String?
    public let replyTo: RayTelegramMessageRef?
    public let forumTopicID: Int64?
    public let isUnread: Bool
    public let isUnavailable: Bool
    public let isDeleted: Bool
    public let isService: Bool
    public let isAlbum: Bool
    public let albumID: String?
    public let hasProtectedContent: Bool
    public let isPaid: Bool
    public let restrictions: [String]

    public init(ref: RayTelegramMessageRef, authorID: Int64?, authorName: String?, isOutgoing: Bool, isOwn: Bool, isForwarded: Bool? = nil, date: Date, editDate: Date? = nil, kind: RayTelegramMessageKind, text: String?, caption: String? = nil, mediaDescription: String? = nil, replyTo: RayTelegramMessageRef? = nil, forumTopicID: Int64? = nil, isUnread: Bool = false, isUnavailable: Bool = false, isDeleted: Bool = false, isService: Bool = false, isAlbum: Bool = false, albumID: String? = nil, hasProtectedContent: Bool = false, isPaid: Bool = false, restrictions: [String] = []) {
        self.ref = ref
        self.authorID = authorID
        self.authorName = authorName
        self.isOutgoing = isOutgoing
        self.isOwn = isOwn
        self.isForwarded = isForwarded
        self.date = date
        self.editDate = editDate
        self.kind = kind
        self.text = text
        self.caption = caption
        self.mediaDescription = mediaDescription
        self.replyTo = replyTo
        self.forumTopicID = forumTopicID
        self.isUnread = isUnread
        self.isUnavailable = isUnavailable
        self.isDeleted = isDeleted
        self.isService = isService
        self.isAlbum = isAlbum
        self.albumID = albumID
        self.hasProtectedContent = hasProtectedContent
        self.isPaid = isPaid
        self.restrictions = restrictions
    }

    public var isReadable: Bool {
        return !self.isUnavailable && !self.isDeleted && !self.isService && !self.hasProtectedContent
    }

    public var displayText: String {
        let base = self.text ?? self.caption ?? ""
        if let mediaDescription, !mediaDescription.isEmpty {
            return base.isEmpty ? "[\(mediaDescription)]" : base + " [\(mediaDescription)]"
        }
        return base
    }
}

public struct RayTelegramMessageRead: Codable, Equatable, Sendable {
    public let ref: RayTelegramMessageRef
    public let message: RayTelegramMessage?
    public let status: String
    public let note: String?

    public init(ref: RayTelegramMessageRef, message: RayTelegramMessage?, status: String, note: String? = nil) {
        self.ref = ref
        self.message = message
        self.status = status
        self.note = note
    }
}

public struct RayTelegramHistoryRequest: Codable, Equatable, Sendable {
    public let chat: RayTelegramChatRef
    public let limit: Int
    public let beforeMessageID: Int32?
    public let offsetID: Int32?
    public let fromDate: Date?
    public let toDate: Date?
    public let topicID: Int64?

    public init(chat: RayTelegramChatRef, limit: Int, beforeMessageID: Int32? = nil, offsetID: Int32? = nil, fromDate: Date? = nil, toDate: Date? = nil, topicID: Int64? = nil) {
        self.chat = chat
        self.limit = limit
        self.beforeMessageID = beforeMessageID
        self.offsetID = offsetID
        self.fromDate = fromDate
        self.toDate = toDate
        self.topicID = topicID
    }
}

public struct RayTelegramHistoryPage: Codable, Equatable, Sendable {
    public let messages: [RayTelegramMessage]
    public let hasMore: Bool
    public let nextCursor: Int32?
    public let partial: Bool
    public let note: String?

    public init(messages: [RayTelegramMessage], hasMore: Bool, nextCursor: Int32?, partial: Bool, note: String? = nil) {
        self.messages = messages
        self.hasMore = hasMore
        self.nextCursor = nextCursor
        self.partial = partial
        self.note = note
    }
}

public struct RayTelegramSearchRequest: Codable, Equatable, Sendable {
    public var kind: RayTelegramMessageKind?
    public var chatOffset: Int?
    public let query: String?
    public let chat: RayTelegramChatRef?
    /// Explicit topic restriction; when nil the current topic of the chat is used if known.
    public let topicID: Int64?
    public let fromUserID: Int64?
    public let fromDate: Date?
    public let toDate: Date?
    public let limit: Int
    public let offset: Int
    public let includeOtherChats: Bool

    public init(query: String?, chat: RayTelegramChatRef?, topicID: Int64?, fromUserID: Int64? = nil, fromDate: Date? = nil, toDate: Date? = nil, limit: Int = 20, offset: Int = 0, includeOtherChats: Bool = false) {
        self.query = query
        self.chat = chat
        self.topicID = topicID
        self.fromUserID = fromUserID
        self.fromDate = fromDate
        self.toDate = toDate
        self.limit = limit
        self.offset = offset
        self.includeOtherChats = includeOtherChats
    }
}

public struct RayTelegramSearchResponse: Codable, Equatable, Sendable {
    public var nextChatOffset: Int?
    public let hits: [RayTelegramMessage]
    public let hasMore: Bool
    public let partial: Bool
    public let scopeDescription: String
    public let note: String?
    public let requiresNetwork: Bool

    public init(hits: [RayTelegramMessage], hasMore: Bool, partial: Bool, scopeDescription: String, note: String? = nil, requiresNetwork: Bool = false) {
        self.hits = hits
        self.hasMore = hasMore
        self.partial = partial
        self.scopeDescription = scopeDescription
        self.note = note
        self.requiresNetwork = requiresNetwork
    }
}

public struct RayTelegramMessageContext: Codable, Equatable, Sendable {
    public let target: RayTelegramMessage?
    public let before: [RayTelegramMessage]
    public let after: [RayTelegramMessage]
    public let replyChain: [RayTelegramMessage]
    public let partial: Bool
    public let note: String?

    public init(target: RayTelegramMessage?, before: [RayTelegramMessage], after: [RayTelegramMessage], replyChain: [RayTelegramMessage], partial: Bool, note: String? = nil) {
        self.target = target
        self.before = before
        self.after = after
        self.replyChain = replyChain
        self.partial = partial
        self.note = note
    }
}

public struct RayTelegramChatListPage: Codable, Equatable, Sendable {
    public let chats: [RayTelegramChatInfo]
    public let hasMore: Bool
    public let nextOffset: Int?
    public let partial: Bool
    public let note: String?

    public init(chats: [RayTelegramChatInfo], hasMore: Bool, nextOffset: Int?, partial: Bool, note: String? = nil) {
        self.chats = chats
        self.hasMore = hasMore
        self.nextOffset = nextOffset
        self.partial = partial
        self.note = note
    }
}

public struct RayTelegramSelection: Codable, Equatable, Sendable {
    public var hasStoredDraft: Bool?
    public let currentChat: RayTelegramChatInfo?
    public let currentThreadID: Int64?
    public let selectedMessages: [RayTelegramMessageRef]
    public let draftText: String?
    public let draftDigest: String?

    public init(currentChat: RayTelegramChatInfo?, currentThreadID: Int64?, selectedMessages: [RayTelegramMessageRef], draftText: String?, draftDigest: String?) {
        self.currentChat = currentChat
        self.currentThreadID = currentThreadID
        self.selectedMessages = selectedMessages
        self.draftText = draftText
        self.draftDigest = draftDigest
    }
}

public struct RayTelegramCurrentChat: Codable, Equatable, Sendable {
    public let chat: RayTelegramChatInfo
    public let threadID: Int64?
    public let threadTitle: String?
    public let selectedMessages: [RayTelegramMessageRef]

    public init(chat: RayTelegramChatInfo, threadID: Int64?, threadTitle: String?, selectedMessages: [RayTelegramMessageRef]) {
        self.chat = chat
        self.threadID = threadID
        self.threadTitle = threadTitle
        self.selectedMessages = selectedMessages
    }
}

public struct RayTelegramDraftRequest: Codable, Equatable, Sendable {
    public let chat: RayTelegramChatRef
    public let replyTo: RayTelegramMessageRef?
    public let text: String
    public let expectedDraftDigest: String?
    public let allowReplaceExisting: Bool

    public init(chat: RayTelegramChatRef, replyTo: RayTelegramMessageRef?, text: String, expectedDraftDigest: String?, allowReplaceExisting: Bool = false) {
        self.chat = chat
        self.replyTo = replyTo
        self.text = text
        self.expectedDraftDigest = expectedDraftDigest
        self.allowReplaceExisting = allowReplaceExisting
    }
}

public struct RayTelegramDraftPreview: Codable, Equatable, Sendable {
    public let chat: RayTelegramChatRef
    public let recipientName: String?
    public let chatTitle: String?
    public let threadTitle: String?
    public let replyTo: RayTelegramMessageRef?
    public let replyToDescription: String?
    public let text: String
    public let targetBinding: String
    public let existingDraftText: String?
    public let existingDraftDigest: String?

    public init(chat: RayTelegramChatRef, recipientName: String?, chatTitle: String?, threadTitle: String?, replyTo: RayTelegramMessageRef?, replyToDescription: String?, text: String, targetBinding: String, existingDraftText: String?, existingDraftDigest: String?) {
        self.chat = chat
        self.recipientName = recipientName
        self.chatTitle = chatTitle
        self.threadTitle = threadTitle
        self.replyTo = replyTo
        self.replyToDescription = replyToDescription
        self.text = text
        self.targetBinding = targetBinding
        self.existingDraftText = existingDraftText
        self.existingDraftDigest = existingDraftDigest
    }
}

public struct RayTelegramDraftResult: Codable, Equatable, Sendable {
    public let written: Bool
    public let conflict: Bool
    public let existingDraftDigest: String?
    public let note: String?

    public init(written: Bool, conflict: Bool, existingDraftDigest: String? = nil, note: String? = nil) {
        self.written = written
        self.conflict = conflict
        self.existingDraftDigest = existingDraftDigest
        self.note = note
    }
}

public struct RayTelegramSendRequest: Codable, Equatable, Sendable {
    public let chat: RayTelegramChatRef
    public let replyTo: RayTelegramMessageRef?
    public let text: String
    public let scheduleDate: Date?
    public let silent: Bool
    public let operationID: RayOperationID
    public let effectKey: String
    public let originTurnID: RayTurnID

    public init(chat: RayTelegramChatRef, replyTo: RayTelegramMessageRef?, text: String, scheduleDate: Date? = nil, silent: Bool = false, operationID: RayOperationID, effectKey: String, originTurnID: RayTurnID) {
        self.chat = chat
        self.replyTo = replyTo
        self.text = text
        self.scheduleDate = scheduleDate
        self.silent = silent
        self.operationID = operationID
        self.effectKey = effectKey
        self.originTurnID = originTurnID
    }
}

public enum RayTelegramDeliveryStatus: String, Codable, Sendable {
    case queued
    case sent
    case failed
    case unknown
}

public struct RayTelegramSendResult: Codable, Equatable, Sendable {
    public let localMessageIDs: [String]
    public let status: RayTelegramDeliveryStatus
    public let note: String?

    public init(localMessageIDs: [String], status: RayTelegramDeliveryStatus, note: String? = nil) {
        self.localMessageIDs = localMessageIDs
        self.status = status
        self.note = note
    }
}

public struct RayTelegramReactionRequest: Codable, Equatable, Sendable {
    public let message: RayTelegramMessageRef
    public let reaction: String

    public init(message: RayTelegramMessageRef, reaction: String) {
        self.message = message
        self.reaction = reaction
    }
}

public struct RayTelegramEditRequest: Codable, Equatable, Sendable {
    public let message: RayTelegramMessageRef
    public let text: String

    public init(message: RayTelegramMessageRef, text: String) {
        self.message = message
        self.text = text
    }
}

public struct RayTelegramForwardRequest: Codable, Equatable, Sendable {
    public let source: RayTelegramMessageRef
    public let destination: RayTelegramChatRef

    public init(source: RayTelegramMessageRef, destination: RayTelegramChatRef) {
        self.source = source
        self.destination = destination
    }
}

public struct RayTelegramDeleteRequest: Codable, Equatable, Sendable {
    public let messages: [RayTelegramMessageRef]

    public init(messages: [RayTelegramMessageRef]) {
        self.messages = messages
    }
}

public struct RayTelegramChatStateRequest: Codable, Equatable, Sendable {
    public let chat: RayTelegramChatRef
    public let value: Bool

    public init(chat: RayTelegramChatRef, value: Bool) {
        self.chat = chat
        self.value = value
    }
}

public struct RayTelegramPinRequest: Codable, Equatable, Sendable {
    public let message: RayTelegramMessageRef
    public let pinned: Bool

    public init(message: RayTelegramMessageRef, pinned: Bool) {
        self.message = message
        self.pinned = pinned
    }
}

public enum RayTelegramError: Error, Equatable, Sendable {
    case notFound
    case unavailable
    case protected(reason: String?)
    case forbidden(String)
    case noSelection
    case ambiguous(String)
    case unsupported(String)
    case network(String)
    case cancelled
    case failed(String)

    public var message: String {
        switch self {
        case .notFound: return "not found"
        case .unavailable: return "unavailable"
        case let .protected(reason): return reason ?? "chat is protected"
        case let .forbidden(detail): return detail
        case .noSelection: return "nothing is selected"
        case let .ambiguous(detail): return detail
        case let .unsupported(detail): return detail
        case let .network(detail): return detail
        case .cancelled: return "cancelled"
        case let .failed(detail): return detail
        }
    }
}

public struct RayTelegramCapabilities: Codable, Equatable, Sendable {
    public let canDraft: Bool
    public let canReact: Bool
    public let canSchedule: Bool
    public let canEdit: Bool
    public let canForward: Bool
    public let canDelete: Bool
    public let canArchive: Bool
    public let canPin: Bool
    public let canMute: Bool

    public init(canDraft: Bool, canReact: Bool, canSchedule: Bool, canEdit: Bool, canForward: Bool, canDelete: Bool, canArchive: Bool, canPin: Bool, canMute: Bool) {
        self.canDraft = canDraft
        self.canReact = canReact
        self.canSchedule = canSchedule
        self.canEdit = canEdit
        self.canForward = canForward
        self.canDelete = canDelete
        self.canArchive = canArchive
        self.canPin = canPin
        self.canMute = canMute
    }

    public static let readOnly = RayTelegramCapabilities(canDraft: false, canReact: false, canSchedule: false, canEdit: false, canForward: false, canDelete: false, canArchive: false, canPin: false, canMute: false)
}

/// The only boundary between the agent tools and Telegram. The real implementation lives in
/// RGRayAgent and uses the client's account; tests use a mock that records every call and never
/// deduplicates on its own.
public protocol RayTelegramService: RayTelegramReading, RayTelegramActing {}

public protocol RayTelegramReading: Sendable {
    var accountID: RayAccountID { get }

    // Context
    func currentChat() async -> RayTelegramCurrentChat?
    func selectedMessages() async -> RayTelegramSelection
    func chatInfo(_ chat: RayTelegramChatRef) async -> Result<RayTelegramChatInfo, RayTelegramError>
    func protection(of chat: RayTelegramChatRef) async -> RayTelegramChatProtection

    // Reading (never changes read index / receipts / online status)
    func readMessages(_ refs: [RayTelegramMessageRef]) async -> [RayTelegramMessageRead]
    func chatHistory(_ request: RayTelegramHistoryRequest) async -> Result<RayTelegramHistoryPage, RayTelegramError>
    func searchMessages(_ request: RayTelegramSearchRequest) async -> Result<RayTelegramSearchResponse, RayTelegramError>
    func messageContext(for ref: RayTelegramMessageRef, before: Int, after: Int) async -> Result<RayTelegramMessageContext, RayTelegramError>
    func listChats(limit: Int, offset: Int) async -> Result<RayTelegramChatListPage, RayTelegramError>
    func searchChats(query: String, limit: Int) async -> Result<[RayTelegramChatInfo], RayTelegramError>
    func unreadMessages(chats: [RayTelegramChatRef]?, limit: Int) async -> Result<RayTelegramHistoryPage, RayTelegramError>
    func myRecentMessages(chat: RayTelegramChatRef, threadID: Int64?, limit: Int) async -> Result<[RayTelegramMessage], RayTelegramError>
    func members(of chat: RayTelegramChatRef, limit: Int) async -> Result<[RayTelegramMember], RayTelegramError>

}

public protocol RayTelegramActing: Sendable {
    var accountID: RayAccountID { get }
    var capabilities: RayTelegramCapabilities { get }

    // Drafts
    func draftPreview(_ request: RayTelegramDraftRequest) async -> Result<RayTelegramDraftPreview, RayTelegramError>
    func writeDraft(_ request: RayTelegramDraftRequest) async -> Result<RayTelegramDraftResult, RayTelegramError>

    // Actions
    func sendMessage(_ request: RayTelegramSendRequest) async -> Result<RayTelegramSendResult, RayTelegramError>
    func deliveryStatus(localMessageID: String) async -> RayTelegramDeliveryStatus
    func openMessage(_ ref: RayTelegramMessageRef) async -> Result<Void, RayTelegramError>
    func openChat(_ chat: RayTelegramChatRef) async -> Result<Void, RayTelegramError>

    // Second queue (implemented only when capabilities say so)
    func setReaction(_ request: RayTelegramReactionRequest) async -> Result<Void, RayTelegramError>
    func editMessage(_ request: RayTelegramEditRequest) async -> Result<Void, RayTelegramError>
    func forwardMessage(_ request: RayTelegramForwardRequest) async -> Result<Void, RayTelegramError>
    func deleteMessages(_ request: RayTelegramDeleteRequest) async -> Result<Void, RayTelegramError>
    func setArchived(_ request: RayTelegramChatStateRequest) async -> Result<Void, RayTelegramError>
    func setPinned(_ request: RayTelegramPinRequest) async -> Result<Void, RayTelegramError>
    func setMuted(_ request: RayTelegramChatStateRequest) async -> Result<Void, RayTelegramError>
    func scheduleMessage(_ request: RayTelegramSendRequest) async -> Result<RayTelegramSendResult, RayTelegramError>
}
