import Foundation
import RayContracts

// MARK: - Names

enum RGRayActionToolName {
    static let previewReply = "tg_preview_reply"
    static let writeDraft = "tg_write_draft"
    static let send = "tg_send"
    static let reply = "tg_reply"
    static let openMessage = "tg_open_message"
    static let openChat = "tg_open_chat"
    static let react = "tg_react"
    static let schedule = "tg_schedule"
    static let edit = "tg_edit"
    static let forward = "tg_forward"
    static let delete = "tg_delete"
    static let archive = "tg_archive"
    static let pin = "tg_pin"
    static let mute = "tg_mute"
}

// MARK: - Errors

struct RGRayActionValidationFailure: Error, Equatable, Sendable {
    let message: String

    init(_ message: String) {
        self.message = message
    }
}

// MARK: - Argument parsing

enum RGRayActionParsing {
    private static let maxReferenceLength = 160
    private static let maxTextUTF16Length = 4096

    static func object(_ arguments: RayJSONValue) throws -> [String: RayJSONValue] {
        guard let object = arguments.objectValue else {
            throw RGRayActionValidationFailure("arguments must be an object")
        }
        return object
    }

    static func requiredString(_ object: [String: RayJSONValue], _ name: String) throws -> String {
        guard let value = object[name]?.stringValue, !value.isEmpty else {
            throw RGRayActionValidationFailure("missing or invalid parameter: \(name)")
        }
        return value
    }

    static func optionalString(_ object: [String: RayJSONValue], _ name: String) throws -> String? {
        guard let field = object[name] else {
            return nil
        }
        guard let value = field.stringValue else {
            throw RGRayActionValidationFailure("invalid parameter: \(name)")
        }
        return value
    }

    static func requiredBool(_ object: [String: RayJSONValue], _ name: String) throws -> Bool {
        guard let value = object[name]?.boolValue else {
            throw RGRayActionValidationFailure("missing or invalid parameter: \(name)")
        }
        return value
    }

    static func optionalBool(_ object: [String: RayJSONValue], _ name: String, default defaultValue: Bool) throws -> Bool {
        guard let field = object[name] else {
            return defaultValue
        }
        guard let value = field.boolValue else {
            throw RGRayActionValidationFailure("invalid parameter: \(name)")
        }
        return value
    }

    static func requiredArray(_ object: [String: RayJSONValue], _ name: String) throws -> [RayJSONValue] {
        guard let value = object[name]?.arrayValue else {
            throw RGRayActionValidationFailure("missing or invalid parameter: \(name)")
        }
        return value
    }

    static func decimalInt64(_ raw: String) -> Int64? {
        guard !raw.isEmpty, raw.utf8.count <= 20 else {
            return nil
        }
        var digits = raw[...]
        if digits.first == "-" {
            digits = digits.dropFirst()
        }
        guard !digits.isEmpty, digits.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }) else {
            return nil
        }
        if raw.hasPrefix("-0") || (digits.count > 1 && digits.first == "0") {
            return nil
        }
        guard let value = Int64(raw), value != Int64.min else {
            return nil
        }
        return value
    }

    static func decimalInt32(_ raw: String) -> Int32? {
        guard let value = decimalInt64(raw), let exact = Int32(exactly: value) else {
            return nil
        }
        return exact
    }

    static func peerID(_ object: [String: RayJSONValue], _ name: String = "peer_id") throws -> Int64 {
        let raw = try requiredString(object, name)
        guard let value = decimalInt64(raw), value != 0 else {
            throw RGRayActionValidationFailure("invalid decimal peer id in \(name)")
        }
        return value
    }

    static func threadID(_ object: [String: RayJSONValue], _ name: String = "thread_id") throws -> Int64? {
        guard let raw = try optionalString(object, name) else {
            return nil
        }
        guard let value = decimalInt64(raw), value > 0 else {
            throw RGRayActionValidationFailure("invalid decimal thread id in \(name)")
        }
        return value
    }

    static func text(_ object: [String: RayJSONValue], _ name: String = "text") throws -> String {
        let value = try requiredString(object, name)
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw RGRayActionValidationFailure("text must not be empty")
        }
        guard value.utf16.count <= maxTextUTF16Length else {
            throw RGRayActionValidationFailure("text is too long")
        }
        return value
    }

    static func modelReference(_ raw: String, accountID: RayAccountID) throws -> RayTelegramMessageRef {
        guard raw.utf8.count <= maxReferenceLength else {
            throw RGRayActionValidationFailure("message reference is too long")
        }
        let parts = raw.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3 || parts.count == 4 else {
            throw RGRayActionValidationFailure("invalid message reference")
        }
        guard let peerID = decimalInt64(String(parts[0])), peerID != 0 else {
            throw RGRayActionValidationFailure("invalid peer in message reference")
        }
        guard let namespace = decimalInt32(String(parts[1])), namespace >= 0 else {
            throw RGRayActionValidationFailure("invalid namespace in message reference")
        }
        guard let messageID = decimalInt32(String(parts[2])), messageID > 0 else {
            throw RGRayActionValidationFailure("invalid message id in message reference")
        }
        var threadID: Int64?
        if parts.count == 4 {
            guard let parsedThread = decimalInt64(String(parts[3])), parsedThread > 0 else {
                throw RGRayActionValidationFailure("invalid thread in message reference")
            }
            threadID = parsedThread
        }
        return RayTelegramMessageRef(accountID: accountID, peerID: peerID, namespace: namespace, messageID: messageID, threadID: threadID)
    }

    static func reference(_ object: [String: RayJSONValue], _ name: String, accountID: RayAccountID) throws -> RayTelegramMessageRef {
        let raw = try requiredString(object, name)
        return try modelReference(raw, accountID: accountID)
    }

    static func references(_ object: [String: RayJSONValue], _ name: String, accountID: RayAccountID) throws -> [RayTelegramMessageRef] {
        let values = try requiredArray(object, name)
        guard !values.isEmpty, values.count <= 20 else {
            throw RGRayActionValidationFailure("\(name) must contain 1...20 references")
        }
        var seen = Set<RayTelegramMessageRef>()
        var result: [RayTelegramMessageRef] = []
        for value in values {
            guard let raw = value.stringValue else {
                throw RGRayActionValidationFailure("invalid reference in \(name)")
            }
            let ref = try modelReference(raw, accountID: accountID)
            guard seen.insert(ref).inserted else {
                throw RGRayActionValidationFailure("duplicate reference in \(name)")
            }
            result.append(ref)
        }
        return result
    }

    static func scheduleTimestamp(_ object: [String: RayJSONValue], _ name: String = "schedule_at") throws -> Int64 {
        let raw = try requiredString(object, name)
        guard let value = decimalInt64(raw), value > 0 else {
            throw RGRayActionValidationFailure("invalid decimal unix timestamp in \(name)")
        }
        return value
    }

    static func reaction(_ object: [String: RayJSONValue], _ name: String = "reaction") throws -> String {
        let value = try requiredString(object, name)
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty, normalized == value, normalized.count <= 64 else {
            throw RGRayActionValidationFailure("invalid or too long reaction")
        }
        let lowered = normalized.lowercased()
        guard lowered != "stars" && lowered != "star" && lowered != "paid" else {
            throw RGRayActionValidationFailure("paid reactions are not allowed")
        }
        return normalized
    }
}

// MARK: - Authorization and scope

enum RGRayActionAuthorization {
    /// Checks trusted runtime authorization before any reader or action call. The account id always
    /// comes from the runtime context, never from arguments.
    static func denial(tool: String, context: RayToolExecutionContext, actionsAccountID: RayAccountID, readerAccountID: RayAccountID, requiresMutation: Bool) -> String? {
        guard context.authorization.allows(tool: tool) else {
            return "tool is not authorized in this runtime"
        }
        guard context.accessPolicy.allowsTool(tool) else {
            return "tool is disabled by the access policy"
        }
        guard context.accountID == actionsAccountID else {
            return "actions adapter account does not match the runtime account"
        }
        guard context.accountID == readerAccountID else {
            return "reader account does not match the runtime account"
        }
        guard let snapshot = context.clientContext else {
            return "missing trusted client context"
        }
        guard snapshot.accountID == context.accountID else {
            return "client snapshot account does not match the runtime account"
        }
        if requiresMutation && !context.accessPolicy.allowMutatingActions {
            return "mutating Telegram actions are disabled"
        }
        return nil
    }

    static func executionDenial(tool: String, context: RayToolExecutionContext) -> String? {
        let operationID = context.operationID.rawValue
        if operationID.isEmpty || operationID == "op-unknown" {
            return "a real operation id is required for this action"
        }
        guard let approved = context.approvedEffect else {
            return "an approved effect key is required for this action"
        }
        guard approved.operationID == context.operationID else {
            return "approved effect operation id does not match the runtime operation"
        }
        guard approved.effectKind == tool else {
            return "approved effect kind does not match this tool"
        }
        return nil
    }
}

enum RGRayActionScope {
    /// Only the current chat (with the exact current thread/topic) or an explicitly allowed peer
    /// chat may be targeted. A different thread inside the current chat is never accepted.
    static func denial(peerID: Int64, threadID: Int64?, policy: RayAccessPolicy, snapshot: RayClientContextSnapshot) -> String? {
        let isCurrent = snapshot.currentChat?.peerID == peerID
        if !policy.allowsChat(peerID: peerID, isCurrent: isCurrent) {
            if isCurrent {
                return "the current chat is not allowed for Ray"
            }
            return "chat \(peerID) is not allowed for Ray"
        }
        if isCurrent {
            if snapshot.currentThreadID != threadID {
                return "thread does not match the current chat/topic scope"
            }
        }
        return nil
    }

    static func chatInfoDenial(info: RayTelegramChatInfo, peerID: Int64, threadID: Int64?, snapshot: RayClientContextSnapshot) -> String? {
        guard info.peerID == peerID else {
            return "chat info does not match the requested peer"
        }
        if info.type == .unknown {
            return "chat type or protection is unknown"
        }
        if let threadID {
            guard info.isForum else {
                return "thread id is not valid for this non-forum chat"
            }
            guard threadID > 0 else {
                return "invalid thread id"
            }
        }
        if let currentChat = snapshot.currentChat, currentChat.peerID == peerID, snapshot.currentThreadID != threadID {
            return "thread does not match the current chat/topic scope"
        }
        return nil
    }
}

enum RGRayActionPolicy {
    static func protectionDenial(info: RayTelegramChatInfo, protection: RayTelegramChatProtection) -> String? {
        if info.type == .secretChat || protection.isSecretChat {
            return "secret chats are not available to Ray"
        }
        if info.protection.isRestrictedForRay {
            return info.protection.reason ?? "chat is protected or hidden for Ray"
        }
        if protection.isRestrictedForRay {
            return protection.reason ?? "chat is protected or hidden for Ray"
        }
        if !info.restrictions.isEmpty {
            return "chat has restrictions and cannot be used by Ray"
        }
        if info.type == .unknown {
            return "chat protection is unknown"
        }
        return nil
    }

    static func writeDenial(info: RayTelegramChatInfo, protection: RayTelegramChatProtection) -> String? {
        if let denial = self.protectionDenial(info: info, protection: protection) {
            return denial
        }
        if !info.canSendMessages {
            return "sending messages is not allowed in this chat"
        }
        return nil
    }

    static func cloudMessageDenial(_ ref: RayTelegramMessageRef) -> String? {
        guard ref.namespace == 0 else {
            return "only Telegram cloud messages are supported for this action"
        }
        return nil
    }

    static func messageDenial(_ message: RayTelegramMessage, ref: RayTelegramMessageRef, requireOwn: Bool) -> RayTelegramError? {
        guard message.ref.accountID == ref.accountID,
              message.ref.peerID == ref.peerID,
              message.ref.namespace == ref.namespace,
              message.ref.messageID == ref.messageID,
              message.ref.threadID == ref.threadID else {
            return .failed("message data does not match the requested reference")
        }
        if message.isUnavailable {
            return .unavailable
        }
        if message.isDeleted {
            return .notFound
        }
        if message.isService {
            return .forbidden("service messages cannot be used for this action")
        }
        if message.hasProtectedContent {
            return .protected(reason: "message has protected content")
        }
        if message.isPaid {
            return .forbidden("paid messages are not allowed")
        }
        if !message.restrictions.isEmpty {
            return .forbidden("message has restrictions")
        }
        if !message.isReadable {
            return .protected(reason: "message is not readable")
        }
        let normalizedMessageThread = message.forumTopicID ?? 1
        let normalizedRefThread = ref.threadID ?? 1
        if normalizedMessageThread != normalizedRefThread {
            return .forbidden("message belongs to another thread")
        }
        if requireOwn && !message.isOwn {
            return .forbidden("only your own messages can be changed")
        }
        return nil
    }

    static func replyThreadDenial(reply: RayTelegramMessageRef, peerID: Int64, threadID: Int64?, isForum: Bool = true) -> String? {
        guard reply.peerID == peerID else {
            return "reply target belongs to another chat"
        }
        if isForum {
            // The general forum topic is represented as either nil or 1 depending on the source.
            guard (reply.threadID ?? 1) == (threadID ?? 1) else {
                return "reply target belongs to another thread"
            }
        } else {
            guard reply.threadID == threadID else {
                return "reply target belongs to another thread"
            }
        }
        return nil
    }
}

// MARK: - Resolved target validation through the reader

struct RGRayResolvedChat: Sendable {
    let accountID: RayAccountID
    let peerID: Int64
    let threadID: Int64?
    let info: RayTelegramChatInfo
    let protection: RayTelegramChatProtection
}

enum RGRayActionChecks {
    static func resolveChat(reader: RayTelegramReading, accountID: RayAccountID, peerID: Int64, threadID: Int64?, policy: RayAccessPolicy, snapshot: RayClientContextSnapshot, requireWrite: Bool) async -> Result<RGRayResolvedChat, RayTelegramError> {
        if let denial = RGRayActionScope.denial(peerID: peerID, threadID: threadID, policy: policy, snapshot: snapshot) {
            return .failure(.forbidden(denial))
        }
        let ref = RayTelegramChatRef(accountID: accountID, peerID: peerID, threadID: threadID)
        let infoResult = await reader.chatInfo(ref)
        if Task.isCancelled {
            return .failure(.cancelled)
        }
        let info: RayTelegramChatInfo
        switch infoResult {
        case let .success(value):
            info = value
        case let .failure(error):
            return .failure(error)
        }
        if let denial = RGRayActionScope.chatInfoDenial(info: info, peerID: peerID, threadID: threadID, snapshot: snapshot) {
            return .failure(.forbidden(denial))
        }
        if info.type == .secretChat || info.protection.isRestrictedForRay || !info.restrictions.isEmpty {
            if let denial = RGRayActionPolicy.protectionDenial(info: info, protection: .open) {
                return .failure(.protected(reason: denial))
            }
        }
        let protection = await reader.protection(of: ref)
        if Task.isCancelled {
            return .failure(.cancelled)
        }
        if let denial = RGRayActionPolicy.protectionDenial(info: info, protection: protection) {
            return .failure(.protected(reason: denial))
        }
        if requireWrite, let denial = RGRayActionPolicy.writeDenial(info: info, protection: protection) {
            return .failure(.forbidden(denial))
        }
        return .success(RGRayResolvedChat(accountID: accountID, peerID: peerID, threadID: threadID, info: info, protection: protection))
    }

    static func resolveMessage(reader: RayTelegramReading, ref: RayTelegramMessageRef, chat: RGRayResolvedChat, requireOwn: Bool) async -> Result<RayTelegramMessage, RayTelegramError> {
        if let denial = RGRayActionPolicy.cloudMessageDenial(ref) {
            return .failure(.unsupported(denial))
        }
        guard ref.accountID == chat.accountID else {
            return .failure(.failed("message account does not match the runtime account"))
        }
        guard ref.peerID == chat.peerID else {
            return .failure(.forbidden("message belongs to another chat"))
        }
        if chat.info.isForum {
            guard (ref.threadID ?? 1) == (chat.threadID ?? 1) else {
                return .failure(.forbidden("message belongs to another thread"))
            }
        } else {
            guard ref.threadID == chat.threadID else {
                return .failure(.forbidden("message belongs to another thread"))
            }
        }
        let reads = await reader.readMessages([ref])
        if Task.isCancelled {
            return .failure(.cancelled)
        }
        guard let read = reads.first(where: { $0.ref == ref }) else {
            return .failure(.notFound)
        }
        guard let message = read.message else {
            switch read.status.lowercased() {
            case "cancelled":
                return .failure(.cancelled)
            case "protected":
                return .failure(.protected(reason: read.note))
            case "forbidden":
                return .failure(.forbidden(read.note ?? "message access is forbidden"))
            case "unavailable":
                return .failure(.unavailable)
            case "notfound", "not_found":
                return .failure(.notFound)
            default:
                return .failure(read.note.map { .failed($0) } ?? .notFound)
            }
        }
        if let denial = RGRayActionPolicy.messageDenial(message, ref: ref, requireOwn: requireOwn) {
            return .failure(denial)
        }
        return .success(message)
    }

    static func resolveReply(reader: RayTelegramReading, reply: RayTelegramMessageRef?, chat: RGRayResolvedChat) async -> Result<RayTelegramMessage?, RayTelegramError> {
        guard let reply else {
            return .success(nil)
        }
        if let denial = RGRayActionPolicy.replyThreadDenial(reply: reply, peerID: chat.peerID, threadID: chat.threadID, isForum: chat.info.isForum) {
            return .failure(.forbidden(denial))
        }
        return await self.resolveMessage(reader: reader, ref: reply, chat: chat, requireOwn: false).map { Optional($0) }
    }
}

// MARK: - Target binding (never contains raw text)

enum RGRayActionBinding {
    private static func field(_ name: String, _ value: String) -> String {
        return "\(name)=\(value.utf8.count):\(value)"
    }

    static func make(effectKind: String, accountID: RayAccountID, peerID: Int64, threadID: Int64?, replyTo: RayTelegramMessageRef?, targets: [RayTelegramMessageRef] = [], draftVersion: String? = nil, extras: [(String, String)] = []) -> String {
        var fields: [String] = [
            self.field("v", "1"),
            self.field("kind", effectKind),
            self.field("account", accountID.rawValue),
            self.field("peer", String(peerID)),
            self.field("thread", threadID.map(String.init) ?? "-"),
            self.field("reply", replyTo?.modelReference ?? "-")
        ]
        if !targets.isEmpty {
            fields.append(self.field("targets", targets.map(\.modelReference).sorted().joined(separator: ",")))
        }
        if let draftVersion {
            fields.append(self.field("draft", draftVersion))
        }
        for (key, value) in extras.sorted(by: { $0.0 < $1.0 }) {
            fields.append(self.field(key, value))
        }
        return fields.joined(separator: "|")
    }
}

// MARK: - Canonical send arguments digest

/// Reconstructs the exact validated tool argument object for send/reply/schedule so the acting
/// adapter can verify the approved effect key's argumentsDigest as well as its targetBinding.
/// Optional fields are present only when they have a value; the parser rejects any other shape.
enum RGRayActionSendArguments {
    static func value(peerID: Int64, threadID: Int64?, replyTo: RayTelegramMessageRef?, text: String, scheduleAt: Int64?) -> RayJSONValue {
        var object: [String: RayJSONValue] = [
            "peer_id": .string(String(peerID)),
            "text": .string(text)
        ]
        if let threadID {
            object["thread_id"] = .string(String(threadID))
        }
        if let replyTo {
            object["reply_to"] = .string(replyTo.modelReference)
        }
        if let scheduleAt {
            object["schedule_at"] = .string(String(scheduleAt))
        }
        return .object(object)
    }

    static func digest(peerID: Int64, threadID: Int64?, replyTo: RayTelegramMessageRef?, text: String, scheduleAt: Int64?) -> String? {
        return try? RayArgumentDigest.make(self.value(peerID: peerID, threadID: threadID, replyTo: replyTo, text: text, scheduleAt: scheduleAt))
    }
}

// MARK: - Draft version digest

/// A digest of every draft-relevant field of `ChatInterfaceState`, not only the plain text. Encoded
/// fragments are sorted JSON + base64 so formatting, entities, reply quotes, edit/forward auxiliaries
/// and other settings all invalidate a stale approval. The raw text never leaves this fingerprint.
struct RGRayDraftStateFingerprint: Equatable, Sendable {
    var text: String
    var composeJSON: String
    var composeIsPlainText: Bool
    var composeDisableUrlPreviewsJSON: String
    var replyJSON: String?
    var editJSON: String?
    var forwardMessageIdsJSON: String?
    var forwardOptionsJSON: String?
    var mediaDraftJSON: String?
    var silentPosting: Bool
    var sendMessageEffect: Int64?
    var postSuggestionJSON: String?
    var hasUnsafeContent: Bool = false

    func digest() -> String {
        var fields: [String: RayJSONValue] = [
            "v": .int(2),
            "text": .string(self.text),
            "compose": .string(self.composeJSON),
            "composeIsPlainText": .bool(self.composeIsPlainText),
            "composeDisableUrlPreviews": .string(self.composeDisableUrlPreviewsJSON),
            "silentPosting": .bool(self.silentPosting),
            "hasUnsafeContent": .bool(self.hasUnsafeContent)
        ]
        if let value = self.replyJSON { fields["reply"] = .string(value) }
        if let value = self.editJSON { fields["edit"] = .string(value) }
        if let value = self.forwardMessageIdsJSON { fields["forwardMessageIds"] = .string(value) }
        if let value = self.forwardOptionsJSON { fields["forwardOptions"] = .string(value) }
        if let value = self.mediaDraftJSON { fields["mediaDraft"] = .string(value) }
        if let value = self.sendMessageEffect { fields["sendMessageEffect"] = .int(value) }
        if let value = self.postSuggestionJSON { fields["postSuggestion"] = .string(value) }
        return (try? RayArgumentDigest.make(.object(fields))) ?? ""
    }

    private static let emptyDisableUrlPreviewsJSON = Data("[]".utf8).base64EncodedString()

    var hasContent: Bool {
        return !self.text.isEmpty
            || !self.composeIsPlainText
            || self.composeDisableUrlPreviewsJSON != Self.emptyDisableUrlPreviewsJSON
            || self.replyJSON != nil
            || self.editJSON != nil
            || self.forwardMessageIdsJSON != nil
            || self.forwardOptionsJSON != nil
            || self.mediaDraftJSON != nil
            || self.silentPosting
            || self.sendMessageEffect != nil
            || self.postSuggestionJSON != nil
            || self.hasUnsafeContent
    }
}

// MARK: - Thread scope and effect key helpers

enum RGRayActionThread {
    /// Strict topic matching for a stored message. Telegram stores the general forum topic either as
    /// `nil` or `1`; every other forum topic must match exactly. Non-forum channels also use `1` (or a
    /// comment-thread root) as a generic stored thread, which is not a topic scope and is accepted only
    /// when the reference is chat-level.
    static func matches(storedThreadID: Int64?, referenceThreadID: Int64?, chatThreadID: Int64?, isForum: Bool) -> Bool {
        if isForum {
            let normalizedReference = referenceThreadID ?? 1
            let normalizedChat = chatThreadID ?? 1
            let normalizedStored = storedThreadID ?? 1
            return normalizedReference == normalizedChat && normalizedStored == normalizedChat
        }
        if let referenceThreadID {
            return storedThreadID == referenceThreadID && chatThreadID == referenceThreadID
        }
        // Outside forums a stored threadId is either the channel default (1) or a comment-thread
        // root, not a topic scope. A chat-level reference may only match a message with no distinct
        // stored thread (nil or the default 1); a non-default stored thread is never silently widened.
        return chatThreadID == nil && (storedThreadID == nil || storedThreadID == 1)
    }
}

enum RGRayEffectKeyParser {
    /// Parses the length-prefixed `RayEffectKey.storageKey` format. The actor uses it to ensure the
    /// request's operation id is the one bound into the approved effect key.
    static func parse(_ storageKey: String) -> (operationID: String, effectKind: String, targetBinding: String, argumentsDigest: String)? {
        let bytes = Array(storageKey.utf8)
        var index = 0
        func field() -> String? {
            guard index < bytes.count else {
                return nil
            }
            let digitStart = index
            var length = 0
            while index < bytes.count, bytes[index] >= 48, bytes[index] <= 57 {
                length = length * 10 + Int(bytes[index] - 48)
                guard length <= 1_000_000 else {
                    return nil
                }
                index += 1
            }
            let digitCount = index - digitStart
            guard digitCount > 0, index < bytes.count, bytes[index] == 58 else {
                return nil
            }
            guard digitCount == 1 || bytes[digitStart] != 48 else {
                // Non-canonical leading zero in a field length.
                return nil
            }
            index += 1
            guard length > 0, index + length <= bytes.count else {
                return nil
            }
            let slice = bytes[index ..< index + length]
            index += length
            return String(bytes: slice, encoding: .utf8)
        }
        guard let operationID = field(),
              let effectKind = field(),
              let targetBinding = field(),
              let argumentsDigest = field(),
              index == bytes.count,
              !operationID.isEmpty,
              !effectKind.isEmpty,
              !targetBinding.isEmpty,
              !argumentsDigest.isEmpty else {
            return nil
        }
        return (operationID, effectKind, targetBinding, argumentsDigest)
    }
}

// MARK: - Links and formatting

enum RGRayActionLink {
    static func modelLink(for ref: RayTelegramMessageRef) -> String {
        var value = "[[tg:\(ref.peerID):\(ref.namespace):\(ref.messageID)"
        if let threadID = ref.threadID {
            value += ":\(threadID)"
        }
        value += "]]"
        return value
    }
}

enum RGRayActionFormatting {
    static func excerpt(_ text: String, limit: Int = 220) -> String {
        let normalized = text.replacingOccurrences(of: "\n", with: " ")
        if normalized.count <= limit {
            return normalized
        }
        return String(normalized.prefix(limit)) + "…"
    }

    static func authorName(_ message: RayTelegramMessage?) -> String {
        guard let message else {
            return "неизвестный автор"
        }
        if let name = message.authorName, !name.isEmpty {
            return name
        }
        if message.isOwn {
            return "Вы"
        }
        if let authorID = message.authorID {
            return "автор \(authorID)"
        }
        return "неизвестный автор"
    }

    static func replyDescription(ref: RayTelegramMessageRef, message: RayTelegramMessage?) -> String {
        let author = self.authorName(message)
        let text = message.map { self.excerpt($0.displayText) } ?? ""
        if text.isEmpty {
            return "\(author) — сообщение \(ref.modelReference)"
        }
        return "\(author) — сообщение \(ref.modelReference): \(text)"
    }

    static func date(_ date: Date, context: RayToolExecutionContext) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = context.timeZone
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    static func threadTitle(threadID: Int64?) -> String? {
        guard let threadID else {
            return nil
        }
        return "Тема \(threadID)"
    }

    static func repeatWarning(reader: RayTelegramReading, chat: RayTelegramChatRef, threadID: Int64?, text: String) async -> Bool {
        let result = await reader.myRecentMessages(chat: chat, threadID: threadID, limit: 20)
        guard case let .success(messages) = result else {
            return false
        }
        return messages.contains { message in
            return message.isOwn && !message.isDeleted && !message.isService && message.displayText == text
        }
    }
}

// MARK: - Results

enum RGRayActionResult {
    static func make(tool: String, status: RayToolResultStatus, output: RayJSONValue = .object([:])) -> RayToolResult {
        return RayToolResult(callID: RayToolCallID(tool), name: tool, status: status, output: output.encodedString(), durationMilliseconds: 0)
    }

    static func failure(tool: String, status: RayToolResultStatus, message: String) -> RayToolResult {
        return self.make(tool: tool, status: status, output: .object([
            "ok": .bool(false),
            "error": .string(message)
        ]))
    }

    static func status(for error: RayTelegramError) -> RayToolResultStatus {
        switch error {
        case .cancelled:
            return .interrupted
        case .protected, .forbidden, .ambiguous, .noSelection:
            return .denied
        case .unsupported:
            return .unavailable
        case .notFound, .unavailable, .network, .failed:
            return .error
        }
    }

    static func failure(tool: String, error: RayTelegramError) -> RayToolResult {
        return self.failure(tool: tool, status: self.status(for: error), message: error.message)
    }

    static func validationFailure(tool: String, message: String) -> RayToolResult {
        return self.failure(tool: tool, status: .error, message: message)
    }

    static func denied(tool: String, message: String) -> RayToolResult {
        return self.failure(tool: tool, status: .denied, message: message)
    }
}
