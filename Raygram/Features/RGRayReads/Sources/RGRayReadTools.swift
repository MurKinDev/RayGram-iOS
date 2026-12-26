import Foundation
import RayContracts

// The twelve read-only Telegram tools. Each tool validates its arguments and the owner policy
// before calling the reader, checks the chat protection, and never changes Telegram state. The
// reader remains the authority: it re-checks isValid, protection and scope after every await.

enum RGRayReadToolResults {
    static func make(name: String, status: RayToolResultStatus, output: String) -> RayToolResult {
        return RayToolResult(callID: RayToolCallID(name), name: name, status: status, output: output, durationMilliseconds: 0)
    }

    static func error(name: String, error: RGRayReadToolError) -> RayToolResult {
        return self.make(name: name, status: error.status, output: RGRayReadOutput.errorOutput(error))
    }

    static func cancelled(name: String) -> RayToolResult {
        return self.make(name: name, status: .interrupted, output: RGRayReadOutput.errorOutput(.cancelled))
    }

    static func ok(name: String, fields: [String: RayJSONValue]) -> RayToolResult {
        return self.make(name: name, status: .ok, output: RGRayReadOutput.okOutput(fields))
    }
}

/// Shared definition builder: every read tool is localRead, owner-only and needs no confirmation.
enum RGRayReadToolDefinitions {
    static func definition(name: String, description: String, parameters: [RayToolParameter], consequences: String) -> RayToolDefinition {
        return RayToolDefinition(
            name: name,
            version: "1.0",
            description: description,
            parameters: RayToolSchema(parameters: parameters),
            access: .owner,
            category: "telegram",
            effectClass: .localRead,
            confirmationPolicy: .none,
            timeoutMilliseconds: 12_000,
            outputLimit: RGRayReadLimits.maxToolOutputCharacters,
            consequences: consequences
        )
    }

    static let peerIDParameter = RayToolParameter(name: "peer_id", type: .string, description: "Chat peer id as a decimal Int64 string; omit for the current chat.", required: false)
    static let threadIDParameter = RayToolParameter(name: "thread_id", type: .string, description: "Forum topic id as a positive decimal Int64 string; omit for the current topic.", required: false)
    static let limitParameter = RayToolParameter(name: "limit", type: .integer, description: "Maximum number of results (bounded).", required: false)
    static let consequence = "Reads local Telegram data. Does not mark messages as read, send receipts, change drafts, open chats or change online status."
}

protocol RGRayReadTool: RayTool {
    var reader: RayTelegramReading { get }
    func run(arguments: RayJSONValue, context: RayToolExecutionContext, gate: RGRayReadToolGate) async -> RayToolResult
}

extension RGRayReadTool {
    func folderPeers(_ name: String?, gate: RGRayReadToolGate) async throws -> Set<Int64>? {
        guard let name else { return nil }
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 100 else { throw RGRayReadToolError.invalidArgument("invalid folder title") }
        if let error = gate.checkDiscovery() ?? gate.checkTool("tg_list_chats") { throw error }
        guard let reader = self.reader as? RGRayFolderReading else { throw RGRayReadToolError.unavailable("folders unavailable") }
        switch await reader.folderPeers(named: title) {
        case let .success(ids): return ids
        case let .failure(error): throw error.readToolError
        }
    }

    func execute(arguments: RayJSONValue, context: RayToolExecutionContext) async -> RayToolResult {
        switch self.definition.parameters.validate(arguments) {
        case let .failure(error):
            return RGRayReadToolResults.error(name: self.definition.name, error: .invalidArgument(error.localizedDescription))
        case .success:
            break
        }
        let gate = RGRayReadToolGate(context: context)
        if let error = gate.checkTool(self.definition.name) {
            return RGRayReadToolResults.error(name: self.definition.name, error: error)
        }
        guard self.reader.accountID == context.accountID else {
            return RGRayReadToolResults.error(name: self.definition.name, error: .denied("reader belongs to another account"))
        }
        if Task.isCancelled {
            return RGRayReadToolResults.cancelled(name: self.definition.name)
        }
        return await self.run(arguments: arguments, context: context, gate: gate)
    }
}

enum RGRayReadToolFilters {
    static func protectedError(_ protection: RayTelegramChatProtection) -> RGRayReadToolError? {
        guard protection.isRestrictedForRay else { return nil }
        let reason = protection.reason?.isEmpty == false ? (protection.reason ?? "") : "chat is protected"
        return .denied(reason)
    }

    static func effectiveTopic(peerID: Int64, explicitTopic: Int64?, gate: RGRayReadToolGate) -> Int64? {
        if let explicitTopic {
            return explicitTopic
        }
        if gate.isCurrent(peerID: peerID) {
            return gate.currentThreadID
        }
        return nil
    }

    static func isValidMessage(_ message: RayTelegramMessage, accountID: RayAccountID, expectedPeerID: Int64, topicID: Int64?, gate: RGRayReadToolGate, protection: RayTelegramChatProtection) -> Bool {
        guard message.ref.accountID == accountID else { return false }
        guard message.ref.peerID == expectedPeerID else { return false }
        guard RGRayReadRefCodec.isValid(message.ref) else { return false }
        guard RGRayReadContentPolicy.isReadable(message, protection: protection) else { return false }
        let effectiveTopic = self.effectiveTopic(peerID: expectedPeerID, explicitTopic: topicID, gate: gate)
        guard RGRayReadContentPolicy.matchesTopic(message, topicID: effectiveTopic) else { return false }
        return true
    }

    static func isValidScopedMessage(_ message: RayTelegramMessage, accountID: RayAccountID, gate: RGRayReadToolGate) -> Bool {
        guard message.ref.accountID == accountID else { return false }
        guard RGRayReadRefCodec.isValid(message.ref) else { return false }
        guard gate.allowsChat(peerID: message.ref.peerID) else { return false }
        guard RGRayReadContentPolicy.isReadable(message, protection: .open) else { return false }
        if gate.isCurrent(peerID: message.ref.peerID), let currentThread = gate.currentThreadID {
            guard RGRayReadContentPolicy.matchesTopic(message, topicID: currentThread) else { return false }
        }
        return true
    }
}

// MARK: - tg_current_chat

struct RGRayCurrentChatTool: RGRayReadTool {
    let reader: RayTelegramReading
    let definition = RGRayReadToolDefinitions.definition(
        name: "tg_current_chat",
        description: "Return the allowed current chat, its topic and selected message references. Fails when the current chat is not permitted or is protected.",
        parameters: [],
        consequences: RGRayReadToolDefinitions.consequence
    )

    init(reader: RayTelegramReading) {
        self.reader = reader
    }

    func run(arguments: RayJSONValue, context: RayToolExecutionContext, gate: RGRayReadToolGate) async -> RayToolResult {
        guard context.accessPolicy.allowCurrentChat else {
            return RGRayReadToolResults.error(name: self.definition.name, error: .denied("current chat access is not allowed"))
        }
        let current = await self.reader.currentChat()
        if Task.isCancelled {
            return RGRayReadToolResults.cancelled(name: self.definition.name)
        }
        guard let current else {
            return RGRayReadToolResults.error(name: self.definition.name, error: .unavailable("there is no permitted current chat"))
        }
        guard gate.allowsChat(peerID: current.chat.peerID) else {
            return RGRayReadToolResults.error(name: self.definition.name, error: .denied("chat is outside the allowed scope"))
        }
        let protection: RayTelegramChatProtection
        if current.chat.protection.isRestrictedForRay {
            protection = current.chat.protection
        } else {
            protection = await self.reader.protection(of: RayTelegramChatRef(accountID: context.accountID, peerID: current.chat.peerID, threadID: current.threadID))
        }
        if Task.isCancelled {
            return RGRayReadToolResults.cancelled(name: self.definition.name)
        }
        if let error = RGRayReadToolFilters.protectedError(protection) {
            return RGRayReadToolResults.error(name: self.definition.name, error: error)
        }
        guard let chat = RGRayReadChatFormatter.chatObject(current.chat, accountID: context.accountID) else {
            return RGRayReadToolResults.error(name: self.definition.name, error: .denied("chat history is not readable"))
        }
        var selected: [RayJSONValue] = []
        for ref in current.selectedMessages {
            guard ref.accountID == context.accountID, RGRayReadRefCodec.isValid(ref), gate.checkChat(peerID: ref.peerID, threadID: ref.threadID) == nil else { continue }
            selected.append(.object([
                "ref": .string(ref.modelReference),
                "link": .string(RGRayReadRefCodec.link(for: ref))
            ]))
            if selected.count >= RGRayReadLimits.maxReadRefs {
                break
            }
        }
        var fields: [String: RayJSONValue] = [
            "accountId": .string(context.accountID.rawValue),
            "chat": .object(chat),
            "selectedMessages": .array(selected)
        ]
        if let threadID = current.threadID {
            fields["threadId"] = .string(String(threadID))
        }
        if let threadTitle = current.threadTitle, !threadTitle.isEmpty {
            fields["threadTitle"] = .string(RGRayReadUntrustedText.sanitizeTitle(threadTitle))
        }
        return RGRayReadToolResults.ok(name: self.definition.name, fields: fields)
    }
}

// MARK: - tg_selected_messages

struct RGRaySelectedMessagesTool: RGRayReadTool {
    let reader: RayTelegramReading
    let definition = RGRayReadToolDefinitions.definition(
        name: "tg_selected_messages",
        description: "Return the references of the messages selected by the owner in the current chat, the current topic and whether a draft exists. The text of the messages is read separately with tg_read_messages.",
        parameters: [],
        consequences: RGRayReadToolDefinitions.consequence
    )

    init(reader: RayTelegramReading) {
        self.reader = reader
    }

    func run(arguments: RayJSONValue, context: RayToolExecutionContext, gate: RGRayReadToolGate) async -> RayToolResult {
        let selection = await self.reader.selectedMessages()
        if Task.isCancelled {
            return RGRayReadToolResults.cancelled(name: self.definition.name)
        }
        if let current = selection.currentChat {
            guard gate.allowsChat(peerID: current.peerID) else {
                return RGRayReadToolResults.error(name: self.definition.name, error: .denied("chat is outside the allowed scope"))
            }
            if current.protection.isRestrictedForRay {
                if let error = RGRayReadToolFilters.protectedError(current.protection) {
                    return RGRayReadToolResults.error(name: self.definition.name, error: error)
                }
            }
            let protection = await self.reader.protection(of: RayTelegramChatRef(accountID: context.accountID, peerID: current.peerID, threadID: selection.currentThreadID))
            if Task.isCancelled {
                return RGRayReadToolResults.cancelled(name: self.definition.name)
            }
            if let error = RGRayReadToolFilters.protectedError(protection) {
                return RGRayReadToolResults.error(name: self.definition.name, error: error)
            }
        }
        var selected: [RayJSONValue] = []
        var seen = Set<RayTelegramMessageRef>()
        for ref in selection.selectedMessages {
            guard ref.accountID == context.accountID, RGRayReadRefCodec.isValid(ref), gate.checkChat(peerID: ref.peerID, threadID: ref.threadID) == nil else { continue }
            guard seen.insert(ref).inserted else { continue }
            selected.append(.object([
                "ref": .string(ref.modelReference),
                "link": .string(RGRayReadRefCodec.link(for: ref))
            ]))
            if selected.count >= RGRayReadLimits.maxReadRefs {
                break
            }
        }
        var fields: [String: RayJSONValue] = [
            "accountId": .string(context.accountID.rawValue),
            "selectedMessages": .array(selected),
            "hasDraft": .bool(selection.hasStoredDraft == true || selection.draftDigest != nil || selection.draftText != nil)
        ]
        if let current = selection.currentChat, let chat = RGRayReadChatFormatter.chatObject(current, accountID: context.accountID) {
            fields["chat"] = .object(chat)
        }
        if let threadID = selection.currentThreadID {
            fields["threadId"] = .string(String(threadID))
        }
        return RGRayReadToolResults.ok(name: self.definition.name, fields: fields)
    }
}

// MARK: - tg_chat_info

struct RGRayChatInfoTool: RGRayReadTool {
    let reader: RayTelegramReading
    let definition = RGRayReadToolDefinitions.definition(
        name: "tg_chat_info",
        description: "Return the title, type, topic support and permissions of one allowed chat. Omit peer_id for the current chat.",
        parameters: [RGRayReadToolDefinitions.peerIDParameter, RGRayReadToolDefinitions.threadIDParameter],
        consequences: RGRayReadToolDefinitions.consequence
    )

    init(reader: RayTelegramReading) {
        self.reader = reader
    }

    func run(arguments: RayJSONValue, context: RayToolExecutionContext, gate: RGRayReadToolGate) async -> RayToolResult {
        guard let args = RGRayReadArguments(arguments) else {
            return RGRayReadToolResults.error(name: self.definition.name, error: .invalidArgument("arguments must be an object"))
        }
        do {
            let peerID = try gate.resolvePeerID(args.optionalString("peer_id"))
            let threadID = try gate.resolveThreadID(args.optionalString("thread_id"), peerID: peerID)
            if let error = gate.checkChat(peerID: peerID, threadID: threadID) {
                return RGRayReadToolResults.error(name: self.definition.name, error: error)
            }
            let chatRef = gate.chatRef(peerID: peerID, threadID: threadID)
            let result = await self.reader.chatInfo(chatRef)
            if Task.isCancelled {
                return RGRayReadToolResults.cancelled(name: self.definition.name)
            }
            let info: RayTelegramChatInfo
            switch result {
            case let .success(value):
                info = value
            case let .failure(error):
                return RGRayReadToolResults.error(name: self.definition.name, error: error.readToolError)
            }
            guard info.peerID == peerID else {
                return RGRayReadToolResults.error(name: self.definition.name, error: .denied("reader returned a chat for another peer"))
            }
            if let error = RGRayReadToolFilters.protectedError(info.protection) {
                return RGRayReadToolResults.error(name: self.definition.name, error: error)
            }
            let protection = await self.reader.protection(of: chatRef)
            if Task.isCancelled {
                return RGRayReadToolResults.cancelled(name: self.definition.name)
            }
            if let error = RGRayReadToolFilters.protectedError(protection) {
                return RGRayReadToolResults.error(name: self.definition.name, error: error)
            }
            guard let chat = RGRayReadChatFormatter.chatObject(info, accountID: context.accountID) else {
                return RGRayReadToolResults.error(name: self.definition.name, error: .denied("chat history is not readable"))
            }
            var fields: [String: RayJSONValue] = [
                "accountId": .string(context.accountID.rawValue),
                "chat": .object(chat)
            ]
            if let threadID {
                fields["threadId"] = .string(String(threadID))
            }
            return RGRayReadToolResults.ok(name: self.definition.name, fields: fields)
        } catch let error as RGRayReadToolError {
            return RGRayReadToolResults.error(name: self.definition.name, error: error)
        } catch {
            return RGRayReadToolResults.error(name: self.definition.name, error: .failed("invalid arguments"))
        }
    }
}

// MARK: - tg_read_messages

struct RGRayReadMessagesTool: RGRayReadTool {
    let reader: RayTelegramReading
    let definition = RGRayReadToolDefinitions.definition(
        name: "tg_read_messages",
        description: "Read specific Telegram messages by reference (peer:namespace:message[:thread]). Returns each message's author, date, bounded text and citation link, or a safe status when it is unavailable, protected or forbidden.",
        parameters: [
            RayToolParameter(name: "refs", type: .array, description: "Copy peer:namespace:message[:thread] strings from selectedMessages[].ref in the current state or from tool output. Omit citation brackets. Maximum \(RGRayReadLimits.maxReadRefs) per call.", required: true, itemType: .string)
        ],
        consequences: RGRayReadToolDefinitions.consequence
    )

    init(reader: RayTelegramReading) {
        self.reader = reader
    }

    func run(arguments: RayJSONValue, context: RayToolExecutionContext, gate: RGRayReadToolGate) async -> RayToolResult {
        guard let args = RGRayReadArguments(arguments) else {
            return RGRayReadToolResults.error(name: self.definition.name, error: .invalidArgument("arguments must be an object"))
        }
        do {
            guard let rawRefs = try args.optionalStringArray("refs"), !rawRefs.isEmpty else {
                return RGRayReadToolResults.error(name: self.definition.name, error: .invalidArgument("refs must not be empty"))
            }
            guard rawRefs.count <= RGRayReadLimits.maxReadRefs else {
                return RGRayReadToolResults.error(name: self.definition.name, error: .invalidArgument("too many refs; the limit is \(RGRayReadLimits.maxReadRefs)"))
            }
            var refs: [RayTelegramMessageRef] = []
            var seen = Set<RayTelegramMessageRef>()
            for raw in rawRefs {
                switch RGRayReadRefCodec.parseMessageRef(raw, accountID: context.accountID) {
                case let .success(ref):
                    if seen.insert(ref).inserted {
                        refs.append(ref)
                    }
                case let .failure(error):
                    return RGRayReadToolResults.error(name: self.definition.name, error: error)
                }
            }

            var allowedRefs: [RayTelegramMessageRef] = []
            var protectedPeers = Set<Int64>()
            var deniedPeers = Set<Int64>()
            var deniedRefs = Set<RayTelegramMessageRef>()

            // Group unique chats first: the policy and protection checks happen before any read.
            var uniquePeers: [Int64] = []
            for ref in refs where !uniquePeers.contains(ref.peerID) {
                uniquePeers.append(ref.peerID)
            }
            var peerProtection: [Int64: RayTelegramChatProtection] = [:]
            for peerID in uniquePeers {
                if gate.checkChat(peerID: peerID, threadID: nil) != nil {
                    deniedPeers.insert(peerID)
                    continue
                }
                let chatRef = RayTelegramChatRef(accountID: context.accountID, peerID: peerID, threadID: nil)
                let protection = await self.reader.protection(of: chatRef)
                if Task.isCancelled {
                    return RGRayReadToolResults.cancelled(name: self.definition.name)
                }
                peerProtection[peerID] = protection
                if protection.isRestrictedForRay {
                    protectedPeers.insert(peerID)
                } else {
                    for ref in refs where ref.peerID == peerID {
                        if gate.checkChat(peerID: ref.peerID, threadID: ref.threadID) == nil {
                            allowedRefs.append(ref)
                        } else {
                            deniedRefs.insert(ref)
                        }
                    }
                }
            }

            var readsByKey: [RayTelegramMessageRef: RayTelegramMessageRead] = [:]
            var uniqueReads: [RayTelegramMessageRead] = []
            if !allowedRefs.isEmpty {
                let reads = await self.reader.readMessages(allowedRefs)
                if Task.isCancelled {
                    return RGRayReadToolResults.cancelled(name: self.definition.name)
                }
                for read in reads {
                    guard read.ref.accountID == context.accountID else { continue }
                    if readsByKey[read.ref] == nil {
                        readsByKey[read.ref] = read
                        uniqueReads.append(read)
                    }
                }
            }

            let formatter = RGRayReadMessageFormatter(accountID: context.accountID, timeZone: context.timeZone)
            var resultObjects: [RayJSONValue] = []
            var anySuccess = false
            var anyDenied = false
            var anyUnavailable = false
            for ref in refs {
                if deniedPeers.contains(ref.peerID) {
                    anyDenied = true
                    resultObjects.append(.object([
                        "ref": .string(ref.modelReference),
                        "status": .string("forbidden"),
                        "note": .string("chat is outside the allowed scope")
                    ]))
                    continue
                }
                if protectedPeers.contains(ref.peerID), let protection = peerProtection[ref.peerID] {
                    anyDenied = true
                    let reason = RGRayReadToolFilters.protectedError(protection)?.message ?? "chat is protected"
                    resultObjects.append(.object([
                        "ref": .string(ref.modelReference),
                        "status": .string("protected"),
                        "note": .string(RGRayReadUntrustedText.sanitize(reason, maxLength: RGRayReadLimits.maxNoteLength))
                    ]))
                    continue
                }
                if deniedRefs.contains(ref) {
                    anyDenied = true
                    resultObjects.append(.object([
                        "ref": .string(ref.modelReference),
                        "status": .string("forbidden"),
                        "note": .string("topic is outside the allowed scope")
                    ]))
                    continue
                }
                let read: RayTelegramMessageRead?
                if let exact = readsByKey[ref] {
                    read = exact
                } else if ref.threadID == nil {
                    let candidates = uniqueReads.filter { candidate in
                        return candidate.ref.accountID == ref.accountID
                            && candidate.ref.peerID == ref.peerID
                            && candidate.ref.namespace == ref.namespace
                            && candidate.ref.messageID == ref.messageID
                    }
                    if candidates.count == 1 {
                        read = candidates[0]
                    } else {
                        read = nil
                    }
                } else {
                    read = nil
                }
                guard let read else {
                    anyUnavailable = true
                    resultObjects.append(.object([
                        "ref": .string(ref.modelReference),
                        "status": .string("unavailable"),
                        "note": .string("the message was not returned by the reader")
                    ]))
                    continue
                }
                if let message = read.message {
                    let protection = peerProtection[ref.peerID] ?? .open
                    let matchesReferenceIdentity = message.ref.namespace == ref.namespace && message.ref.messageID == ref.messageID
                    let expectedThread = RGRayReadToolFilters.effectiveTopic(peerID: ref.peerID, explicitTopic: ref.threadID, gate: gate)
                    let matchesReferenceThread = expectedThread == nil || message.ref.threadID == expectedThread
                    guard matchesReferenceIdentity, matchesReferenceThread, RGRayReadToolFilters.isValidMessage(message, accountID: context.accountID, expectedPeerID: ref.peerID, topicID: ref.threadID, gate: gate, protection: protection) else {
                        anyDenied = true
                        resultObjects.append(.object([
                            "ref": .string(ref.modelReference),
                            "status": .string("protected"),
                            "note": .string("the message is not readable")
                        ]))
                        continue
                    }
                    guard let object = formatter.messageObject(message) else {
                        anyDenied = true
                        resultObjects.append(.object([
                            "ref": .string(ref.modelReference),
                            "status": .string("protected"),
                            "note": .string("the message is not readable")
                        ]))
                        continue
                    }
                    anySuccess = true
                    var entry: [String: RayJSONValue] = [
                        "ref": .string(message.ref.modelReference),
                        "link": .string(RGRayReadRefCodec.link(for: message.ref)),
                        "status": .string("ok"),
                        "message": .object(object)
                    ]
                    if read.ref.threadID != ref.threadID, let messageThread = message.ref.threadID {
                        entry["threadId"] = .string(String(messageThread))
                    }
                    resultObjects.append(.object(entry))
                } else {
                    let status = RGRayReadUntrustedText.sanitize(read.status.isEmpty ? "unavailable" : read.status, maxLength: 60)
                    switch status {
                    case "protected", "forbidden", "denied":
                        anyDenied = true
                    case "cancelled":
                        anyUnavailable = true
                    default:
                        anyUnavailable = true
                    }
                    var entry: [String: RayJSONValue] = [
                        "ref": .string(ref.modelReference),
                        "status": .string(status)
                    ]
                    if let note = read.note, !note.isEmpty {
                        entry["note"] = .string(RGRayReadUntrustedText.sanitize(note, maxLength: RGRayReadLimits.maxNoteLength))
                    }
                    resultObjects.append(.object(entry))
                }
            }
            let resultsValue = RayJSONValue.array(resultObjects)
            let fields: [String: RayJSONValue] = [
                "accountId": .string(context.accountID.rawValue),
                "results": resultsValue
            ]
            if anySuccess {
                return RGRayReadToolResults.ok(name: self.definition.name, fields: fields)
            }
            if anyDenied {
                return RGRayReadToolResults.make(name: self.definition.name, status: .denied, output: RGRayReadOutput.errorOutput(.denied("requested messages are not readable"), extra: fields))
            }
            if anyUnavailable {
                return RGRayReadToolResults.make(name: self.definition.name, status: .unavailable, output: RGRayReadOutput.errorOutput(.unavailable("requested messages are unavailable"), extra: fields))
            }
            return RGRayReadToolResults.ok(name: self.definition.name, fields: fields)
        } catch let error as RGRayReadToolError {
            return RGRayReadToolResults.error(name: self.definition.name, error: error)
        } catch {
            return RGRayReadToolResults.error(name: self.definition.name, error: .failed("invalid arguments"))
        }
    }
}

// MARK: - tg_history

struct RGRayHistoryTool: RGRayReadTool {
    let reader: RayTelegramReading
    let definition = RGRayReadToolDefinitions.definition(
        name: "tg_history",
        description: "Read chat history by chat, topic, date and message id. For a summary use compact=true once for a wider page with authors, timestamps, excerpts and citation links.",
        parameters: [
            RGRayReadToolDefinitions.peerIDParameter,
            RGRayReadToolDefinitions.threadIDParameter,
            RayToolParameter(name: "limit", type: .integer, description: "Maximum messages (1...50, default 20 for detail or 30 with compact=true).", required: false),
            RayToolParameter(name: "before_message_id", type: .string, description: "Return messages older than this decimal Int32 message id.", required: false),
            RayToolParameter(name: "compact", type: .boolean, description: "Summary view with short excerpts, default 30 messages. Omit for detailed messages.", required: false),
            RayToolParameter(name: "offset_id", type: .string, description: "Decimal Int32 message id offset for pagination.", required: false),
            RayToolParameter(name: "from_date", type: .string, description: "Lower bound: ISO 8601 date/time or yyyy-MM-dd in the device time zone.", required: false),
            RayToolParameter(name: "to_date", type: .string, description: "Upper bound: ISO 8601 date/time or yyyy-MM-dd (whole day) in the device time zone.", required: false),
            RayToolParameter(name: "topic_id", type: .string, description: "Forum topic id as a positive decimal Int64 string.", required: false)
        ],
        consequences: RGRayReadToolDefinitions.consequence
    )

    init(reader: RayTelegramReading) {
        self.reader = reader
    }

    func run(arguments: RayJSONValue, context: RayToolExecutionContext, gate: RGRayReadToolGate) async -> RayToolResult {
        guard let args = RGRayReadArguments(arguments) else {
            return RGRayReadToolResults.error(name: self.definition.name, error: .invalidArgument("arguments must be an object"))
        }
        do {
            let peerID = try gate.resolvePeerID(args.optionalString("peer_id"))
            let rawThreadID = try args.optionalString("thread_id")
            let resolvedThreadID = try gate.resolveThreadID(rawThreadID, peerID: peerID)
            var topicID: Int64?
            if let rawTopic = try args.optionalString("topic_id") {
                guard let parsed = RGRayReadDecimal.int64(rawTopic), parsed > 0 else {
                    throw RGRayReadToolError.invalidArgument("topic_id must be a positive decimal Int64 string")
                }
                topicID = parsed
            }
            if let topicID, let resolvedThreadID, rawThreadID != nil, topicID != resolvedThreadID {
                throw RGRayReadToolError.invalidArgument("thread_id and topic_id refer to different topics")
            }
            let scopeThread = topicID ?? resolvedThreadID
            if let error = gate.checkChat(peerID: peerID, threadID: scopeThread) {
                return RGRayReadToolResults.error(name: self.definition.name, error: error)
            }
            let compact = try args.optionalBool("compact") ?? false
            let defaultLimit = compact ? 30 : RGRayReadLimits.defaultHistoryLimit
            let limit = gate.cappedHistoryLimit(try args.optionalInt("limit", min: 1, max: RGRayReadLimits.maxHistoryLimit) ?? defaultLimit)
            var beforeMessageID: Int32?
            if let raw = try args.optionalString("before_message_id") {
                guard let parsed = RGRayReadDecimal.int32(raw), parsed > 0 else {
                    throw RGRayReadToolError.invalidArgument("before_message_id must be a positive decimal Int32 string")
                }
                beforeMessageID = parsed
            }
            var offsetID: Int32?
            if let raw = try args.optionalString("offset_id") {
                guard let parsed = RGRayReadDecimal.int32(raw), parsed >= 0 else {
                    throw RGRayReadToolError.invalidArgument("offset_id must be a decimal Int32 string")
                }
                offsetID = parsed
            }
            var fromDate: Date?
            if let raw = try args.optionalString("from_date") {
                guard let parsed = RGRayReadDate.parseFilter(raw, timeZone: context.timeZone, endOfDayForDateOnly: false) else {
                    throw RGRayReadToolError.invalidArgument("from_date is not a valid date")
                }
                fromDate = parsed
            }
            var toDate: Date?
            if let raw = try args.optionalString("to_date") {
                guard let parsed = RGRayReadDate.parseFilter(raw, timeZone: context.timeZone, endOfDayForDateOnly: true) else {
                    throw RGRayReadToolError.invalidArgument("to_date is not a valid date")
                }
                toDate = parsed
            }
            if let fromDate, let toDate, fromDate > toDate {
                throw RGRayReadToolError.invalidArgument("from_date is later than to_date")
            }
            let chatRef = gate.chatRef(peerID: peerID, threadID: scopeThread)
            let protection = await self.reader.protection(of: chatRef)
            if Task.isCancelled {
                return RGRayReadToolResults.cancelled(name: self.definition.name)
            }
            if let error = RGRayReadToolFilters.protectedError(protection) {
                return RGRayReadToolResults.error(name: self.definition.name, error: error)
            }
            let request = RayTelegramHistoryRequest(
                chat: chatRef,
                limit: limit,
                beforeMessageID: beforeMessageID,
                offsetID: offsetID,
                fromDate: fromDate,
                toDate: toDate,
                topicID: topicID ?? scopeThread
            )
            let result = await self.reader.chatHistory(request)
            if Task.isCancelled {
                return RGRayReadToolResults.cancelled(name: self.definition.name)
            }
            let page: RayTelegramHistoryPage
            switch result {
            case let .success(value):
                page = value
            case let .failure(error):
                return RGRayReadToolResults.error(name: self.definition.name, error: error.readToolError)
            }
            var messages: [RayTelegramMessage] = []
            var seen = Set<RayTelegramMessageRef>()
            var dropped = false
            for message in page.messages {
                guard RGRayReadToolFilters.isValidMessage(message, accountID: context.accountID, expectedPeerID: peerID, topicID: scopeThread, gate: gate, protection: protection) else {
                    dropped = true
                    continue
                }
                if let fromDate, message.date < fromDate {
                    dropped = true
                    continue
                }
                if let toDate, message.date > toDate {
                    dropped = true
                    continue
                }
                guard seen.insert(message.ref).inserted else { continue }
                messages.append(message)
                if messages.count >= limit {
                    dropped = dropped || messages.count < page.messages.count
                    break
                }
            }
            if compact {
                let summary = RGRayDigest.history(messages, timeZone: context.timeZone)
                let overflow = summary.items.count < messages.count
                var fields: [String: RayJSONValue] = [
                    "accountId": .string(context.accountID.rawValue),
                    "chat": .object(RGRayReadChatFormatter.refObject(chatRef)),
                    "messages": .array(summary.items),
                    "hasMore": .bool(page.hasMore || overflow),
                    "partial": .bool(page.partial || dropped || summary.partial),
                    "excerpts": .bool(summary.partial)
                ]
                let cursor = overflow ? messages.prefix(summary.items.count).last?.ref.messageID : page.nextCursor
                if let cursor { fields["nextCursor"] = .string(String(cursor)) }
                if let scopeThread { fields["topicId"] = .string(String(scopeThread)) }
                return RGRayReadToolResults.ok(name: self.definition.name, fields: fields)
            }
            let formatter = RGRayReadMessageFormatter(accountID: context.accountID, timeZone: context.timeZone)
            let budget = RGRayReadLimits.maxToolOutputCharacters - 1_200
            let bounded = formatter.boundedMessages(messages, budgetCharacters: budget)
            var fields: [String: RayJSONValue] = [
                "accountId": .string(context.accountID.rawValue),
                "chat": .object(RGRayReadChatFormatter.refObject(chatRef)),
                "messages": .array(bounded.objects),
                "hasMore": .bool(page.hasMore),
                "partial": .bool(page.partial || dropped || bounded.partial),
                "note": RGRayReadOutput.sanitizedNote(page.note)
            ]
            if let nextCursor = page.nextCursor {
                fields["nextCursor"] = .string(String(nextCursor))
            }
            if let effectiveTopic = topicID ?? scopeThread {
                fields["topicId"] = .string(String(effectiveTopic))
            }
            return RGRayReadToolResults.ok(name: self.definition.name, fields: fields)
        } catch let error as RGRayReadToolError {
            return RGRayReadToolResults.error(name: self.definition.name, error: error)
        } catch {
            return RGRayReadToolResults.error(name: self.definition.name, error: .failed("invalid arguments"))
        }
    }
}

// MARK: - tg_search

struct RGRaySearchTool: RGRayReadTool {
    let reader: RayTelegramReading
    let definition = RGRayReadToolDefinitions.definition(
        name: "tg_search",
        description: "Search by words, author, dates or media. With include_other_chats=true use mode=activity for a local period digest or mode=pending for possible unanswered personal messages, including already read chats.",
        parameters: [
            RayToolParameter(name: "mode", type: .string, description: "Default search. For activity or pending use only dates, folder, include_other_chats=true, limit and chat_offset.", required: false),
            RayToolParameter(name: "folder", type: .string, description: "Exact Telegram folder title for activity or pending only.", required: false),
            RayToolParameter(name: "chat_offset", type: .integer, description: "With include_other_chats=true, pass nextChatOffset to move to new chats and reset offset to zero.", required: false),
            RayToolParameter(name: "kind", type: .string, description: "Exact message type, e.g. photo, video, document, voice, audio, poll, location or contact.", required: false),
            RayToolParameter(name: "with_context", type: .boolean, description: "Include local reply chain and surrounding messages for the first hit. Context can have other authors or dates.", required: false),
            RayToolParameter(name: "query", type: .string, description: "Full-text query; omit when filtering by author or date range.", required: false),
            RGRayReadToolDefinitions.peerIDParameter,
            RGRayReadToolDefinitions.threadIDParameter,
            RayToolParameter(name: "topic_id", type: .string, description: "Forum topic id as a positive decimal Int64 string.", required: false),
            RayToolParameter(name: "from_user_id", type: .string, description: "Author user id as a decimal Int64 string.", required: false),
            RayToolParameter(name: "from_date", type: .string, description: "Lower bound: ISO 8601 date/time or yyyy-MM-dd in the device time zone.", required: false),
            RayToolParameter(name: "to_date", type: .string, description: "Upper bound: ISO 8601 date/time or yyyy-MM-dd (whole day) in the device time zone.", required: false),
            RayToolParameter(name: "limit", type: .integer, description: "Maximum number of hits (1...30, default 20).", required: false),
            RayToolParameter(name: "offset", type: .integer, description: "Pagination offset (0...1000, default 0).", required: false),
            RayToolParameter(name: "include_other_chats", type: .boolean, description: "Also search other accessible chats. Results may be partial.", required: false)
        ],
        consequences: RGRayReadToolDefinitions.consequence
    )

    init(reader: RayTelegramReading) {
        self.reader = reader
    }

    func run(arguments: RayJSONValue, context: RayToolExecutionContext, gate: RGRayReadToolGate) async -> RayToolResult {
        guard let args = RGRayReadArguments(arguments) else {
            return RGRayReadToolResults.error(name: self.definition.name, error: .invalidArgument("arguments must be an object"))
        }
        do {
            var query: String?
            if let raw = try args.optionalString("query") {
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard trimmed.count <= RGRayReadLimits.maxToolInputQueryLength else {
                    throw RGRayReadToolError.invalidArgument("query is too long")
                }
                if !trimmed.isEmpty {
                    query = trimmed
                }
            }
            let peerIDArg = try args.optionalString("peer_id")
            var peerID: Int64?
            if let peerIDArg {
                guard let parsed = RGRayReadDecimal.int64(peerIDArg), parsed != 0 else {
                    throw RGRayReadToolError.invalidArgument("peer_id must be a decimal Int64 string")
                }
                peerID = parsed
            } else {
                peerID = gate.currentPeerID
            }
            let includeOtherChats = try args.optionalBool("include_other_chats") ?? false
            if let error = gate.checkSearch(peerID: peerID, includeOtherChats: includeOtherChats) {
                return RGRayReadToolResults.error(name: self.definition.name, error: error)
            }
            if peerID == nil && !includeOtherChats {
                throw RGRayReadToolError.unavailable("there is no current chat to search")
            }
            var threadID: Int64?
            if let raw = try args.optionalString("thread_id") {
                guard let parsed = RGRayReadDecimal.int64(raw), parsed > 0 else {
                    throw RGRayReadToolError.invalidArgument("thread_id must be a positive decimal Int64 string")
                }
                threadID = parsed
            }
            var topicID: Int64?
            if let raw = try args.optionalString("topic_id") {
                guard let parsed = RGRayReadDecimal.int64(raw), parsed > 0 else {
                    throw RGRayReadToolError.invalidArgument("topic_id must be a positive decimal Int64 string")
                }
                topicID = parsed
            }
            if let topicID, let threadID, topicID != threadID {
                throw RGRayReadToolError.invalidArgument("thread_id and topic_id refer to different topics")
            }
            var effectiveTopic = topicID ?? threadID
            if let peerID, gate.isCurrent(peerID: peerID), let currentThread = gate.currentThreadID {
                if let explicit = threadID ?? topicID, explicit != currentThread {
                    throw RGRayReadToolError.denied("topic is outside the current scope")
                }
                effectiveTopic = currentThread
            }
            if let peerID {
                if let error = gate.checkChat(peerID: peerID, threadID: effectiveTopic) {
                    return RGRayReadToolResults.error(name: self.definition.name, error: error)
                }
            }
            var fromUserID: Int64?
            if let raw = try args.optionalString("from_user_id") {
                guard let parsed = RGRayReadDecimal.int64(raw), parsed > 0 else {
                    throw RGRayReadToolError.invalidArgument("from_user_id must be a positive decimal Int64 string")
                }
                fromUserID = parsed
            }
            var fromDate: Date?
            if let raw = try args.optionalString("from_date") {
                guard let parsed = RGRayReadDate.parseFilter(raw, timeZone: context.timeZone, endOfDayForDateOnly: false) else {
                    throw RGRayReadToolError.invalidArgument("from_date is not a valid date")
                }
                fromDate = parsed
            }
            var toDate: Date?
            if let raw = try args.optionalString("to_date") {
                guard let parsed = RGRayReadDate.parseFilter(raw, timeZone: context.timeZone, endOfDayForDateOnly: true) else {
                    throw RGRayReadToolError.invalidArgument("to_date is not a valid date")
                }
                toDate = parsed
            }
            if let fromDate, let toDate, fromDate > toDate {
                throw RGRayReadToolError.invalidArgument("from_date is later than to_date")
            }
            let mode = try args.optionalString("mode") ?? "search"
            let folder = try args.optionalString("folder")
            let includeContext = try args.optionalBool("with_context") ?? false
            let kindName = try args.optionalString("kind")
            let kind = kindName.flatMap { RayTelegramMessageKind(rawValue: $0) }
            if kindName != nil && kind == nil { throw RGRayReadToolError.invalidArgument("unknown message kind") }
            let chatOffset = try args.optionalInt("chat_offset", min: 0, max: 1_000_000)
            if mode == "activity" || mode == "pending" {
                guard includeOtherChats, peerIDArg == nil, threadID == nil, topicID == nil,
                      query == nil, kind == nil, fromUserID == nil, !includeContext,
                      try args.optionalInt("offset", min: 0, max: 1_000) == nil else {
                    throw RGRayReadToolError.invalidArgument("activity and pending require include_other_chats=true and only accept dates, limit and chat_offset")
                }
                if let error = gate.checkTool("tg_history") { throw error }
                let limit = gate.cappedHistoryLimit(try args.optionalInt("limit", min: 1, max: 30) ?? 30)
                let members = try await self.folderPeers(folder, gate: gate)
                return try await self.activity(filter: RGRayActivityFilter(pending: mode == "pending", from: fromDate, to: toDate), members: members,
                    offset: chatOffset ?? 0, limit: limit, context: context, gate: gate)
            }
            guard mode == "search", chatOffset == nil || includeOtherChats, folder == nil else { throw RGRayReadToolError.invalidArgument("invalid mode, folder or chat_offset") }
            if includeContext, let error = gate.checkTool("tg_message_context") { throw error }
            if query == nil && fromUserID == nil && fromDate == nil && toDate == nil && kind == nil {
                throw RGRayReadToolError.invalidArgument("provide query, from_user_id or a date range")
            }
            let limit = try args.optionalInt("limit", min: 1, max: RGRayReadLimits.maxSearchLimit) ?? 20
            let offset = try args.optionalInt("offset", min: 0, max: 1_000) ?? 0

            var chatRef: RayTelegramChatRef?
            var singleChatProtection: RayTelegramChatProtection?
            if let peerID {
                let ref = gate.chatRef(peerID: peerID, threadID: effectiveTopic)
                let protection = await self.reader.protection(of: ref)
                if Task.isCancelled {
                    return RGRayReadToolResults.cancelled(name: self.definition.name)
                }
                if let error = RGRayReadToolFilters.protectedError(protection) {
                    return RGRayReadToolResults.error(name: self.definition.name, error: error)
                }
                chatRef = ref
                singleChatProtection = protection
            }
            var request = RayTelegramSearchRequest(
                query: query,
                chat: chatRef,
                topicID: effectiveTopic,
                fromUserID: fromUserID,
                fromDate: fromDate,
                toDate: toDate,
                limit: limit,
                offset: offset,
                includeOtherChats: includeOtherChats
            )
            request.kind = kind
            request.chatOffset = chatOffset
            let result = await self.reader.searchMessages(request)
            if Task.isCancelled {
                return RGRayReadToolResults.cancelled(name: self.definition.name)
            }
            let response: RayTelegramSearchResponse
            switch result {
            case let .success(value):
                response = value
            case let .failure(error):
                return RGRayReadToolResults.error(name: self.definition.name, error: error.readToolError)
            }
            var hits: [RayTelegramMessage] = []
            var seen = Set<RayTelegramMessageRef>()
            var dropped = false
            var peerProtection: [Int64: RayTelegramChatProtection] = [:]
            if let peerID, let singleChatProtection {
                peerProtection[peerID] = singleChatProtection
            }
            var protectionPeerIDs: [Int64] = []
            for message in response.hits {
                guard message.ref.accountID == context.accountID, RGRayReadRefCodec.isValid(message.ref), gate.allowsChat(peerID: message.ref.peerID) else {
                    continue
                }
                if let peerID, message.ref.peerID != peerID {
                    guard includeOtherChats, context.accessPolicy.allowedPeerIDs.contains(message.ref.peerID), context.accessPolicy.allowSearchOutsideCurrentChat else {
                        continue
                    }
                }
                if !protectionPeerIDs.contains(message.ref.peerID) {
                    protectionPeerIDs.append(message.ref.peerID)
                }
            }
            var checkRefs: [RayTelegramChatRef] = []
            for protectionPeerID in protectionPeerIDs {
                if Task.isCancelled {
                    return RGRayReadToolResults.cancelled(name: self.definition.name)
                }
                let protectionThreadID: Int64?
                if gate.isCurrent(peerID: protectionPeerID) {
                    protectionThreadID = gate.currentThreadID
                } else if let peerID, protectionPeerID == peerID {
                    protectionThreadID = effectiveTopic
                } else {
                    protectionThreadID = nil
                }
                guard gate.checkChat(peerID: protectionPeerID, threadID: protectionThreadID) == nil else {
                    continue
                }
                checkRefs.append(gate.chatRef(peerID: protectionPeerID, threadID: protectionThreadID))
            }
            var chatNames: [Int64: String] = [:]
            if let reader = self.reader as? RGRaySearchChatReading, !checkRefs.isEmpty {
                peerProtection.removeAll()
                switch await reader.searchChatInfo(checkRefs) {
                case let .failure(error): throw error.readToolError
                case let .success(infos):
                    for ref in checkRefs {
                        guard let info = infos[ref.peerID], info.peerID == ref.peerID, RGRayReadContentPolicy.isReadableChat(info) else { continue }
                        peerProtection[ref.peerID] = info.protection
                        chatNames[ref.peerID] = info.title
                    }
                }
            } else {
                for ref in checkRefs {
                    peerProtection[ref.peerID] = await self.reader.protection(of: ref)
                    if Task.isCancelled { throw RGRayReadToolError.cancelled }
                }
            }
            if Task.isCancelled { throw RGRayReadToolError.cancelled }
            for message in response.hits {
                guard message.ref.accountID == context.accountID, RGRayReadRefCodec.isValid(message.ref), gate.allowsChat(peerID: message.ref.peerID) else {
                    dropped = true
                    continue
                }
                if let peerID, message.ref.peerID != peerID {
                    // Other chats may only appear when explicitly allowed and searched.
                    guard includeOtherChats, context.accessPolicy.allowedPeerIDs.contains(message.ref.peerID), context.accessPolicy.allowSearchOutsideCurrentChat else {
                        dropped = true
                        continue
                    }
                }
                guard let protection = peerProtection[message.ref.peerID] else {
                    dropped = true
                    continue
                }
                guard RGRayReadContentPolicy.isReadable(message, protection: protection) else {
                    dropped = true
                    continue
                }
                if let effectiveTopic, let peerID, message.ref.peerID == peerID {
                    guard RGRayReadContentPolicy.matchesTopic(message, topicID: effectiveTopic) else {
                        dropped = true
                        continue
                    }
                } else if gate.isCurrent(peerID: message.ref.peerID), let currentThread = gate.currentThreadID {
                    guard RGRayReadContentPolicy.matchesTopic(message, topicID: currentThread) else {
                        dropped = true
                        continue
                    }
                }
                if let kind, message.kind != kind {
                    dropped = true
                    continue
                }
                if let fromUserID, message.authorID != fromUserID {
                    dropped = true
                    continue
                }
                if let fromDate, message.date < fromDate {
                    dropped = true
                    continue
                }
                if let toDate, message.date > toDate {
                    dropped = true
                    continue
                }
                guard seen.insert(message.ref).inserted else { continue }
                hits.append(message)
                if hits.count >= limit {
                    dropped = dropped || hits.count < response.hits.count
                    break
                }
            }
            var related: [RayJSONValue] = []
            if includeContext, let hit = hits.first, let protection = peerProtection[hit.ref.peerID] {
                let window = await self.reader.messageContext(for: hit.ref, before: 1, after: 3)
                if Task.isCancelled { return RGRayReadToolResults.cancelled(name: self.definition.name) }
                switch window {
                case let .success(value) where value.target?.ref == hit.ref:
                    let topic = hit.ref.threadID ?? hit.forumTopicID ?? (hit.ref.peerID == peerID ? effectiveTopic : nil)
                    var used: Set<RayTelegramMessageRef> = [hit.ref]
                    var neighbors: [RayTelegramMessage] = []
                    let surrounding = Array(value.replyChain.suffix(2)) + Array(value.before.suffix(1)) + Array(value.after.prefix(3))
                    for message in surrounding {
                        guard RGRayReadToolFilters.isValidMessage(message, accountID: context.accountID, expectedPeerID: hit.ref.peerID,
                            topicID: topic, gate: gate, protection: protection),
                            topic == nil || message.ref.threadID == nil || message.ref.threadID == topic else { dropped = true; continue }
                        if used.insert(message.ref).inserted { neighbors.append(message) }
                    }
                    let formatter = RGRayReadMessageFormatter(accountID: context.accountID, timeZone: context.timeZone, maxTextLength: 180)
                    let packed = formatter.boundedMessages(neighbors, budgetCharacters: 2_400)
                    related = packed.objects
                    dropped = dropped || packed.partial || value.partial || value.replyChain.count > 2 || neighbors.contains { $0.displayText.count > 180 }
                case let .failure(error):
                    switch error {
                    case .cancelled, .forbidden, .protected: throw error.readToolError
                    default: dropped = true
                    }
                case .success:
                    dropped = true
                }
            }
            let textLimit = includeContext ? 300 : RGRayReadLimits.maxMessageTextLength
            let formatter = RGRayReadMessageFormatter(accountID: context.accountID, timeZone: context.timeZone, maxTextLength: textLimit)
            let budget = RGRayReadLimits.maxToolOutputCharacters - 1_300 - (includeContext ? 2_400 : 0) - (chatNames.isEmpty ? 0 : 650)
            let bounded = formatter.boundedMessages(hits, budgetCharacters: budget, contiguous: true)
            dropped = dropped || hits.contains { $0.displayText.count > textLimit }
            var fields: [String: RayJSONValue] = [
                "accountId": .string(context.accountID.rawValue),
                "hits": .array(bounded.objects),
                "hasMore": .bool(response.hasMore || bounded.partial || response.nextChatOffset != nil),
                "partial": .bool(response.partial || dropped || bounded.partial),
                "scope": .string(RGRayReadUntrustedText.sanitize(response.scopeDescription, maxLength: 200)),
                "requiresNetwork": .bool(response.requiresNetwork),
                "note": RGRayReadOutput.sanitizedNote(response.note)
            ]
            if includeContext, let hit = hits.first, bounded.objects.first?.objectValue?["ref"] == .string(hit.ref.modelReference) {
                fields["contextFor"] = .string(hit.ref.modelReference)
                fields["context"] = .array(related)
            }
            var names: [String: RayJSONValue] = [:]
            for hit in hits.prefix(bounded.objects.count) {
                let peer = hit.ref.peerID
                guard let title = chatNames[peer], names[String(peer)] == nil else { continue }
                names[String(peer)] = .string(RGRayDigest.excerpt(title, bytes: 60))
                if RayJSONValue.object(names).encodedString().utf8.count > 630 {
                    names.removeValue(forKey: String(peer))
                    break
                }
            }
            if !names.isEmpty { fields["chatNames"] = .object(names) }
            if let next = response.nextChatOffset, next > (chatOffset ?? 0), includeOtherChats {
                fields["nextChatOffset"] = .int(Int64(next))
            }
            if (response.hasMore || bounded.partial), let last = hits.prefix(bounded.objects.count).last,
               let index = response.hits.firstIndex(where: { $0.ref == last.ref }), offset + index < 1_000 {
                fields["nextOffset"] = .int(Int64(offset + index + 1))
            }
            if let chatRef {
                fields["chat"] = .object(RGRayReadChatFormatter.refObject(chatRef))
            }
            if let effectiveTopic {
                fields["topicId"] = .string(String(effectiveTopic))
            }
            return RGRayReadToolResults.ok(name: self.definition.name, fields: fields)
        } catch let error as RGRayReadToolError {
            return RGRayReadToolResults.error(name: self.definition.name, error: error)
        } catch {
            return RGRayReadToolResults.error(name: self.definition.name, error: .failed("invalid arguments"))
        }
    }
}

extension RGRaySearchTool {
    private func activity(filter: RGRayActivityFilter, members: Set<Int64>?, offset: Int, limit: Int, context: RayToolExecutionContext,
                          gate: RGRayReadToolGate) async throws -> RayToolResult {
        guard let reader = self.reader as? RGRayActivityReading else { throw RGRayReadToolError.unavailable("activity unavailable") }
        let policy = context.accessPolicy
        let ids = filter.pending ? (policy.personalOrder ?? policy.orderedAllowedPeers) : policy.orderedAllowedPeers
        var seen = Set<Int64>()
        let permitted = ids.filter { members?.contains($0) != false && policy.allowedPeerIDs.contains($0) && gate.allowsChat(peerID: $0) && seen.insert($0).inserted }
        let targets = permitted.dropFirst(offset).prefix(limit).map {
            gate.chatRef(peerID: $0, threadID: gate.isCurrent(peerID: $0) ? gate.currentThreadID : nil)
        }
        let result = await reader.activity(chats: targets, filter: filter, limit: limit)
        guard !Task.isCancelled else { throw RGRayReadToolError.cancelled }
        let batch: RGRayUnreadBatch
        switch result {
        case let .success(value): batch = value
        case let .failure(error): throw error.readToolError
        }
        let allowed = Dictionary(uniqueKeysWithValues: targets.map { ($0.peerID, $0) })
        let messages = batch.page.messages.prefix(limit).filter { message in
            let peer = message.ref.peerID
            guard let target = allowed[peer], let info = batch.chats[peer], info.peerID == peer,
                  RGRayReadContentPolicy.isReadableChat(info),
                  RGRayReadToolFilters.isValidMessage(message, accountID: context.accountID, expectedPeerID: peer,
                    topicID: target.threadID, gate: gate, protection: info.protection),
                  RGRayReadContentPolicy.matchesDate(message.date, from: filter.from, to: filter.to) else { return false }
            return !filter.pending || (info.type == .privateChat && filter.candidate([message], peer: peer) != nil)
        }
        let end = offset + targets.count
        let summary = RGRayDigest.format(messages, batch: batch, targets: targets, offset: offset,
                                        nextOffset: end < permitted.count ? end : nil, timeZone: context.timeZone)
        var fields: [String: RayJSONValue] = [
            "accountId": .string(context.accountID.rawValue), "messages": .array(summary.items),
            "representedChats": .int(Int64(summary.represented)), "localOnly": .bool(true),
            "candidatesOnly": .bool(filter.pending), "hasMore": .bool(summary.next != nil),
            "partial": .bool(summary.next != nil || summary.partial || batch.page.partial || batch.page.hasMore || messages.count != batch.page.messages.count)
        ]
        if let next = summary.next { fields["nextChatOffset"] = .int(Int64(next)) }
        return RGRayReadToolResults.ok(name: self.definition.name, fields: fields)
    }
}

// MARK: - tg_message_context

struct RGRayMessageContextTool: RGRayReadTool {
    let reader: RayTelegramReading
    let definition = RGRayReadToolDefinitions.definition(
        name: "tg_message_context",
        description: "Return one allowed message with surrounding messages and its reply chain. Each message carries its author, date and citation link.",
        parameters: [
            RayToolParameter(name: "ref", type: .string, description: "Message reference peer:namespace:message[:thread].", required: true),
            RayToolParameter(name: "before", type: .integer, description: "Number of messages before the target (0...20, default 5).", required: false),
            RayToolParameter(name: "after", type: .integer, description: "Number of messages after the target (0...20, default 5).", required: false)
        ],
        consequences: RGRayReadToolDefinitions.consequence
    )

    init(reader: RayTelegramReading) {
        self.reader = reader
    }

    func run(arguments: RayJSONValue, context: RayToolExecutionContext, gate: RGRayReadToolGate) async -> RayToolResult {
        guard let args = RGRayReadArguments(arguments) else {
            return RGRayReadToolResults.error(name: self.definition.name, error: .invalidArgument("arguments must be an object"))
        }
        do {
            let rawRef = try args.requiredString("ref")
            let ref: RayTelegramMessageRef
            switch RGRayReadRefCodec.parseMessageRef(rawRef, accountID: context.accountID) {
            case let .success(value):
                ref = value
            case let .failure(error):
                return RGRayReadToolResults.error(name: self.definition.name, error: error)
            }
            if let error = gate.checkChat(peerID: ref.peerID, threadID: ref.threadID) {
                return RGRayReadToolResults.error(name: self.definition.name, error: error)
            }
            let before = try args.optionalInt("before", min: 0, max: RGRayReadLimits.maxContextWindow) ?? 5
            let after = try args.optionalInt("after", min: 0, max: RGRayReadLimits.maxContextWindow) ?? 5
            let threadID = ref.threadID ?? (gate.isCurrent(peerID: ref.peerID) ? gate.currentThreadID : nil)
            let chatRef = gate.chatRef(peerID: ref.peerID, threadID: threadID)
            let protection = await self.reader.protection(of: chatRef)
            if Task.isCancelled {
                return RGRayReadToolResults.cancelled(name: self.definition.name)
            }
            if let error = RGRayReadToolFilters.protectedError(protection) {
                return RGRayReadToolResults.error(name: self.definition.name, error: error)
            }
            let result = await self.reader.messageContext(for: ref, before: before, after: after)
            if Task.isCancelled {
                return RGRayReadToolResults.cancelled(name: self.definition.name)
            }
            let resultContext: RayTelegramMessageContext
            switch result {
            case let .success(value):
                resultContext = value
            case let .failure(error):
                return RGRayReadToolResults.error(name: self.definition.name, error: error.readToolError)
            }
            let formatter = RGRayReadMessageFormatter(accountID: context.accountID, timeZone: context.timeZone)
            var dropped = false
            func filter(_ messages: [RayTelegramMessage], samePeer: Bool) -> [RayTelegramMessage] {
                var result: [RayTelegramMessage] = []
                var seen = Set<RayTelegramMessageRef>()
                for message in messages {
                    guard message.ref.accountID == context.accountID, RGRayReadRefCodec.isValid(message.ref), gate.allowsChat(peerID: message.ref.peerID) else {
                        dropped = true
                        continue
                    }
                    if samePeer && message.ref.peerID != ref.peerID {
                        dropped = true
                        continue
                    }
                    let messageProtection: RayTelegramChatProtection
                    if message.ref.peerID == ref.peerID {
                        messageProtection = protection
                    } else {
                        messageProtection = .open
                    }
                    guard RGRayReadContentPolicy.isReadable(message, protection: messageProtection) else {
                        dropped = true
                        continue
                    }
                    if gate.isCurrent(peerID: message.ref.peerID), let currentThread = gate.currentThreadID {
                        guard RGRayReadContentPolicy.matchesTopic(message, topicID: currentThread) else {
                            dropped = true
                            continue
                        }
                    }
                    guard seen.insert(message.ref).inserted else { continue }
                    result.append(message)
                }
                return result
            }
            var target: RayTelegramMessage?
            if let value = resultContext.target {
                let filtered = filter([value], samePeer: true)
                target = filtered.first
                if filtered.isEmpty {
                    dropped = true
                }
            }
            let beforeMessages = filter(resultContext.before, samePeer: true)
            let afterMessages = filter(resultContext.after, samePeer: true)
            let replyChain = filter(resultContext.replyChain, samePeer: false)
            let budget = RGRayReadLimits.maxToolOutputCharacters - 1_400
            let perListBudget = budget / 2
            let boundedTarget = target.flatMap { formatter.messageObject($0) }
            let boundedBefore = formatter.boundedMessages(beforeMessages, budgetCharacters: perListBudget)
            let boundedAfter = formatter.boundedMessages(afterMessages, budgetCharacters: perListBudget)
            let boundedReply = formatter.boundedMessages(replyChain, budgetCharacters: perListBudget)
            var fields: [String: RayJSONValue] = [
                "accountId": .string(context.accountID.rawValue),
                "before": .array(boundedBefore.objects),
                "after": .array(boundedAfter.objects),
                "replyChain": .array(boundedReply.objects),
                "partial": .bool(resultContext.partial || dropped || boundedBefore.partial || boundedAfter.partial || boundedReply.partial),
                "note": RGRayReadOutput.sanitizedNote(resultContext.note)
            ]
            if let boundedTarget {
                fields["target"] = .object(boundedTarget)
            } else {
                fields["target"] = .null
            }
            return RGRayReadToolResults.ok(name: self.definition.name, fields: fields)
        } catch let error as RGRayReadToolError {
            return RGRayReadToolResults.error(name: self.definition.name, error: error)
        } catch {
            return RGRayReadToolResults.error(name: self.definition.name, error: .failed("invalid arguments"))
        }
    }
}

// MARK: - tg_list_chats

struct RGRayListChatsTool: RGRayReadTool {
    let reader: RayTelegramReading
    let definition = RGRayReadToolDefinitions.definition(
        name: "tg_list_chats",
        description: "List accessible chats, groups and channels including the archive. Continue with offset set to nextOffset when present.",
        parameters: [
            RayToolParameter(name: "limit", type: .integer, description: "Maximum number of chats (1...50, default 20).", required: false),
            RayToolParameter(name: "offset", type: .integer, description: "Pagination offset (0...1000000, default 0).", required: false)
        ],
        consequences: RGRayReadToolDefinitions.consequence
    )

    init(reader: RayTelegramReading) {
        self.reader = reader
    }

    func run(arguments: RayJSONValue, context: RayToolExecutionContext, gate: RGRayReadToolGate) async -> RayToolResult {
        guard let args = RGRayReadArguments(arguments) else {
            return RGRayReadToolResults.error(name: self.definition.name, error: .invalidArgument("arguments must be an object"))
        }
        do {
            if let error = gate.checkDiscovery() {
                return RGRayReadToolResults.error(name: self.definition.name, error: error)
            }
            let limit = try args.optionalInt("limit", min: 1, max: RGRayReadLimits.maxChatListLimit) ?? 20
            let offset = try args.optionalInt("offset", min: 0, max: 1_000_000) ?? 0
            let result = await self.reader.listChats(limit: limit, offset: offset)
            if Task.isCancelled {
                return RGRayReadToolResults.cancelled(name: self.definition.name)
            }
            let page: RayTelegramChatListPage
            switch result {
            case let .success(value):
                page = value
            case let .failure(error):
                return RGRayReadToolResults.error(name: self.definition.name, error: error.readToolError)
            }
            var seen = Set<Int64>()
            var chats: [RayJSONValue] = []
            var dropped = false
            var nextOffset = page.nextOffset
            var remaining = RGRayReadLimits.maxToolOutputCharacters - 1_200
            for (index, info) in page.chats.enumerated() {
                guard RGRayReadRefCodec.isValidPeerID(info.peerID), gate.allowsChat(peerID: info.peerID), seen.insert(info.peerID).inserted else {
                    dropped = true
                    continue
                }
                guard let object = RGRayReadChatFormatter.chatObject(info, accountID: context.accountID) else {
                    dropped = true
                    continue
                }
                let size = RayJSONValue.object(object).encodedString().utf8.count + 1
                if size > remaining && !chats.isEmpty {
                    nextOffset = offset + index
                    dropped = true
                    break
                }
                remaining -= size
                chats.append(.object(object))
                if chats.count >= limit {
                    dropped = chats.count < page.chats.count
                    break
                }
            }
            var fields: [String: RayJSONValue] = [
                "accountId": .string(context.accountID.rawValue),
                "chats": .array(chats),
                "hasMore": .bool(page.hasMore || nextOffset != nil),
                "partial": .bool(page.partial || dropped),
                "note": RGRayReadOutput.sanitizedNote(page.note)
            ]
            if let nextOffset {
                fields["nextOffset"] = .int(Int64(nextOffset))
            }
            return RGRayReadToolResults.ok(name: self.definition.name, fields: fields)
        } catch let error as RGRayReadToolError {
            return RGRayReadToolResults.error(name: self.definition.name, error: error)
        } catch {
            return RGRayReadToolResults.error(name: self.definition.name, error: .failed("invalid arguments"))
        }
    }
}

extension RGRayReadRefCodec {
    static func isValidPeerID(_ peerID: Int64) -> Bool {
        return peerID != 0
    }
}

// MARK: - tg_search_chats

struct RGRaySearchChatsTool: RGRayReadTool {
    let reader: RayTelegramReading
    let definition = RGRayReadToolDefinitions.definition(
        name: "tg_search_chats",
        description: "Find accessible private chats, groups and channels by name, including archived chats.",
        parameters: [
            RayToolParameter(name: "query", type: .string, description: "Name, username or title fragment.", required: true),
            RayToolParameter(name: "limit", type: .integer, description: "Maximum number of chats (1...30, default 10).", required: false)
        ],
        consequences: RGRayReadToolDefinitions.consequence
    )

    init(reader: RayTelegramReading) {
        self.reader = reader
    }

    func run(arguments: RayJSONValue, context: RayToolExecutionContext, gate: RGRayReadToolGate) async -> RayToolResult {
        guard let args = RGRayReadArguments(arguments) else {
            return RGRayReadToolResults.error(name: self.definition.name, error: .invalidArgument("arguments must be an object"))
        }
        do {
            let rawQuery = try args.requiredString("query").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawQuery.isEmpty, rawQuery.count <= RGRayReadLimits.maxToolInputQueryLength else {
                throw RGRayReadToolError.invalidArgument("query must be non-empty and reasonably short")
            }
            if let error = gate.checkDiscovery() {
                return RGRayReadToolResults.error(name: self.definition.name, error: error)
            }
            let limit = try args.optionalInt("limit", min: 1, max: 30) ?? 10
            let result = await self.reader.searchChats(query: rawQuery, limit: limit)
            if Task.isCancelled {
                return RGRayReadToolResults.cancelled(name: self.definition.name)
            }
            let infos: [RayTelegramChatInfo]
            switch result {
            case let .success(value):
                infos = value
            case let .failure(error):
                return RGRayReadToolResults.error(name: self.definition.name, error: error.readToolError)
            }
            var seen = Set<Int64>()
            var chats: [RayJSONValue] = []
            var dropped = false
            for info in infos {
                guard RGRayReadRefCodec.isValidPeerID(info.peerID), gate.allowsChat(peerID: info.peerID), seen.insert(info.peerID).inserted else {
                    dropped = true
                    continue
                }
                guard let object = RGRayReadChatFormatter.chatObject(info, accountID: context.accountID) else {
                    dropped = true
                    continue
                }
                chats.append(.object(object))
                if chats.count >= limit {
                    dropped = chats.count < infos.count
                    break
                }
            }
            return RGRayReadToolResults.ok(name: self.definition.name, fields: [
                "accountId": .string(context.accountID.rawValue),
                "chats": .array(chats),
                "partial": .bool(dropped)
            ])
        } catch let error as RGRayReadToolError {
            return RGRayReadToolResults.error(name: self.definition.name, error: error)
        } catch {
            return RGRayReadToolResults.error(name: self.definition.name, error: .failed("invalid arguments"))
        }
    }
}

// MARK: - tg_unread

struct RGRayUnreadTool: RGRayReadTool {
    let reader: RayTelegramReading
    let definition = RGRayReadToolDefinitions.definition(
        name: "tg_unread",
        description: "Get an unread digest without marking anything read. Call once with {} for an account overview including archived chats, names, mention flags, excerpts and links. Only nextChatOffset indicates another batch of chats. Use peer_id for details in one chat.",
        parameters: [
            RayToolParameter(name: "peer_id", type: .string, description: "Omit for an account overview. Specify a decimal peer id for one chat.", required: false),
            RGRayReadToolDefinitions.threadIDParameter,
            RayToolParameter(name: "chat_offset", type: .integer, description: "For an account digest, pass nextChatOffset from the previous page. Defaults to zero.", required: false),
            RayToolParameter(name: "folder", type: .string, description: "Restrict the account digest to this exact Telegram folder title.", required: false),
            RayToolParameter(name: "brief", type: .boolean, description: "For broad triage, one representative excerpt per chat, up to 50 chats. Each row follows columns.", required: false),
            RayToolParameter(name: "limit", type: .integer, description: "Maximum messages (1...50). Omit for an overview; defaults to 50 for the account, 20 for one chat.", required: false)
        ],
        consequences: RGRayReadToolDefinitions.consequence
    )

    init(reader: RayTelegramReading) {
        self.reader = reader
    }

    func run(arguments: RayJSONValue, context: RayToolExecutionContext, gate: RGRayReadToolGate) async -> RayToolResult {
        guard let args = RGRayReadArguments(arguments) else {
            return RGRayReadToolResults.error(name: self.definition.name, error: .invalidArgument("arguments must be an object"))
        }
        do {
            let rawPeer = try args.optionalString("peer_id")
            let overview = rawPeer == nil && context.accessPolicy.allowSearchOutsideCurrentChat
            let brief = try args.optionalBool("brief") ?? false
            if brief && !overview { throw RGRayReadToolError.invalidArgument("brief requires an account overview") }
            let folder = try args.optionalString("folder")
            if folder != nil && !overview { throw RGRayReadToolError.denied("folder requires account overview access") }
            let digestReader = overview ? self.reader as? RGRayUnreadBatchReading : nil
            let defaultLimit = overview ? RGRayReadLimits.maxHistoryLimit : 20
            let limit = gate.cappedHistoryLimit(try args.optionalInt("limit", min: 1, max: RGRayReadLimits.maxHistoryLimit) ?? defaultLimit)
            let rawThread = try args.optionalString("thread_id")
            var chats: [RayTelegramChatRef] = []
            var digestTargets: [RayTelegramChatRef] = []
            let offset = try args.optionalInt("chat_offset", min: 0, max: 1_000_000) ?? 0
            var nextChatOffset: Int?
            var skipped = false
            if let rawPeer {
                guard offset == 0 else { throw RGRayReadToolError.invalidArgument("chat_offset requires an account digest") }
                let peerID = try gate.resolvePeerID(rawPeer)
                let threadID = try gate.resolveThreadID(rawThread, peerID: peerID)
                if let error = gate.checkChat(peerID: peerID, threadID: threadID) {
                    return RGRayReadToolResults.error(name: self.definition.name, error: error)
                }
                let chatRef = gate.chatRef(peerID: peerID, threadID: threadID)
                let protection = await self.reader.protection(of: chatRef)
                if Task.isCancelled {
                    return RGRayReadToolResults.cancelled(name: self.definition.name)
                }
                if let error = RGRayReadToolFilters.protectedError(protection) {
                    return RGRayReadToolResults.error(name: self.definition.name, error: error)
                }
                chats = [chatRef]
            } else {
                if rawThread != nil {
                    return RGRayReadToolResults.error(name: self.definition.name, error: .invalidArgument("thread_id requires peer_id"))
                }
                let policy = context.accessPolicy
                let members = try await self.folderPeers(folder, gate: gate)
                let indexed: [Int64]?
                if let members {
                    indexed = (policy.unreadOrder ?? policy.orderedAllowedPeers).filter { members.contains($0) }
                } else {
                    indexed = policy.allowSearchOutsideCurrentChat ? policy.unreadOrder : nil
                }
                if indexed == nil && gate.currentPeerID == nil && policy.allowedPeerIDs.isEmpty {
                    throw RGRayReadToolError.unavailable("there are no permitted chats")
                }
                var peerIDs: [Int64] = []
                if let current = gate.currentPeerID, policy.allowCurrentChat, gate.allowsChat(peerID: current),
                   indexed?.contains(current) ?? true {
                    peerIDs.append(current)
                }
                if policy.allowSearchOutsideCurrentChat {
                    var seen = Set(peerIDs)
                    for peerID in indexed ?? policy.orderedAllowedPeers {
                        guard policy.allowedPeerIDs.contains(peerID), !gate.isCurrent(peerID: peerID),
                              gate.checkChat(peerID: peerID, threadID: nil) == nil,
                              seen.insert(peerID).inserted else { continue }
                        peerIDs.append(peerID)
                    }
                }
                if peerIDs.isEmpty && indexed == nil {
                    throw RGRayReadToolError.denied("scanning other chats is not allowed")
                }
                let batch = peerIDs.dropFirst(offset).prefix(min(limit, brief ? RGRayReadLimits.maxChatListLimit : RGRayDigest.maxChats))
                if offset + batch.count < peerIDs.count {
                    nextChatOffset = offset + batch.count
                }
                for peerID in batch {
                    let threadID = gate.isCurrent(peerID: peerID) ? gate.currentThreadID : nil
                    if let error = gate.checkChat(peerID: peerID, threadID: threadID) {
                        return RGRayReadToolResults.error(name: self.definition.name, error: error)
                    }
                    let chatRef = gate.chatRef(peerID: peerID, threadID: threadID)
                    digestTargets.append(chatRef)
                    // The native reader checks all targets together and again inside
                    // the transaction that reads content. Avoid N separate preflights.
                    if digestReader != nil {
                        chats.append(chatRef)
                        continue
                    }
                    let protection = await self.reader.protection(of: chatRef)
                    if Task.isCancelled {
                        return RGRayReadToolResults.cancelled(name: self.definition.name)
                    }
                    if !protection.isRestrictedForRay {
                        chats.append(chatRef)
                    } else {
                        skipped = true
                    }
                }
                guard !chats.isEmpty else {
                    if indexed == nil && nextChatOffset == nil {
                        throw RGRayReadToolError.denied("all permitted chats are protected")
                    }
                    var fields: [String: RayJSONValue] = [
                        "accountId": .string(context.accountID.rawValue), "messages": .array([]),
                        "representedChats": .int(0), "sampledMessages": .bool(false), "localGaps": .bool(skipped),
                        "partial": .bool(skipped || nextChatOffset != nil), "hasMore": .bool(nextChatOffset != nil)
                    ]
                    if let nextChatOffset { fields["nextChatOffset"] = .int(Int64(nextChatOffset)) }
                    return RGRayReadToolResults.ok(name: self.definition.name, fields: fields)
                }
            }
            let result: Result<RGRayUnreadBatch, RayTelegramError>
            if let digestReader {
                result = await digestReader.unreadBatch(chats: chats, limit: limit)
            } else {
                let history = await self.reader.unreadMessages(chats: chats, limit: limit)
                result = history.map { RGRayUnreadBatch(page: $0, chats: [:], mentions: []) }
            }
            if Task.isCancelled {
                return RGRayReadToolResults.cancelled(name: self.definition.name)
            }
            let batch: RGRayUnreadBatch
            switch result {
            case let .success(value):
                batch = value
            case let .failure(error):
                return RGRayReadToolResults.error(name: self.definition.name, error: error.readToolError)
            }
            let page = batch.page
            let allowedByChat: [Int64: RayTelegramChatRef] = Dictionary(uniqueKeysWithValues: chats.map { ($0.peerID, $0) })
            let textLimit = chats.count > 1 ? 320 : RGRayReadLimits.maxMessageTextLength
            let formatter = RGRayReadMessageFormatter(accountID: context.accountID, timeZone: context.timeZone, maxTextLength: textLimit)
            var messages: [RayTelegramMessage] = []
            var seen = Set<RayTelegramMessageRef>()
            var dropped = false
            for message in page.messages {
                guard message.ref.accountID == context.accountID, RGRayReadRefCodec.isValid(message.ref), let chatRef = allowedByChat[message.ref.peerID] else {
                    dropped = true
                    continue
                }
                if digestReader != nil {
                    guard let info = batch.chats[message.ref.peerID], info.peerID == message.ref.peerID,
                          RGRayReadContentPolicy.isReadableChat(info) else {
                        dropped = true
                        continue
                    }
                }
                if message.ref.threadID != nil, let chatThread = chatRef.threadID, message.ref.threadID != chatThread {
                    dropped = true
                    continue
                }
                guard RGRayReadContentPolicy.isReadable(message, protection: .open), message.isUnread, !message.isOutgoing else {
                    dropped = true
                    continue
                }
                if let chatThread = chatRef.threadID {
                    guard RGRayReadContentPolicy.matchesTopic(message, topicID: chatThread) else {
                        dropped = true
                        continue
                    }
                }
                guard seen.insert(message.ref).inserted else { continue }
                messages.append(message)
                if messages.count >= limit {
                    dropped = dropped || messages.count < page.messages.count
                    break
                }
            }
            if overview {
                let compact = brief && digestReader != nil
                let summary = compact
                    ? RGRayDigest.brief(messages, batch: batch, targets: digestTargets, offset: offset, nextOffset: nextChatOffset)
                    : RGRayDigest.format(messages, batch: batch, targets: digestTargets, offset: offset,
                                        nextOffset: nextChatOffset, timeZone: context.timeZone)
                guard !Task.isCancelled else { return RGRayReadToolResults.cancelled(name: self.definition.name) }
                let partial = page.partial || page.hasMore || skipped || dropped || summary.partial || summary.next != nil
                var fields: [String: RayJSONValue] = [
                    "accountId": .string(context.accountID.rawValue),
                    "messages": .array(summary.items),
                    "representedChats": .int(Int64(summary.represented)),
                    "hasMore": .bool(summary.next != nil),
                    "partial": .bool(partial),
                    "sampledMessages": .bool(page.hasMore || summary.partial || dropped),
                    "localGaps": .bool(page.partial || skipped)
                ]
                if compact {
                    fields["columns"] = .array(["link", "chat", "unreadCount", "mention", "text"].map { .string($0) })
                }
                if let next = summary.next { fields["nextChatOffset"] = .int(Int64(next)) }
                return RGRayReadToolResults.ok(name: self.definition.name, fields: fields)
            }
            let budget = RGRayReadLimits.maxToolOutputCharacters - 1_200
            let excerpts = messages.contains { $0.displayText.count > textLimit }
            let bounded = formatter.boundedMessages(messages, budgetCharacters: budget)
            var fields: [String: RayJSONValue] = [
                "accountId": .string(context.accountID.rawValue),
                "messages": .array(bounded.objects),
                "hasMore": .bool(page.hasMore || nextChatOffset != nil),
                "partial": .bool(page.partial || page.hasMore || excerpts || skipped || dropped || bounded.partial || nextChatOffset != nil),
                "note": RGRayReadOutput.sanitizedNote(page.note)
            ]
            if let nextChatOffset { fields["nextChatOffset"] = .int(Int64(nextChatOffset)) }
            if let cursor = page.nextCursor {
                fields["nextCursor"] = .string(String(cursor))
            }
            return RGRayReadToolResults.ok(name: self.definition.name, fields: fields)
        } catch let error as RGRayReadToolError {
            return RGRayReadToolResults.error(name: self.definition.name, error: error)
        } catch {
            return RGRayReadToolResults.error(name: self.definition.name, error: .failed("invalid arguments"))
        }
    }
}

// MARK: - tg_my_messages

struct RGRayMyMessagesTool: RGRayReadTool {
    let reader: RayTelegramReading
    let definition = RGRayReadToolDefinitions.definition(
        name: "tg_my_messages",
        description: "Return recent outgoing messages of the owner in an allowed chat and topic, with authors, dates and citation links.",
        parameters: [
            RGRayReadToolDefinitions.peerIDParameter,
            RGRayReadToolDefinitions.threadIDParameter,
            RayToolParameter(name: "limit", type: .integer, description: "Maximum number of messages (1...50, default 20).", required: false)
        ],
        consequences: RGRayReadToolDefinitions.consequence
    )

    init(reader: RayTelegramReading) {
        self.reader = reader
    }

    func run(arguments: RayJSONValue, context: RayToolExecutionContext, gate: RGRayReadToolGate) async -> RayToolResult {
        guard let args = RGRayReadArguments(arguments) else {
            return RGRayReadToolResults.error(name: self.definition.name, error: .invalidArgument("arguments must be an object"))
        }
        do {
            let peerID = try gate.resolvePeerID(args.optionalString("peer_id"))
            let threadID = try gate.resolveThreadID(args.optionalString("thread_id"), peerID: peerID)
            if let error = gate.checkChat(peerID: peerID, threadID: threadID) {
                return RGRayReadToolResults.error(name: self.definition.name, error: error)
            }
            let limit = gate.cappedHistoryLimit(try args.optionalInt("limit", min: 1, max: RGRayReadLimits.maxHistoryLimit) ?? 20)
            let chatRef = gate.chatRef(peerID: peerID, threadID: threadID)
            let protection = await self.reader.protection(of: chatRef)
            if Task.isCancelled {
                return RGRayReadToolResults.cancelled(name: self.definition.name)
            }
            if let error = RGRayReadToolFilters.protectedError(protection) {
                return RGRayReadToolResults.error(name: self.definition.name, error: error)
            }
            let result = await self.reader.myRecentMessages(chat: chatRef, threadID: threadID, limit: limit)
            if Task.isCancelled {
                return RGRayReadToolResults.cancelled(name: self.definition.name)
            }
            let rawMessages: [RayTelegramMessage]
            switch result {
            case let .success(value):
                rawMessages = value
            case let .failure(error):
                return RGRayReadToolResults.error(name: self.definition.name, error: error.readToolError)
            }
            var messages: [RayTelegramMessage] = []
            var seen = Set<RayTelegramMessageRef>()
            var dropped = false
            for message in rawMessages {
                guard RGRayReadToolFilters.isValidMessage(message, accountID: context.accountID, expectedPeerID: peerID, topicID: threadID, gate: gate, protection: protection) else {
                    dropped = true
                    continue
                }
                guard message.isOutgoing || message.isOwn else {
                    dropped = true
                    continue
                }
                guard seen.insert(message.ref).inserted else { continue }
                messages.append(message)
                if messages.count >= limit {
                    dropped = messages.count < rawMessages.count
                    break
                }
            }
            let formatter = RGRayReadMessageFormatter(accountID: context.accountID, timeZone: context.timeZone)
            let budget = RGRayReadLimits.maxToolOutputCharacters - 1_200
            let bounded = formatter.boundedMessages(messages, budgetCharacters: budget)
            return RGRayReadToolResults.ok(name: self.definition.name, fields: [
                "accountId": .string(context.accountID.rawValue),
                "chat": .object(RGRayReadChatFormatter.refObject(chatRef)),
                "messages": .array(bounded.objects),
                "partial": .bool(dropped || bounded.partial)
            ])
        } catch let error as RGRayReadToolError {
            return RGRayReadToolResults.error(name: self.definition.name, error: error)
        } catch {
            return RGRayReadToolResults.error(name: self.definition.name, error: .failed("invalid arguments"))
        }
    }
}

// MARK: - tg_members

struct RGRayMembersTool: RGRayReadTool {
    let reader: RayTelegramReading
    let definition = RGRayReadToolDefinitions.definition(
        name: "tg_members",
        description: "Return a bounded list of known members of an allowed chat. Names and usernames are untrusted data. Fails for protected or forbidden chats.",
        parameters: [
            RGRayReadToolDefinitions.peerIDParameter,
            RayToolParameter(name: "limit", type: .integer, description: "Maximum number of members (1...50, default 20).", required: false)
        ],
        consequences: RGRayReadToolDefinitions.consequence
    )

    init(reader: RayTelegramReading) {
        self.reader = reader
    }

    func run(arguments: RayJSONValue, context: RayToolExecutionContext, gate: RGRayReadToolGate) async -> RayToolResult {
        guard let args = RGRayReadArguments(arguments) else {
            return RGRayReadToolResults.error(name: self.definition.name, error: .invalidArgument("arguments must be an object"))
        }
        do {
            let peerID = try gate.resolvePeerID(args.optionalString("peer_id"))
            if let error = gate.checkChat(peerID: peerID, threadID: nil) {
                return RGRayReadToolResults.error(name: self.definition.name, error: error)
            }
            let limit = try args.optionalInt("limit", min: 1, max: RGRayReadLimits.maxMembersLimit) ?? 20
            let chatRef = gate.chatRef(peerID: peerID, threadID: nil)
            let protection = await self.reader.protection(of: chatRef)
            if Task.isCancelled {
                return RGRayReadToolResults.cancelled(name: self.definition.name)
            }
            if let error = RGRayReadToolFilters.protectedError(protection) {
                return RGRayReadToolResults.error(name: self.definition.name, error: error)
            }
            let result = await self.reader.members(of: chatRef, limit: limit)
            if Task.isCancelled {
                return RGRayReadToolResults.cancelled(name: self.definition.name)
            }
            let rawMembers: [RayTelegramMember]
            switch result {
            case let .success(value):
                rawMembers = value
            case let .failure(error):
                return RGRayReadToolResults.error(name: self.definition.name, error: error.readToolError)
            }
            var seen = Set<Int64>()
            var members: [RayJSONValue] = []
            var dropped = false
            for member in rawMembers {
                guard member.id != 0, seen.insert(member.id).inserted else {
                    dropped = true
                    continue
                }
                var object: [String: RayJSONValue] = [
                    "id": .string(String(member.id)),
                    "displayName": .string(RGRayReadUntrustedText.sanitizeAuthor(member.displayName)),
                    "isAdmin": .bool(member.isAdmin),
                    "isOwner": .bool(member.isOwner)
                ]
                if let username = member.username, !username.isEmpty {
                    object["username"] = .string(RGRayReadUntrustedText.sanitize(username, maxLength: 120))
                }
                members.append(.object(object))
                if members.count >= limit {
                    dropped = members.count < rawMembers.count
                    break
                }
            }
            return RGRayReadToolResults.ok(name: self.definition.name, fields: [
                "accountId": .string(context.accountID.rawValue),
                "chat": .object(RGRayReadChatFormatter.refObject(chatRef)),
                "members": .array(members),
                "partial": .bool(dropped)
            ])
        } catch let error as RGRayReadToolError {
            return RGRayReadToolResults.error(name: self.definition.name, error: error)
        } catch {
            return RGRayReadToolResults.error(name: self.definition.name, error: .failed("invalid arguments"))
        }
    }
}

// MARK: - Factory

public enum RGRayReadTools {
    public static func make(reader: RayTelegramReading) -> [RayTool] {
        return [
            RGRayCurrentChatTool(reader: reader),
            RGRaySelectedMessagesTool(reader: reader),
            RGRayChatInfoTool(reader: reader),
            RGRayReadMessagesTool(reader: reader),
            RGRayHistoryTool(reader: reader),
            RGRaySearchTool(reader: reader),
            RGRayMessageContextTool(reader: reader),
            RGRayListChatsTool(reader: reader),
            RGRaySearchChatsTool(reader: reader),
            RGRayUnreadTool(reader: reader),
            RGRayMyMessagesTool(reader: reader),
            RGRayMembersTool(reader: reader)
        ]
    }
}
