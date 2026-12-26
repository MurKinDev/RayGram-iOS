import Foundation
import RayContracts

/// Action tools for Telegram. Every mutating tool (including navigation) is a
/// `RayPreviewableTool` with an always-on confirmation policy; `tg_preview_reply` is a local-only
/// read that never writes a draft or calls the acting half.
public enum RGRayActionTools {
    public static func make(actions: RayTelegramActing, reader: RayTelegramReading) -> [RayTool] {
        var result: [RayTool] = [
            RGRayPreviewReplyTool(actions: actions, reader: reader),
            RGRayActionTool(kind: .send, actions: actions, reader: reader),
            RGRayActionTool(kind: .reply, actions: actions, reader: reader),
            RGRayActionTool(kind: .openMessage, actions: actions, reader: reader),
            RGRayActionTool(kind: .openChat, actions: actions, reader: reader)
        ]
        let capabilities = actions.capabilities
        if capabilities.canDraft {
            result.append(RGRayActionTool(kind: .writeDraft, actions: actions, reader: reader))
        }
        if capabilities.canReact {
            result.append(RGRayActionTool(kind: .react, actions: actions, reader: reader))
        }
        if capabilities.canSchedule {
            result.append(RGRayActionTool(kind: .schedule, actions: actions, reader: reader))
        }
        if capabilities.canEdit {
            result.append(RGRayActionTool(kind: .edit, actions: actions, reader: reader))
        }
        if capabilities.canForward {
            result.append(RGRayActionTool(kind: .forward, actions: actions, reader: reader))
        }
        if capabilities.canDelete {
            result.append(RGRayActionTool(kind: .delete, actions: actions, reader: reader))
        }
        if capabilities.canArchive {
            result.append(RGRayActionTool(kind: .archive, actions: actions, reader: reader))
        }
        if capabilities.canPin {
            result.append(RGRayActionTool(kind: .pin, actions: actions, reader: reader))
        }
        if capabilities.canMute {
            result.append(RGRayActionTool(kind: .mute, actions: actions, reader: reader))
        }
        return result
    }
}

// MARK: - Schemas

private enum RGRayActionDefinitions {
    static func parameter(_ name: String, _ type: RayToolParameterType, _ description: String, required: Bool = true) -> RayToolParameter {
        return RayToolParameter(name: name, type: type, description: description, required: required)
    }

    static let peerID = parameter("peer_id", .string, "Decimal Int64 peer id of the target chat. Always taken from trusted context or read results; never pass an account id here.")
    static let threadID = parameter("thread_id", .string, "Optional decimal Int64 forum topic/thread id. Omit in non-threaded chats. Must equal the current thread for the current chat.", required: false)
    static let replyTo = parameter("reply_to", .string, "Optional message reference `peer:namespace:message[:thread]` in the same chat and thread.", required: false)
    static let requiredReplyTo = parameter("reply_to", .string, "Message reference `peer:namespace:message[:thread]` in the same chat and thread to reply to.")
    static let text = parameter("text", .string, "Full message text, 1...4096 UTF-16 units. It is never truncated.")
    static let ref = parameter("ref", .string, "Message reference `peer:namespace:message[:thread]` in the allowed scope.")
    static let refs = RayToolParameter(name: "refs", type: .array, description: "One to twenty unique message references from the same chat and thread.", required: true, itemType: .string)
    static let reaction = parameter("reaction", .string, "Built-in Telegram reaction emoji. Paid/stars reactions are forbidden.")
    static let scheduleAt = parameter("schedule_at", .string, "Decimal Unix timestamp (seconds) in the future when Telegram should send the message.")
    static let replaceExisting = parameter("replace_existing", .boolean, "Explicitly allows replacing an existing Telegram draft. Defaults to false; without it a non-empty draft is never overwritten.", required: false)
    static let archived = parameter("archived", .boolean, "true moves the chat into the archive; false returns it to the main list.")
    static let pinned = parameter("pinned", .boolean, "true pins the message; false unpins it.")
    static let muted = parameter("muted", .boolean, "true mutes notifications; false unmutes them.")

    static func definition(name: String, description: String, parameters: [RayToolParameter], effectClass: RayEffectClass, consequences: String) -> RayToolDefinition {
        return RayToolDefinition(
            name: name,
            description: description,
            parameters: RayToolSchema(parameters: parameters),
            access: .owner,
            category: "telegram",
            effectClass: effectClass,
            confirmationPolicy: .always,
            timeoutMilliseconds: 15_000,
            outputLimit: 8_000,
            consequences: consequences
        )
    }
}

// MARK: - Parsed arguments

private enum RGRayParsedAction {
    case writeDraft(peerID: Int64, threadID: Int64?, replyTo: RayTelegramMessageRef?, text: String, replaceExisting: Bool)
    case send(peerID: Int64, threadID: Int64?, text: String)
    case reply(peerID: Int64, threadID: Int64?, replyTo: RayTelegramMessageRef, text: String)
    case openMessage(ref: RayTelegramMessageRef)
    case openChat(peerID: Int64, threadID: Int64?)
    case react(ref: RayTelegramMessageRef, reaction: String)
    case schedule(peerID: Int64, threadID: Int64?, replyTo: RayTelegramMessageRef?, text: String, scheduleAt: Int64)
    case edit(ref: RayTelegramMessageRef, text: String)
    case forward(source: RayTelegramMessageRef, peerID: Int64, threadID: Int64?)
    case delete(refs: [RayTelegramMessageRef])
    case archive(peerID: Int64, archived: Bool)
    case pin(ref: RayTelegramMessageRef, pinned: Bool)
    case mute(peerID: Int64, threadID: Int64?, muted: Bool)
}

private enum RGRayActionParsingForKind {
    private static func checkReply(_ reply: RayTelegramMessageRef, peerID: Int64, threadID: Int64?) throws {
        if let denial = RGRayActionPolicy.replyThreadDenial(reply: reply, peerID: peerID, threadID: threadID) {
            throw RGRayActionValidationFailure(denial)
        }
    }

    static func parse(kind: RGRayActionKind, arguments: RayJSONValue, accountID: RayAccountID) throws -> RGRayParsedAction {
        let object = try RGRayActionParsing.object(arguments)
        switch kind {
        case .writeDraft:
            let peerID = try RGRayActionParsing.peerID(object)
            let threadID = try RGRayActionParsing.threadID(object)
            let replyTo: RayTelegramMessageRef?
            if let raw = try RGRayActionParsing.optionalString(object, "reply_to") {
                replyTo = try RGRayActionParsing.modelReference(raw, accountID: accountID)
            } else {
                replyTo = nil
            }
            if let replyTo {
                try self.checkReply(replyTo, peerID: peerID, threadID: threadID)
            }
            let text = try RGRayActionParsing.text(object)
            let replaceExisting = try RGRayActionParsing.optionalBool(object, "replace_existing", default: false)
            return .writeDraft(peerID: peerID, threadID: threadID, replyTo: replyTo, text: text, replaceExisting: replaceExisting)
        case .send:
            let peerID = try RGRayActionParsing.peerID(object)
            let threadID = try RGRayActionParsing.threadID(object)
            let text = try RGRayActionParsing.text(object)
            return .send(peerID: peerID, threadID: threadID, text: text)
        case .reply:
            let peerID = try RGRayActionParsing.peerID(object)
            let threadID = try RGRayActionParsing.threadID(object)
            let replyTo = try RGRayActionParsing.reference(object, "reply_to", accountID: accountID)
            try self.checkReply(replyTo, peerID: peerID, threadID: threadID)
            let text = try RGRayActionParsing.text(object)
            return .reply(peerID: peerID, threadID: threadID, replyTo: replyTo, text: text)
        case .openMessage:
            let ref = try RGRayActionParsing.reference(object, "ref", accountID: accountID)
            return .openMessage(ref: ref)
        case .openChat:
            let peerID = try RGRayActionParsing.peerID(object)
            let threadID = try RGRayActionParsing.threadID(object)
            return .openChat(peerID: peerID, threadID: threadID)
        case .react:
            let ref = try RGRayActionParsing.reference(object, "ref", accountID: accountID)
            let reaction = try RGRayActionParsing.reaction(object)
            return .react(ref: ref, reaction: reaction)
        case .schedule:
            let peerID = try RGRayActionParsing.peerID(object)
            let threadID = try RGRayActionParsing.threadID(object)
            let replyTo: RayTelegramMessageRef?
            if let raw = try RGRayActionParsing.optionalString(object, "reply_to") {
                replyTo = try RGRayActionParsing.modelReference(raw, accountID: accountID)
            } else {
                replyTo = nil
            }
            if let replyTo {
                try self.checkReply(replyTo, peerID: peerID, threadID: threadID)
            }
            let text = try RGRayActionParsing.text(object)
            let scheduleAt = try RGRayActionParsing.scheduleTimestamp(object)
            return .schedule(peerID: peerID, threadID: threadID, replyTo: replyTo, text: text, scheduleAt: scheduleAt)
        case .edit:
            let ref = try RGRayActionParsing.reference(object, "ref", accountID: accountID)
            let text = try RGRayActionParsing.text(object)
            return .edit(ref: ref, text: text)
        case .forward:
            let source = try RGRayActionParsing.reference(object, "ref", accountID: accountID)
            let peerID = try RGRayActionParsing.peerID(object)
            let threadID = try RGRayActionParsing.threadID(object)
            return .forward(source: source, peerID: peerID, threadID: threadID)
        case .delete:
            let refs = try RGRayActionParsing.references(object, "refs", accountID: accountID)
            guard let first = refs.first else {
                throw RGRayActionValidationFailure("refs must not be empty")
            }
            for ref in refs {
                guard ref.peerID == first.peerID, ref.threadID == first.threadID else {
                    throw RGRayActionValidationFailure("all refs must belong to the same chat and thread")
                }
            }
            return .delete(refs: refs)
        case .archive:
            let peerID = try RGRayActionParsing.peerID(object)
            let archived = try RGRayActionParsing.requiredBool(object, "archived")
            return .archive(peerID: peerID, archived: archived)
        case .pin:
            let ref = try RGRayActionParsing.reference(object, "ref", accountID: accountID)
            let pinned = try RGRayActionParsing.requiredBool(object, "pinned")
            return .pin(ref: ref, pinned: pinned)
        case .mute:
            let peerID = try RGRayActionParsing.peerID(object)
            let threadID = try RGRayActionParsing.threadID(object)
            let muted = try RGRayActionParsing.requiredBool(object, "muted")
            return .mute(peerID: peerID, threadID: threadID, muted: muted)
        }
    }
}

// MARK: - Tool kind

enum RGRayActionKind: Sendable {
    case writeDraft
    case send
    case reply
    case openMessage
    case openChat
    case react
    case schedule
    case edit
    case forward
    case delete
    case archive
    case pin
    case mute

    var name: String {
        switch self {
        case .writeDraft: return RGRayActionToolName.writeDraft
        case .send: return RGRayActionToolName.send
        case .reply: return RGRayActionToolName.reply
        case .openMessage: return RGRayActionToolName.openMessage
        case .openChat: return RGRayActionToolName.openChat
        case .react: return RGRayActionToolName.react
        case .schedule: return RGRayActionToolName.schedule
        case .edit: return RGRayActionToolName.edit
        case .forward: return RGRayActionToolName.forward
        case .delete: return RGRayActionToolName.delete
        case .archive: return RGRayActionToolName.archive
        case .pin: return RGRayActionToolName.pin
        case .mute: return RGRayActionToolName.mute
        }
    }

    var effectClass: RayEffectClass {
        switch self {
        case .writeDraft:
            return .draftChange
        case .send, .reply:
            return .messageSend
        case .openMessage, .openChat:
            return .clientStateChange
        case .react, .schedule, .edit, .forward, .delete, .archive, .pin, .mute:
            return .externalEffect
        }
    }

    var definition: RayToolDefinition {
        switch self {
        case .writeDraft:
            return RGRayActionDefinitions.definition(
                name: self.name,
                description: "Write the prepared text as the Telegram draft for a chat/thread, optionally replying to a message. Never sends. Existing drafts are only replaced with explicit replace_existing=true and a still-current draft version.",
                parameters: [RGRayActionDefinitions.peerID, RGRayActionDefinitions.threadID, RGRayActionDefinitions.replyTo, RGRayActionDefinitions.text, RGRayActionDefinitions.replaceExisting],
                effectClass: self.effectClass,
                consequences: "Записывает черновик в Telegram и может синхронизировать его с сервером; сообщение не отправляется."
            )
        case .send:
            return RGRayActionDefinitions.definition(
                name: self.name,
                description: "Send a new text message to an allowed Telegram chat/thread after the owner confirms the exact card. Paid messages are forbidden and nothing is retried.",
                parameters: [RGRayActionDefinitions.peerID, RGRayActionDefinitions.threadID, RGRayActionDefinitions.text],
                effectClass: self.effectClass,
                consequences: "Отправляет сообщение в Telegram-чат."
            )
        case .reply:
            return RGRayActionDefinitions.definition(
                name: self.name,
                description: "Send a text reply to one specific message in an allowed Telegram chat/thread after confirming the exact recipient, reply target, thread and full text. Paid messages are forbidden.",
                parameters: [RGRayActionDefinitions.peerID, RGRayActionDefinitions.threadID, RGRayActionDefinitions.requiredReplyTo, RGRayActionDefinitions.text],
                effectClass: self.effectClass,
                consequences: "Отправляет ответ на конкретное сообщение в Telegram."
            )
        case .openMessage:
            return RGRayActionDefinitions.definition(
                name: self.name,
                description: "Open a verified message reference in the app after confirmation. Does not send or change any draft.",
                parameters: [RGRayActionDefinitions.ref],
                effectClass: self.effectClass,
                consequences: "Открывает сообщение в приложении; меняет текущий экран."
            )
        case .openChat:
            return RGRayActionDefinitions.definition(
                name: self.name,
                description: "Open an allowed Telegram chat or forum topic in the app after confirmation. Does not send or change any draft.",
                parameters: [RGRayActionDefinitions.peerID, RGRayActionDefinitions.threadID],
                effectClass: self.effectClass,
                consequences: "Открывает чат в приложении; меняет текущий экран."
            )
        case .react:
            return RGRayActionDefinitions.definition(
                name: self.name,
                description: "Set a built-in reaction on one message after confirmation. Paid reactions are forbidden.",
                parameters: [RGRayActionDefinitions.ref, RGRayActionDefinitions.reaction],
                effectClass: self.effectClass,
                consequences: "Добавляет реакцию от вашего имени; её увидят участники чата."
            )
        case .schedule:
            return RGRayActionDefinitions.definition(
                name: self.name,
                description: "Schedule a text message or reply for a future Unix timestamp after confirmation. Paid messages are forbidden.",
                parameters: [RGRayActionDefinitions.peerID, RGRayActionDefinitions.threadID, RGRayActionDefinitions.replyTo, RGRayActionDefinitions.text, RGRayActionDefinitions.scheduleAt],
                effectClass: self.effectClass,
                consequences: "Планирует автоматическую отправку сообщения в будущем."
            )
        case .edit:
            return RGRayActionDefinitions.definition(
                name: self.name,
                description: "Edit the text of one of your own messages after confirmation. Other users' messages are forbidden.",
                parameters: [RGRayActionDefinitions.ref, RGRayActionDefinitions.text],
                effectClass: self.effectClass,
                consequences: "Изменяет текст вашего сообщения для всех участников."
            )
        case .forward:
            return RGRayActionDefinitions.definition(
                name: self.name,
                description: "Forward one readable message from an allowed scope into an allowed destination chat/thread after confirmation.",
                parameters: [RGRayActionDefinitions.ref, RGRayActionDefinitions.peerID, RGRayActionDefinitions.threadID],
                effectClass: self.effectClass,
                consequences: "Пересылает сообщение в другой чат; получатели увидят пересылку."
            )
        case .delete:
            return RGRayActionDefinitions.definition(
                name: self.name,
                description: "Delete your own messages from one chat/thread after confirmation. Other users' messages are forbidden.",
                parameters: [RGRayActionDefinitions.refs],
                effectClass: self.effectClass,
                consequences: "Удаляет ваши сообщения из Telegram; восстановление невозможно."
            )
        case .archive:
            return RGRayActionDefinitions.definition(
                name: self.name,
                description: "Archive or unarchive an allowed chat after confirmation.",
                parameters: [RGRayActionDefinitions.peerID, RGRayActionDefinitions.archived],
                effectClass: self.effectClass,
                consequences: "Перемещает чат в архив или возвращает из архива."
            )
        case .pin:
            return RGRayActionDefinitions.definition(
                name: self.name,
                description: "Pin or unpin one readable message after confirmation, when the account has permission.",
                parameters: [RGRayActionDefinitions.ref, RGRayActionDefinitions.pinned],
                effectClass: self.effectClass,
                consequences: "Закрепляет или открепляет сообщение в чате."
            )
        case .mute:
            return RGRayActionDefinitions.definition(
                name: self.name,
                description: "Mute or unmute notifications for an allowed chat or forum topic after confirmation.",
                parameters: [RGRayActionDefinitions.peerID, RGRayActionDefinitions.threadID, RGRayActionDefinitions.muted],
                effectClass: self.effectClass,
                consequences: "Отключает или включает уведомления чата/темы."
            )
        }
    }
}

// MARK: - Mutating/previewable action tool

struct RGRayActionTool: RayPreviewableTool {
    let kind: RGRayActionKind
    let definition: RayToolDefinition
    let actions: RayTelegramActing
    let reader: RayTelegramReading

    init(kind: RGRayActionKind, actions: RayTelegramActing, reader: RayTelegramReading) {
        self.kind = kind
        self.definition = kind.definition
        self.actions = actions
        self.reader = reader
    }

    // MARK: Execution

    func execute(arguments: RayJSONValue, context: RayToolExecutionContext) async -> RayToolResult {
        let tool = self.definition.name
        if let denial = RGRayActionAuthorization.denial(tool: tool, context: context, actionsAccountID: self.actions.accountID, readerAccountID: self.reader.accountID, requiresMutation: true) {
            return RGRayActionResult.denied(tool: tool, message: denial)
        }
        switch self.definition.parameters.validate(arguments) {
        case let .failure(error):
            return RGRayActionResult.validationFailure(tool: tool, message: error.localizedDescription)
        case .success:
            break
        }
        let parsed: RGRayParsedAction
        do {
            parsed = try RGRayActionParsingForKind.parse(kind: self.kind, arguments: arguments, accountID: context.accountID)
        } catch let failure as RGRayActionValidationFailure {
            return RGRayActionResult.validationFailure(tool: tool, message: failure.message)
        } catch {
            return RGRayActionResult.validationFailure(tool: tool, message: "invalid arguments")
        }
        if let denial = RGRayActionAuthorization.executionDenial(tool: tool, context: context) {
            return RGRayActionResult.denied(tool: tool, message: denial)
        }
        guard let approved = context.approvedEffect else {
            return RGRayActionResult.denied(tool: tool, message: "an approved effect key is required for this action")
        }
        let argumentsDigest: String
        do {
            argumentsDigest = try RayArgumentDigest.make(arguments)
        } catch {
            return RGRayActionResult.validationFailure(tool: tool, message: "arguments cannot be digested")
        }
        guard approved.argumentsDigest == argumentsDigest else {
            return RGRayActionResult.denied(tool: tool, message: "approved arguments digest changed")
        }
        if Task.isCancelled {
            return RGRayActionResult.failure(tool: tool, status: .interrupted, message: "cancelled before the action")
        }
        return await self.executeParsed(parsed, argumentsDigest: argumentsDigest, approved: approved, context: context)
    }

    private func executeParsed(_ parsed: RGRayParsedAction, argumentsDigest: String, approved: RayEffectKey, context: RayToolExecutionContext) async -> RayToolResult {
        let tool = self.definition.name
        let accountID = context.accountID
        // `argumentsDigest` is already verified; keep the strong reference for clarity and to avoid
        // any accidental recomputation from a different representation.
        _ = argumentsDigest

        switch parsed {
        case let .writeDraft(peerID, threadID, replyTo, text, replaceExisting):
            switch await self.resolveChat(peerID: peerID, threadID: threadID, context: context, requireWrite: true) {
            case let .failure(error):
                return RGRayActionResult.failure(tool: tool, error: error)
            case let .success(chat):
                switch await RGRayActionChecks.resolveReply(reader: self.reader, reply: replyTo, chat: chat) {
                case let .failure(error):
                    return RGRayActionResult.failure(tool: tool, error: error)
                case .success:
                    break
                }
                if Task.isCancelled {
                    return RGRayActionResult.failure(tool: tool, status: .interrupted, message: "cancelled before writing the draft")
                }
                let previewRequest = RayTelegramDraftRequest(chat: RayTelegramChatRef(accountID: accountID, peerID: peerID, threadID: threadID), replyTo: replyTo, text: text, expectedDraftDigest: nil, allowReplaceExisting: replaceExisting)
                let stateResult = await self.actions.draftPreview(previewRequest)
                let state: RayTelegramDraftPreview
                switch stateResult {
                case let .success(value):
                    state = value
                case let .failure(error):
                    return RGRayActionResult.failure(tool: tool, error: error)
                }
                let hasExistingDraft = state.existingDraftDigest != nil || state.existingDraftText != nil
                let binding = self.draftBinding(accountID: accountID, peerID: peerID, threadID: threadID, replyTo: replyTo, existingDraftDigest: state.existingDraftDigest, existingDraftText: state.existingDraftText)
                guard approved.targetBinding == binding else {
                    return RGRayActionResult.denied(tool: tool, message: "approved target or draft version changed")
                }
                guard !hasExistingDraft || state.existingDraftDigest != nil else {
                    return RGRayActionResult.denied(tool: tool, message: "existing draft has no version and cannot be replaced safely")
                }
                // A non-empty existing draft needs an explicit replace flag; the actor checks the
                // digest again atomically inside ChatInterfaceState.update.
                if hasExistingDraft && !replaceExisting {
                    return RGRayActionResult.denied(tool: tool, message: "existing draft requires explicit replace_existing=true")
                }
                if Task.isCancelled {
                    return RGRayActionResult.failure(tool: tool, status: .interrupted, message: "cancelled before writing the draft")
                }
                let request = RayTelegramDraftRequest(chat: RayTelegramChatRef(accountID: accountID, peerID: peerID, threadID: threadID), replyTo: replyTo, text: text, expectedDraftDigest: state.existingDraftDigest, allowReplaceExisting: replaceExisting)
                let result = await self.actions.writeDraft(request)
                let cancelledAfterEffect = Task.isCancelled
                switch result {
                case let .failure(error):
                    return RGRayActionResult.failure(tool: tool, error: error)
                case let .success(draftResult):
                    if draftResult.conflict {
                        var output: [String: RayJSONValue] = [
                            "ok": .bool(false),
                            "written": .bool(false),
                            "conflict": .bool(true),
                            "error": .string("draft changed before it could be written")
                        ]
                        if let digest = draftResult.existingDraftDigest {
                            output["existingDraftDigest"] = .string(digest)
                        }
                        if let note = draftResult.note {
                            output["note"] = .string(note)
                        }
                        return RGRayActionResult.make(tool: tool, status: .error, output: .object(output))
                    }
                    guard draftResult.written else {
                        return RGRayActionResult.failure(tool: tool, status: .error, message: draftResult.note ?? "draft was not written")
                    }
                    var note = "Черновик записан в поле ввода Telegram и поставлен в очередь синхронизации; сообщение не отправлено. Локальный предпросмотр Ray не является черновиком Telegram."
                    if cancelledAfterEffect {
                        note += " Отмена запрошена после записи; результат уже мог примениться, не повторяйте без проверки."
                    }
                    var output: [String: RayJSONValue] = [
                        "ok": .bool(true),
                        "written": .bool(true),
                        "conflict": .bool(false),
                        "isTelegramDraft": .bool(true),
                        "syncQueued": .bool(true),
                        "note": .string(note)
                    ]
                    if let digest = draftResult.existingDraftDigest {
                        output["existingDraftDigest"] = .string(digest)
                    }
                    if cancelledAfterEffect {
                        output["cancelledAfterEffect"] = .bool(true)
                    }
                    return RGRayActionResult.make(tool: tool, status: .ok, output: .object(output))
                }
            }

        case let .send(peerID, threadID, text):
            return await self.executeSend(tool: tool, peerID: peerID, threadID: threadID, replyTo: nil, text: text, scheduleAt: nil, approved: approved, context: context)

        case let .reply(peerID, threadID, replyTo, text):
            return await self.executeSend(tool: tool, peerID: peerID, threadID: threadID, replyTo: replyTo, text: text, scheduleAt: nil, approved: approved, context: context)

        case let .schedule(peerID, threadID, replyTo, text, scheduleAt):
            return await self.executeSend(tool: tool, peerID: peerID, threadID: threadID, replyTo: replyTo, text: text, scheduleAt: scheduleAt, approved: approved, context: context)

        case let .openMessage(ref):
            switch await self.resolveChat(peerID: ref.peerID, threadID: ref.threadID, context: context, requireWrite: false) {
            case let .failure(error):
                return RGRayActionResult.failure(tool: tool, error: error)
            case let .success(chat):
                switch await RGRayActionChecks.resolveMessage(reader: self.reader, ref: ref, chat: chat, requireOwn: false) {
                case let .failure(error):
                    return RGRayActionResult.failure(tool: tool, error: error)
                case .success:
                    let binding = RGRayActionBinding.make(effectKind: tool, accountID: accountID, peerID: ref.peerID, threadID: ref.threadID, replyTo: nil, targets: [ref])
                    guard approved.targetBinding == binding else {
                        return RGRayActionResult.denied(tool: tool, message: "approved target changed")
                    }
                    if Task.isCancelled {
                        return RGRayActionResult.failure(tool: tool, status: .interrupted, message: "cancelled before opening the message")
                    }
                    let result = await self.actions.openMessage(ref)
                    let cancelledAfterEffect = Task.isCancelled
                    switch result {
                    case let .failure(error):
                        return RGRayActionResult.failure(tool: tool, error: error)
                    case .success:
                        var output: [String: RayJSONValue] = [
                            "ok": .bool(true),
                            "opened": .bool(true),
                            "messageRef": .string(ref.modelReference),
                            "link": .string(RGRayActionLink.modelLink(for: ref))
                        ]
                        if cancelledAfterEffect {
                            output["cancelledAfterEffect"] = .bool(true)
                            output["note"] = .string("Отмена запрошена после запуска навигации; экран уже мог измениться.")
                        }
                        return RGRayActionResult.make(tool: tool, status: .ok, output: .object(output))
                    }
                }
            }

        case let .openChat(peerID, threadID):
            switch await self.resolveChat(peerID: peerID, threadID: threadID, context: context, requireWrite: false) {
            case let .failure(error):
                return RGRayActionResult.failure(tool: tool, error: error)
            case .success:
                let binding = RGRayActionBinding.make(effectKind: tool, accountID: accountID, peerID: peerID, threadID: threadID, replyTo: nil)
                guard approved.targetBinding == binding else {
                    return RGRayActionResult.denied(tool: tool, message: "approved target changed")
                }
                if Task.isCancelled {
                    return RGRayActionResult.failure(tool: tool, status: .interrupted, message: "cancelled before opening the chat")
                }
                let result = await self.actions.openChat(RayTelegramChatRef(accountID: accountID, peerID: peerID, threadID: threadID))
                let cancelledAfterEffect = Task.isCancelled
                switch result {
                case let .failure(error):
                    return RGRayActionResult.failure(tool: tool, error: error)
                case .success:
                    var output: [String: RayJSONValue] = [
                        "ok": .bool(true),
                        "opened": .bool(true),
                        "peerID": .string(String(peerID))
                    ]
                    if let threadID {
                        output["threadID"] = .string(String(threadID))
                    }
                    if cancelledAfterEffect {
                        output["cancelledAfterEffect"] = .bool(true)
                        output["note"] = .string("Отмена запрошена после запуска навигации; экран уже мог измениться.")
                    }
                    return RGRayActionResult.make(tool: tool, status: .ok, output: .object(output))
                }
            }

        case let .react(ref, reaction):
            switch await self.resolveChat(peerID: ref.peerID, threadID: ref.threadID, context: context, requireWrite: false) {
            case let .failure(error):
                return RGRayActionResult.failure(tool: tool, error: error)
            case let .success(chat):
                switch await RGRayActionChecks.resolveMessage(reader: self.reader, ref: ref, chat: chat, requireOwn: false) {
                case let .failure(error):
                    return RGRayActionResult.failure(tool: tool, error: error)
                case .success:
                    let binding = RGRayActionBinding.make(effectKind: tool, accountID: accountID, peerID: ref.peerID, threadID: ref.threadID, replyTo: nil, targets: [ref], extras: [("reaction", reaction)])
                    guard approved.targetBinding == binding else {
                        return RGRayActionResult.denied(tool: tool, message: "approved target changed")
                    }
                    if Task.isCancelled {
                        return RGRayActionResult.failure(tool: tool, status: .interrupted, message: "cancelled before setting the reaction")
                    }
                    let result = await self.actions.setReaction(RayTelegramReactionRequest(message: ref, reaction: reaction))
                    let cancelledAfterEffect = Task.isCancelled
                    switch result {
                    case let .failure(error):
                        return RGRayActionResult.failure(tool: tool, error: error)
                    case .success:
                        var output: [String: RayJSONValue] = [
                            "ok": .bool(true),
                            "reactionSet": .bool(true),
                            "messageRef": .string(ref.modelReference),
                            "link": .string(RGRayActionLink.modelLink(for: ref))
                        ]
                        if cancelledAfterEffect {
                            output["cancelledAfterEffect"] = .bool(true)
                            output["note"] = .string("Отмена запрошена после запуска реакции; она уже могла примениться.")
                        }
                        return RGRayActionResult.make(tool: tool, status: .ok, output: .object(output))
                    }
                }
            }

        case let .edit(ref, text):
            switch await self.resolveChat(peerID: ref.peerID, threadID: ref.threadID, context: context, requireWrite: true) {
            case let .failure(error):
                return RGRayActionResult.failure(tool: tool, error: error)
            case let .success(chat):
                switch await RGRayActionChecks.resolveMessage(reader: self.reader, ref: ref, chat: chat, requireOwn: true) {
                case let .failure(error):
                    return RGRayActionResult.failure(tool: tool, error: error)
                case .success:
                    let binding = RGRayActionBinding.make(effectKind: tool, accountID: accountID, peerID: ref.peerID, threadID: ref.threadID, replyTo: nil, targets: [ref])
                    guard approved.targetBinding == binding else {
                        return RGRayActionResult.denied(tool: tool, message: "approved target changed")
                    }
                    if Task.isCancelled {
                        return RGRayActionResult.failure(tool: tool, status: .interrupted, message: "cancelled before editing the message")
                    }
                    let result = await self.actions.editMessage(RayTelegramEditRequest(message: ref, text: text))
                    let cancelledAfterEffect = Task.isCancelled
                    switch result {
                    case let .failure(error):
                        return RGRayActionResult.failure(tool: tool, error: error)
                    case .success:
                        var output: [String: RayJSONValue] = [
                            "ok": .bool(true),
                            "edited": .bool(true),
                            "messageRef": .string(ref.modelReference),
                            "link": .string(RGRayActionLink.modelLink(for: ref))
                        ]
                        if cancelledAfterEffect {
                            output["cancelledAfterEffect"] = .bool(true)
                            output["note"] = .string("Отмена запрошена после запуска изменения; оно уже могло примениться.")
                        }
                        return RGRayActionResult.make(tool: tool, status: .ok, output: .object(output))
                    }
                }
            }

        case let .forward(source, peerID, threadID):
            switch await self.resolveChat(peerID: source.peerID, threadID: source.threadID, context: context, requireWrite: false) {
            case let .failure(error):
                return RGRayActionResult.failure(tool: tool, error: error)
            case let .success(sourceChat):
                switch await RGRayActionChecks.resolveMessage(reader: self.reader, ref: source, chat: sourceChat, requireOwn: false) {
                case let .failure(error):
                    return RGRayActionResult.failure(tool: tool, error: error)
                case .success:
                    switch await self.resolveChat(peerID: peerID, threadID: threadID, context: context, requireWrite: true) {
                    case let .failure(error):
                        return RGRayActionResult.failure(tool: tool, error: error)
                    case .success:
                        let binding = RGRayActionBinding.make(effectKind: tool, accountID: accountID, peerID: peerID, threadID: threadID, replyTo: nil, extras: [("source", source.modelReference)])
                        guard approved.targetBinding == binding else {
                            return RGRayActionResult.denied(tool: tool, message: "approved target changed")
                        }
                        if Task.isCancelled {
                            return RGRayActionResult.failure(tool: tool, status: .interrupted, message: "cancelled before forwarding the message")
                        }
                        let destination = RayTelegramChatRef(accountID: accountID, peerID: peerID, threadID: threadID)
                        let result = await self.actions.forwardMessage(RayTelegramForwardRequest(source: source, destination: destination))
                        let cancelledAfterEffect = Task.isCancelled
                        switch result {
                        case let .failure(error):
                            return RGRayActionResult.failure(tool: tool, error: error)
                        case .success:
                            var output: [String: RayJSONValue] = [
                                "ok": .bool(true),
                                "forwarded": .bool(true),
                                "source": .string(source.modelReference),
                                "destinationPeerID": .string(String(peerID)),
                                "link": .string(RGRayActionLink.modelLink(for: source))
                            ]
                            if let threadID {
                                output["destinationThreadID"] = .string(String(threadID))
                            }
                            if cancelledAfterEffect {
                                output["cancelledAfterEffect"] = .bool(true)
                                output["note"] = .string("Отмена запрошена после постановки пересылки; проверьте чат.")
                            }
                            return RGRayActionResult.make(tool: tool, status: .ok, output: .object(output))
                        }
                    }
                }
            }

        case let .delete(refs):
            guard let first = refs.first else {
                return RGRayActionResult.validationFailure(tool: tool, message: "refs must not be empty")
            }
            switch await self.resolveChat(peerID: first.peerID, threadID: first.threadID, context: context, requireWrite: false) {
            case let .failure(error):
                return RGRayActionResult.failure(tool: tool, error: error)
            case let .success(chat):
                for ref in refs {
                    switch await RGRayActionChecks.resolveMessage(reader: self.reader, ref: ref, chat: chat, requireOwn: true) {
                    case let .failure(error):
                        return RGRayActionResult.failure(tool: tool, error: error)
                    case .success:
                        break
                    }
                }
                let binding = RGRayActionBinding.make(effectKind: tool, accountID: accountID, peerID: first.peerID, threadID: first.threadID, replyTo: nil, targets: refs)
                guard approved.targetBinding == binding else {
                    return RGRayActionResult.denied(tool: tool, message: "approved target changed")
                }
                if Task.isCancelled {
                    return RGRayActionResult.failure(tool: tool, status: .interrupted, message: "cancelled before deleting messages")
                }
                let result = await self.actions.deleteMessages(RayTelegramDeleteRequest(messages: refs))
                let cancelledAfterEffect = Task.isCancelled
                switch result {
                case let .failure(error):
                    return RGRayActionResult.failure(tool: tool, error: error)
                case .success:
                    var output: [String: RayJSONValue] = [
                        "ok": .bool(true),
                        "deleted": .bool(true),
                        "messageCount": .int(Int64(refs.count)),
                        "messageRefs": .array(refs.map { .string($0.modelReference) })
                    ]
                    if cancelledAfterEffect {
                        output["cancelledAfterEffect"] = .bool(true)
                        output["note"] = .string("Отмена запрошена после запуска удаления; проверьте чат.")
                    }
                    return RGRayActionResult.make(tool: tool, status: .ok, output: .object(output))
                }
            }

        case let .archive(peerID, archived):
            switch await self.resolveChat(peerID: peerID, threadID: nil, context: context, requireWrite: false) {
            case let .failure(error):
                return RGRayActionResult.failure(tool: tool, error: error)
            case .success:
                let binding = RGRayActionBinding.make(effectKind: tool, accountID: accountID, peerID: peerID, threadID: nil, replyTo: nil)
                guard approved.targetBinding == binding else {
                    return RGRayActionResult.denied(tool: tool, message: "approved target changed")
                }
                if Task.isCancelled {
                    return RGRayActionResult.failure(tool: tool, status: .interrupted, message: "cancelled before changing the archive state")
                }
                let result = await self.actions.setArchived(RayTelegramChatStateRequest(chat: RayTelegramChatRef(accountID: accountID, peerID: peerID, threadID: nil), value: archived))
                let cancelledAfterEffect = Task.isCancelled
                switch result {
                case let .failure(error):
                    return RGRayActionResult.failure(tool: tool, error: error)
                case .success:
                    var output: [String: RayJSONValue] = [
                        "ok": .bool(true),
                        "archived": .bool(archived),
                        "peerID": .string(String(peerID))
                    ]
                    if cancelledAfterEffect {
                        output["cancelledAfterEffect"] = .bool(true)
                        output["note"] = .string("Отмена запрошена после изменения архива.")
                    }
                    return RGRayActionResult.make(tool: tool, status: .ok, output: .object(output))
                }
            }

        case let .pin(ref, pinned):
            switch await self.resolveChat(peerID: ref.peerID, threadID: ref.threadID, context: context, requireWrite: false) {
            case let .failure(error):
                return RGRayActionResult.failure(tool: tool, error: error)
            case let .success(chat):
                switch await RGRayActionChecks.resolveMessage(reader: self.reader, ref: ref, chat: chat, requireOwn: false) {
                case let .failure(error):
                    return RGRayActionResult.failure(tool: tool, error: error)
                case .success:
                    let binding = RGRayActionBinding.make(effectKind: tool, accountID: accountID, peerID: ref.peerID, threadID: ref.threadID, replyTo: nil, targets: [ref])
                    guard approved.targetBinding == binding else {
                        return RGRayActionResult.denied(tool: tool, message: "approved target changed")
                    }
                    if Task.isCancelled {
                        return RGRayActionResult.failure(tool: tool, status: .interrupted, message: "cancelled before changing the pin")
                    }
                    let result = await self.actions.setPinned(RayTelegramPinRequest(message: ref, pinned: pinned))
                    let cancelledAfterEffect = Task.isCancelled
                    switch result {
                    case let .failure(error):
                        return RGRayActionResult.failure(tool: tool, error: error)
                    case .success:
                        var output: [String: RayJSONValue] = [
                            "ok": .bool(true),
                            "pinned": .bool(pinned),
                            "messageRef": .string(ref.modelReference),
                            "link": .string(RGRayActionLink.modelLink(for: ref))
                        ]
                        if cancelledAfterEffect {
                            output["cancelledAfterEffect"] = .bool(true)
                            output["note"] = .string("Отмена запрошена после запуска закрепления; проверьте чат.")
                        }
                        return RGRayActionResult.make(tool: tool, status: .ok, output: .object(output))
                    }
                }
            }

        case let .mute(peerID, threadID, muted):
            switch await self.resolveChat(peerID: peerID, threadID: threadID, context: context, requireWrite: false) {
            case let .failure(error):
                return RGRayActionResult.failure(tool: tool, error: error)
            case .success:
                let binding = RGRayActionBinding.make(effectKind: tool, accountID: accountID, peerID: peerID, threadID: threadID, replyTo: nil)
                guard approved.targetBinding == binding else {
                    return RGRayActionResult.denied(tool: tool, message: "approved target changed")
                }
                if Task.isCancelled {
                    return RGRayActionResult.failure(tool: tool, status: .interrupted, message: "cancelled before changing notifications")
                }
                let result = await self.actions.setMuted(RayTelegramChatStateRequest(chat: RayTelegramChatRef(accountID: accountID, peerID: peerID, threadID: threadID), value: muted))
                let cancelledAfterEffect = Task.isCancelled
                switch result {
                case let .failure(error):
                    return RGRayActionResult.failure(tool: tool, error: error)
                case .success:
                    var output: [String: RayJSONValue] = [
                        "ok": .bool(true),
                        "muted": .bool(muted),
                        "peerID": .string(String(peerID))
                    ]
                    if let threadID {
                        output["threadID"] = .string(String(threadID))
                    }
                    if cancelledAfterEffect {
                        output["cancelledAfterEffect"] = .bool(true)
                        output["note"] = .string("Отмена запрошена после изменения уведомлений.")
                    }
                    return RGRayActionResult.make(tool: tool, status: .ok, output: .object(output))
                }
            }
        }
    }

    private func executeSend(tool: String, peerID: Int64, threadID: Int64?, replyTo: RayTelegramMessageRef?, text: String, scheduleAt: Int64?, approved: RayEffectKey, context: RayToolExecutionContext) async -> RayToolResult {
        let accountID = context.accountID
        var scheduleDate: Date?
        if let scheduleAt {
            let now = Int64(context.now.timeIntervalSince1970)
            guard scheduleAt > now else {
                return RGRayActionResult.validationFailure(tool: tool, message: "schedule_at must be in the future")
            }
            guard scheduleAt <= Int64(Int32.max) else {
                return RGRayActionResult.validationFailure(tool: tool, message: "schedule_at is out of Telegram range")
            }
            scheduleDate = Date(timeIntervalSince1970: TimeInterval(scheduleAt))
        }
        switch await self.resolveChat(peerID: peerID, threadID: threadID, context: context, requireWrite: true) {
        case let .failure(error):
            return RGRayActionResult.failure(tool: tool, error: error)
        case let .success(chat):
            let replyResult = await RGRayActionChecks.resolveReply(reader: self.reader, reply: replyTo, chat: chat)
            switch replyResult {
            case let .failure(error):
                return RGRayActionResult.failure(tool: tool, error: error)
            case .success:
                var extras: [(String, String)] = []
                if let scheduleAt {
                    extras.append(("scheduleAt", String(scheduleAt)))
                }
                let binding = RGRayActionBinding.make(effectKind: tool, accountID: accountID, peerID: peerID, threadID: threadID, replyTo: replyTo, extras: extras)
                guard approved.targetBinding == binding else {
                    return RGRayActionResult.denied(tool: tool, message: "approved target changed")
                }
                if Task.isCancelled {
                    return RGRayActionResult.failure(tool: tool, status: .interrupted, message: "cancelled before sending the message")
                }
                let request = RayTelegramSendRequest(
                    chat: RayTelegramChatRef(accountID: accountID, peerID: peerID, threadID: threadID),
                    replyTo: replyTo,
                    text: text,
                    scheduleDate: scheduleDate,
                    silent: false,
                    operationID: context.operationID,
                    effectKey: approved.storageKey,
                    originTurnID: context.turnID
                )
                let result: Result<RayTelegramSendResult, RayTelegramError>
                if scheduleDate != nil {
                    result = await self.actions.scheduleMessage(request)
                } else {
                    result = await self.actions.sendMessage(request)
                }
                let cancelledAfterEffect = Task.isCancelled
                switch result {
                case let .failure(error):
                    return RGRayActionResult.failure(tool: tool, error: error)
                case let .success(sendResult):
                    if sendResult.status == .failed {
                        return RGRayActionResult.failure(tool: tool, status: .error, message: sendResult.note ?? "Telegram reported that the message failed")
                    }
                    let defaultNote: String
                    switch sendResult.status {
                    case .queued:
                        defaultNote = "Сообщение поставлено в очередь Telegram. Локальный id не подтверждает доставку; проверьте статус или чат."
                    case .sent:
                        defaultNote = "Telegram сообщил об успешной отправке."
                    case .unknown:
                        defaultNote = "Итог неизвестен. Не повторяйте отправку; проверьте чат вручную."
                    case .failed:
                        defaultNote = "Ошибка отправки."
                    }
                    var note = sendResult.note ?? defaultNote
                    if cancelledAfterEffect {
                        note += " Отмена запрошена после постановки в очередь; повторять автоматически нельзя."
                    }
                    var output: [String: RayJSONValue] = [
                        "ok": .bool(true),
                        "deliveryStatus": .string(sendResult.status.rawValue),
                        "localMessageIDs": .array(sendResult.localMessageIDs.map { .string($0) }),
                        "localIDsAreNotDeliveryConfirmation": .bool(true),
                        "scheduled": .bool(scheduleDate != nil),
                        "note": .string(note)
                    ]
                    if let scheduleDate {
                        output["scheduledAt"] = .string(String(scheduleAt ?? 0))
                        output["scheduledAtISO8601"] = .string(RGRayActionFormatting.date(scheduleDate, context: context))
                    }
                    if cancelledAfterEffect {
                        output["cancelledAfterEffect"] = .bool(true)
                    }
                    return RGRayActionResult.make(tool: tool, status: .ok, output: .object(output))
                }
            }
        }
    }

    // MARK: Preview

    func preview(arguments: RayJSONValue, context: RayToolExecutionContext) async -> RayToolPreview? {
        let tool = self.definition.name
        if RGRayActionAuthorization.denial(tool: tool, context: context, actionsAccountID: self.actions.accountID, readerAccountID: self.reader.accountID, requiresMutation: true) != nil {
            return nil
        }
        if Task.isCancelled {
            return nil
        }
        switch self.definition.parameters.validate(arguments) {
        case .failure:
            return nil
        case .success:
            break
        }
        let parsed: RGRayParsedAction
        do {
            parsed = try RGRayActionParsingForKind.parse(kind: self.kind, arguments: arguments, accountID: context.accountID)
        } catch {
            return nil
        }
        return await self.previewParsed(parsed, context: context)
    }

    private func previewParsed(_ parsed: RGRayParsedAction, context: RayToolExecutionContext) async -> RayToolPreview? {
        if Task.isCancelled {
            return nil
        }
        switch parsed {
        case let .writeDraft(peerID, threadID, replyTo, text, replaceExisting):
            switch await self.resolveChat(peerID: peerID, threadID: threadID, context: context, requireWrite: true) {
            case .failure:
                return nil
            case let .success(chat):
                let replyMessage: RayTelegramMessage?
                switch await RGRayActionChecks.resolveReply(reader: self.reader, reply: replyTo, chat: chat) {
                case .failure:
                    return nil
                case let .success(message):
                    replyMessage = message
                }
                if Task.isCancelled {
                    return nil
                }
                let request = RayTelegramDraftRequest(chat: RayTelegramChatRef(accountID: context.accountID, peerID: peerID, threadID: threadID), replyTo: replyTo, text: text, expectedDraftDigest: nil, allowReplaceExisting: replaceExisting)
                let stateResult = await self.actions.draftPreview(request)
                guard case let .success(state) = stateResult else {
                    return nil
                }
                if Task.isCancelled {
                    return nil
                }
                let hasExistingDraft = state.existingDraftDigest != nil || state.existingDraftText != nil
                guard !hasExistingDraft || state.existingDraftDigest != nil else {
                    return nil
                }
                let binding = self.draftBinding(accountID: context.accountID, peerID: peerID, threadID: threadID, replyTo: replyTo, existingDraftDigest: state.existingDraftDigest, existingDraftText: state.existingDraftText)
                var consequences = "Черновик будет записан в поле ввода Telegram для «\(chat.info.title)» и может синхронизироваться с сервером Telegram. Сообщение не отправляется; предпросмотр Ray — отдельная карточка, а не черновик Telegram. Аккаунт: \(context.accountID.rawValue)."
                if hasExistingDraft {
                    let existing = state.existingDraftText ?? ""
                    if existing.isEmpty {
                        consequences = "ВНИМАНИЕ: в поле ввода уже есть черновик (ответ или вложение). Существующий черновик будет заменён: «\(existing)». " + consequences
                    } else {
                        consequences = "ВНИМАНИЕ: будет заменён существующий черновик: «\(existing)». " + consequences
                    }
                    if !replaceExisting {
                        consequences += " Без явного replace_existing=true запись будет отклонена."
                    }
                }
                return self.makePreview(
                    accountID: context.accountID,
                    chat: chat,
                    threadID: threadID,
                    replyTo: replyTo,
                    replyMessage: replyMessage,
                    fullText: text,
                    consequences: consequences,
                    targetBinding: binding,
                    sourceDescription: nil,
                    isEditable: true,
                    isRepeatWarning: false,
                    snapshot: context.clientContext
                )
            }

        case let .send(peerID, threadID, text):
            return await self.previewSend(tool: self.definition.name, peerID: peerID, threadID: threadID, replyTo: nil, text: text, scheduleAt: nil, context: context)

        case let .reply(peerID, threadID, replyTo, text):
            return await self.previewSend(tool: self.definition.name, peerID: peerID, threadID: threadID, replyTo: replyTo, text: text, scheduleAt: nil, context: context)

        case let .schedule(peerID, threadID, replyTo, text, scheduleAt):
            return await self.previewSend(tool: self.definition.name, peerID: peerID, threadID: threadID, replyTo: replyTo, text: text, scheduleAt: scheduleAt, context: context)

        case let .openMessage(ref):
            switch await self.resolveChat(peerID: ref.peerID, threadID: ref.threadID, context: context, requireWrite: false) {
            case .failure:
                return nil
            case let .success(chat):
                let message: RayTelegramMessage
                switch await RGRayActionChecks.resolveMessage(reader: self.reader, ref: ref, chat: chat, requireOwn: false) {
                case .failure:
                    return nil
                case let .success(value):
                    message = value
                }
                let binding = RGRayActionBinding.make(effectKind: self.definition.name, accountID: context.accountID, peerID: ref.peerID, threadID: ref.threadID, replyTo: nil, targets: [ref])
                let source = "\(RGRayActionFormatting.authorName(message)) — сообщение \(ref.modelReference): \(message.displayText)"
                let threadSuffix = ref.threadID.map { ", тема \($0)" } ?? ""
                let consequences = "Откроется сообщение \(ref.modelReference) в чате «\(chat.info.title)»\(threadSuffix). Сообщения не отправляются, черновик не изменяется. Действие изменит текущий экран приложения. Аккаунт: \(context.accountID.rawValue)."
                return self.makePreview(
                    accountID: context.accountID,
                    chat: chat,
                    threadID: ref.threadID,
                    replyTo: nil,
                    replyMessage: nil,
                    fullText: nil,
                    consequences: consequences,
                    targetBinding: binding,
                    sourceDescription: source,
                    isEditable: false,
                    isRepeatWarning: false,
                    snapshot: context.clientContext
                )
            }

        case let .openChat(peerID, threadID):
            switch await self.resolveChat(peerID: peerID, threadID: threadID, context: context, requireWrite: false) {
            case .failure:
                return nil
            case let .success(chat):
                let binding = RGRayActionBinding.make(effectKind: self.definition.name, accountID: context.accountID, peerID: peerID, threadID: threadID, replyTo: nil)
                let threadSuffix = threadID.map { ", тема \($0)" } ?? ""
                let consequences = "Откроется чат «\(chat.info.title)»\(threadSuffix) в приложении. Сообщения не отправляются, черновик не изменяется. Действие изменит текущий экран приложения. Аккаунт: \(context.accountID.rawValue)."
                return self.makePreview(
                    accountID: context.accountID,
                    chat: chat,
                    threadID: threadID,
                    replyTo: nil,
                    replyMessage: nil,
                    fullText: nil,
                    consequences: consequences,
                    targetBinding: binding,
                    sourceDescription: nil,
                    isEditable: false,
                    isRepeatWarning: false,
                    snapshot: context.clientContext
                )
            }

        case let .react(ref, reaction):
            switch await self.resolveChat(peerID: ref.peerID, threadID: ref.threadID, context: context, requireWrite: false) {
            case .failure:
                return nil
            case let .success(chat):
                let message: RayTelegramMessage
                switch await RGRayActionChecks.resolveMessage(reader: self.reader, ref: ref, chat: chat, requireOwn: false) {
                case .failure:
                    return nil
                case let .success(value):
                    message = value
                }
                let binding = RGRayActionBinding.make(effectKind: self.definition.name, accountID: context.accountID, peerID: ref.peerID, threadID: ref.threadID, replyTo: nil, targets: [ref], extras: [("reaction", reaction)])
                let consequences = "На сообщение \(ref.modelReference) будет установлена реакция «\(reaction)» от вашего имени. Реакция видна участникам чата «\(chat.info.title)». Аккаунт: \(context.accountID.rawValue)."
                let source = "\(RGRayActionFormatting.authorName(message)) — сообщение \(ref.modelReference): \(message.displayText)"
                return self.makePreview(
                    accountID: context.accountID,
                    chat: chat,
                    threadID: ref.threadID,
                    replyTo: nil,
                    replyMessage: nil,
                    fullText: nil,
                    consequences: consequences,
                    targetBinding: binding,
                    sourceDescription: source,
                    isEditable: false,
                    isRepeatWarning: false,
                    snapshot: context.clientContext
                )
            }

        case let .edit(ref, text):
            switch await self.resolveChat(peerID: ref.peerID, threadID: ref.threadID, context: context, requireWrite: true) {
            case .failure:
                return nil
            case let .success(chat):
                let message: RayTelegramMessage
                switch await RGRayActionChecks.resolveMessage(reader: self.reader, ref: ref, chat: chat, requireOwn: true) {
                case .failure:
                    return nil
                case let .success(value):
                    message = value
                }
                let binding = RGRayActionBinding.make(effectKind: self.definition.name, accountID: context.accountID, peerID: ref.peerID, threadID: ref.threadID, replyTo: nil, targets: [ref])
                let consequences = "Текст вашего сообщения \(ref.modelReference) будет изменён для всех участников чата «\(chat.info.title)». Прежний текст: «\(message.displayText)». Аккаунт: \(context.accountID.rawValue)."
                let source = "\(RGRayActionFormatting.authorName(message)) — сообщение \(ref.modelReference): \(RGRayActionFormatting.excerpt(message.displayText))"
                return self.makePreview(
                    accountID: context.accountID,
                    chat: chat,
                    threadID: ref.threadID,
                    replyTo: nil,
                    replyMessage: nil,
                    fullText: text,
                    consequences: consequences,
                    targetBinding: binding,
                    sourceDescription: source,
                    isEditable: true,
                    isRepeatWarning: false,
                    snapshot: context.clientContext
                )
            }

        case let .forward(source, peerID, threadID):
            switch await self.resolveChat(peerID: source.peerID, threadID: source.threadID, context: context, requireWrite: false) {
            case .failure:
                return nil
            case let .success(sourceChat):
                let message: RayTelegramMessage
                switch await RGRayActionChecks.resolveMessage(reader: self.reader, ref: source, chat: sourceChat, requireOwn: false) {
                case .failure:
                    return nil
                case let .success(value):
                    message = value
                }
                switch await self.resolveChat(peerID: peerID, threadID: threadID, context: context, requireWrite: true) {
                case .failure:
                    return nil
                case let .success(destinationChat):
                    let binding = RGRayActionBinding.make(effectKind: self.definition.name, accountID: context.accountID, peerID: peerID, threadID: threadID, replyTo: nil, extras: [("source", source.modelReference)])
                    let consequences = "Сообщение \(source.modelReference) (\(RGRayActionFormatting.authorName(message))) будет переслано в «\(destinationChat.info.title)»\(threadID.map { ", тема \($0)" } ?? ""). Получатели увидят пересылку и её отправителя. Аккаунт: \(context.accountID.rawValue)."
                    let sourceDescription = "Исходное сообщение \(RGRayActionFormatting.authorName(message)) — \(source.modelReference): \(message.displayText)"
                    return self.makePreview(
                        accountID: context.accountID,
                        chat: destinationChat,
                        threadID: threadID,
                        replyTo: nil,
                        replyMessage: nil,
                        fullText: message.displayText,
                        consequences: consequences,
                        targetBinding: binding,
                        sourceDescription: sourceDescription,
                        isEditable: false,
                        isRepeatWarning: false,
                        snapshot: context.clientContext
                    )
                }
            }

        case let .delete(refs):
            guard let first = refs.first else {
                return nil
            }
            switch await self.resolveChat(peerID: first.peerID, threadID: first.threadID, context: context, requireWrite: false) {
            case .failure:
                return nil
            case let .success(chat):
                var descriptions: [String] = []
                for ref in refs {
                    switch await RGRayActionChecks.resolveMessage(reader: self.reader, ref: ref, chat: chat, requireOwn: true) {
                    case .failure:
                        return nil
                    case let .success(message):
                        descriptions.append("\(ref.modelReference) — \(RGRayActionFormatting.authorName(message)): \(message.displayText)")
                    }
                }
                let binding = RGRayActionBinding.make(effectKind: self.definition.name, accountID: context.accountID, peerID: first.peerID, threadID: first.threadID, replyTo: nil, targets: refs)
                let consequences = "Будут удалены ваши сообщения (\(refs.count) шт.) в чате «\(chat.info.title)»\(first.threadID.map { ", тема \($0)" } ?? "") для всех участников (в Избранном — только локально). Восстановление невозможно. Аккаунт: \(context.accountID.rawValue)."
                return self.makePreview(
                    accountID: context.accountID,
                    chat: chat,
                    threadID: first.threadID,
                    replyTo: nil,
                    replyMessage: nil,
                    fullText: nil,
                    consequences: consequences,
                    targetBinding: binding,
                    sourceDescription: descriptions.joined(separator: "\n"),
                    isEditable: false,
                    isRepeatWarning: false,
                    snapshot: context.clientContext
                )
            }

        case let .archive(peerID, archived):
            switch await self.resolveChat(peerID: peerID, threadID: nil, context: context, requireWrite: false) {
            case .failure:
                return nil
            case let .success(chat):
                let binding = RGRayActionBinding.make(effectKind: self.definition.name, accountID: context.accountID, peerID: peerID, threadID: nil, replyTo: nil)
                let actionText = archived ? "будет перемещён в архив" : "будет возвращён из архива в основной список"
                let consequences = "Чат «\(chat.info.title)» \(actionText). Это изменит список чатов и папки. Аккаунт: \(context.accountID.rawValue)."
                return self.makePreview(
                    accountID: context.accountID,
                    chat: chat,
                    threadID: nil,
                    replyTo: nil,
                    replyMessage: nil,
                    fullText: nil,
                    consequences: consequences,
                    targetBinding: binding,
                    sourceDescription: nil,
                    isEditable: false,
                    isRepeatWarning: false,
                    snapshot: context.clientContext
                )
            }

        case let .pin(ref, pinned):
            switch await self.resolveChat(peerID: ref.peerID, threadID: ref.threadID, context: context, requireWrite: false) {
            case .failure:
                return nil
            case let .success(chat):
                let message: RayTelegramMessage
                switch await RGRayActionChecks.resolveMessage(reader: self.reader, ref: ref, chat: chat, requireOwn: false) {
                case .failure:
                    return nil
                case let .success(value):
                    message = value
                }
                let binding = RGRayActionBinding.make(effectKind: self.definition.name, accountID: context.accountID, peerID: ref.peerID, threadID: ref.threadID, replyTo: nil, targets: [ref])
                let actionText = pinned ? "будет закреплено" : "будет откреплено"
                let consequences = "Сообщение \(ref.modelReference) \(actionText) в чате «\(chat.info.title)»\(ref.threadID.map { ", тема \($0)" } ?? ""). Участники увидят закреплённое сообщение, если у аккаунта есть право закрепления. Аккаунт: \(context.accountID.rawValue)."
                let source = "\(RGRayActionFormatting.authorName(message)) — сообщение \(ref.modelReference): \(message.displayText)"
                return self.makePreview(
                    accountID: context.accountID,
                    chat: chat,
                    threadID: ref.threadID,
                    replyTo: nil,
                    replyMessage: nil,
                    fullText: nil,
                    consequences: consequences,
                    targetBinding: binding,
                    sourceDescription: source,
                    isEditable: false,
                    isRepeatWarning: false,
                    snapshot: context.clientContext
                )
            }

        case let .mute(peerID, threadID, muted):
            switch await self.resolveChat(peerID: peerID, threadID: threadID, context: context, requireWrite: false) {
            case .failure:
                return nil
            case let .success(chat):
                let binding = RGRayActionBinding.make(effectKind: self.definition.name, accountID: context.accountID, peerID: peerID, threadID: threadID, replyTo: nil)
                let scopeText = threadID.map { "темы \($0)" } ?? "чата"
                let actionText = muted ? "будут отключены" : "будут включены"
                let consequences = "Уведомления \(scopeText) «\(chat.info.title)» \(actionText). Это изменит настройки уведомлений аккаунта. Аккаунт: \(context.accountID.rawValue)."
                return self.makePreview(
                    accountID: context.accountID,
                    chat: chat,
                    threadID: threadID,
                    replyTo: nil,
                    replyMessage: nil,
                    fullText: nil,
                    consequences: consequences,
                    targetBinding: binding,
                    sourceDescription: nil,
                    isEditable: false,
                    isRepeatWarning: false,
                    snapshot: context.clientContext
                )
            }
        }
    }

    private func chatTypeDescription(_ type: RayTelegramChatType) -> String {
        switch type {
        case .privateChat:
            return "личный чат"
        case .bot:
            return "бот"
        case .group:
            return "группа"
        case .supergroup:
            return "супергруппа"
        case .channel:
            return "канал"
        case .savedMessages:
            return "Избранное"
        case .secretChat:
            return "секретный чат"
        case .unknown:
            return "неизвестный чат"
        }
    }

    private func previewSend(tool: String, peerID: Int64, threadID: Int64?, replyTo: RayTelegramMessageRef?, text: String, scheduleAt: Int64?, context: RayToolExecutionContext) async -> RayToolPreview? {
        if let scheduleAt {
            let now = Int64(context.now.timeIntervalSince1970)
            guard scheduleAt > now, scheduleAt <= Int64(Int32.max) else {
                return nil
            }
        }
        switch await self.resolveChat(peerID: peerID, threadID: threadID, context: context, requireWrite: true) {
        case .failure:
            return nil
        case let .success(chat):
            let replyMessage: RayTelegramMessage?
            switch await RGRayActionChecks.resolveReply(reader: self.reader, reply: replyTo, chat: chat) {
            case .failure:
                return nil
            case let .success(message):
                replyMessage = message
            }
            if Task.isCancelled {
                return nil
            }
            var extras: [(String, String)] = []
            if let scheduleAt {
                extras.append(("scheduleAt", String(scheduleAt)))
            }
            let binding = RGRayActionBinding.make(effectKind: tool, accountID: context.accountID, peerID: peerID, threadID: threadID, replyTo: replyTo, extras: extras)
            let repeatWarning = await RGRayActionFormatting.repeatWarning(reader: self.reader, chat: RayTelegramChatRef(accountID: context.accountID, peerID: peerID, threadID: threadID), threadID: threadID, text: text)
            guard !Task.isCancelled else {
                return nil
            }
            let isPrivateChat = chat.info.type == .privateChat || chat.info.type == .bot
            let targetLabel: String
            if isPrivateChat {
                targetLabel = "личный чат «\(chat.info.title)» (peer \(chat.peerID))"
            } else {
                targetLabel = "«\(chat.info.title)»"
            }
            let threadSuffix = threadID.map { ", тема \($0)" } ?? ""
            var consequences: String
            if let scheduleAt {
                let date = Date(timeIntervalSince1970: TimeInterval(scheduleAt))
                let formatted = RGRayActionFormatting.date(date, context: context)
                consequences = "Сообщение будет запланировано в \(targetLabel)\(threadSuffix) на \(formatted) (\(scheduleAt)). Telegram отправит его автоматически в указанное время; это изменит чат. Аккаунт: \(context.accountID.rawValue)."
            } else if let replyTo {
                consequences = "Будет отправлен ответ в \(targetLabel)\(threadSuffix) на сообщение \(replyTo.modelReference) (\(RGRayActionFormatting.authorName(replyMessage))). Это изменит чат у других участников. Доставка не гарантируется локальным id. Аккаунт: \(context.accountID.rawValue)."
            } else {
                consequences = "Будет отправлено сообщение в \(targetLabel)\(threadSuffix). Это изменит чат у других участников. Доставка не гарантируется локальным id. Аккаунт: \(context.accountID.rawValue)."
            }
            if repeatWarning {
                consequences += " ВНИМАНИЕ: повторная отправка того же текста."
            }
            let sourceDescription: String?
            if let replyTo {
                sourceDescription = RGRayActionFormatting.replyDescription(ref: replyTo, message: replyMessage)
            } else {
                sourceDescription = nil
            }
            return self.makePreview(
                accountID: context.accountID,
                chat: chat,
                threadID: threadID,
                replyTo: replyTo,
                replyMessage: replyMessage,
                fullText: text,
                consequences: consequences,
                targetBinding: binding,
                sourceDescription: sourceDescription,
                isEditable: true,
                isRepeatWarning: repeatWarning,
                snapshot: context.clientContext
            )
        }
    }

    // MARK: Shared helpers

    private func draftBinding(accountID: RayAccountID, peerID: Int64, threadID: Int64?, replyTo: RayTelegramMessageRef?, existingDraftDigest: String?, existingDraftText: String? = nil) -> String {
        let draftVersion: String
        if let existingDraftDigest {
            draftVersion = existingDraftDigest
        } else if existingDraftText != nil {
            draftVersion = "unversioned"
        } else {
            draftVersion = "none"
        }
        return RGRayActionBinding.make(
            effectKind: self.definition.name,
            accountID: accountID,
            peerID: peerID,
            threadID: threadID,
            replyTo: replyTo,
            draftVersion: draftVersion
        )
    }

    private func resolveChat(peerID: Int64, threadID: Int64?, context: RayToolExecutionContext, requireWrite: Bool) async -> Result<RGRayResolvedChat, RayTelegramError> {
        guard let snapshot = context.clientContext else {
            return .failure(.forbidden("missing trusted client context"))
        }
        let result = await RGRayActionChecks.resolveChat(
            reader: self.reader,
            accountID: context.accountID,
            peerID: peerID,
            threadID: threadID,
            policy: context.accessPolicy,
            snapshot: snapshot,
            requireWrite: requireWrite
        )
        if Task.isCancelled {
            return .failure(.cancelled)
        }
        return result
    }

    private func makePreview(accountID: RayAccountID, chat: RGRayResolvedChat, threadID: Int64?, replyTo: RayTelegramMessageRef?, replyMessage: RayTelegramMessage?, fullText: String?, consequences: String, targetBinding: String, sourceDescription: String?, isEditable: Bool, isRepeatWarning: Bool, snapshot: RayClientContextSnapshot?, recipientNameOverride: String? = nil) -> RayToolPreview {
        let recipientName = recipientNameOverride ?? chat.info.title
        var recipientParts: [String] = ["\(chat.info.title) [\(self.chatTypeDescription(chat.info.type)), peer \(chat.peerID)]"]
        if let threadID {
            recipientParts.append("тема \(threadID)")
        }
        if let replyTo {
            recipientParts.append("reply to \(RGRayActionFormatting.authorName(replyMessage)) (\(replyTo.modelReference))")
        }
        let threadTitle = threadID.map { "Тема \($0)" }
        return RayToolPreview(
            accountID: accountID.rawValue,
            recipientName: recipientName,
            recipientDescription: recipientParts.joined(separator: " · "),
            chatTitle: chat.info.title,
            threadTitle: threadTitle,
            replyToDescription: replyTo.map { RGRayActionFormatting.replyDescription(ref: $0, message: replyMessage) },
            fullText: fullText,
            consequences: consequences,
            targetBinding: targetBinding,
            sourceDescription: sourceDescription,
            isEditable: isEditable,
            isRepeatWarning: isRepeatWarning
        )
    }
}

// MARK: - Local-only preview reply tool

struct RGRayPreviewReplyTool: RayTool {
    let definition = RayToolDefinition(
        name: RGRayActionToolName.previewReply,
        description: "Build a local preview of a reply without writing a Telegram draft or sending anything. Shows the target chat, thread, reply author and full text. Read-only and does not require mutating actions.",
        parameters: RayToolSchema(parameters: [RGRayActionDefinitions.peerID, RGRayActionDefinitions.threadID, RGRayActionDefinitions.replyTo, RGRayActionDefinitions.text]),
        access: .owner,
        category: "telegram",
        effectClass: .localRead,
        confirmationPolicy: .none,
        timeoutMilliseconds: 10_000,
        outputLimit: 8_000,
        consequences: "Только локальный предпросмотр; черновик не записывается, сообщение не отправляется."
    )
    let actions: RayTelegramActing
    let reader: RayTelegramReading

    init(actions: RayTelegramActing, reader: RayTelegramReading) {
        self.actions = actions
        self.reader = reader
    }

    func execute(arguments: RayJSONValue, context: RayToolExecutionContext) async -> RayToolResult {
        let tool = self.definition.name
        if let denial = RGRayActionAuthorization.denial(tool: tool, context: context, actionsAccountID: self.actions.accountID, readerAccountID: self.reader.accountID, requiresMutation: false) {
            return RGRayActionResult.denied(tool: tool, message: denial)
        }
        switch self.definition.parameters.validate(arguments) {
        case let .failure(error):
            return RGRayActionResult.validationFailure(tool: tool, message: error.localizedDescription)
        case .success:
            break
        }
        if Task.isCancelled {
            return RGRayActionResult.failure(tool: tool, status: .interrupted, message: "cancelled before the preview")
        }
        let object: [String: RayJSONValue]
        do {
            object = try RGRayActionParsing.object(arguments)
        } catch let failure as RGRayActionValidationFailure {
            return RGRayActionResult.validationFailure(tool: tool, message: failure.message)
        } catch {
            return RGRayActionResult.validationFailure(tool: tool, message: "invalid arguments")
        }
        do {
            let peerID = try RGRayActionParsing.peerID(object)
            let threadID = try RGRayActionParsing.threadID(object)
            let replyTo: RayTelegramMessageRef?
            if let raw = try RGRayActionParsing.optionalString(object, "reply_to") {
                replyTo = try RGRayActionParsing.modelReference(raw, accountID: context.accountID)
            } else {
                replyTo = nil
            }
            if let replyTo, let denial = RGRayActionPolicy.replyThreadDenial(reply: replyTo, peerID: peerID, threadID: threadID) {
                return RGRayActionResult.validationFailure(tool: tool, message: denial)
            }
            let text = try RGRayActionParsing.text(object)
            guard let snapshot = context.clientContext else {
                return RGRayActionResult.denied(tool: tool, message: "missing trusted client context")
            }
            let chatResult = await RGRayActionChecks.resolveChat(reader: self.reader, accountID: context.accountID, peerID: peerID, threadID: threadID, policy: context.accessPolicy, snapshot: snapshot, requireWrite: false)
            let chat: RGRayResolvedChat
            switch chatResult {
            case let .failure(error):
                return RGRayActionResult.failure(tool: tool, error: error)
            case let .success(value):
                chat = value
            }
            if Task.isCancelled {
                return RGRayActionResult.failure(tool: tool, status: .interrupted, message: "cancelled before the preview")
            }
            let replyResult = await RGRayActionChecks.resolveReply(reader: self.reader, reply: replyTo, chat: chat)
            let replyMessage: RayTelegramMessage?
            switch replyResult {
            case let .failure(error):
                return RGRayActionResult.failure(tool: tool, error: error)
            case let .success(message):
                replyMessage = message
            }
            if Task.isCancelled {
                return RGRayActionResult.failure(tool: tool, status: .interrupted, message: "cancelled before the preview")
            }
            let repeatWarning = await RGRayActionFormatting.repeatWarning(reader: self.reader, chat: RayTelegramChatRef(accountID: context.accountID, peerID: peerID, threadID: threadID), threadID: threadID, text: text)
            if Task.isCancelled {
                return RGRayActionResult.failure(tool: tool, status: .interrupted, message: "cancelled before the preview")
            }
            let recipientName = chat.info.title
            let typeDescription: String
            switch chat.info.type {
            case .privateChat: typeDescription = "личный чат"
            case .bot: typeDescription = "бот"
            case .group: typeDescription = "группа"
            case .supergroup: typeDescription = "супергруппа"
            case .channel: typeDescription = "канал"
            case .savedMessages: typeDescription = "Избранное"
            case .secretChat: typeDescription = "секретный чат"
            case .unknown: typeDescription = "неизвестный чат"
            }
            var recipientParts: [String] = ["\(chat.info.title) [\(typeDescription), peer \(chat.peerID)]"]
            if let threadID {
                recipientParts.append("тема \(threadID)")
            }
            if let replyTo {
                recipientParts.append("reply to \(RGRayActionFormatting.authorName(replyMessage)) (\(replyTo.modelReference))")
            }
            let binding = RGRayActionBinding.make(effectKind: tool, accountID: context.accountID, peerID: peerID, threadID: threadID, replyTo: replyTo)
            let consequences = "Только локальный предпросмотр. Черновик в Telegram не записан, синхронизация с Telegram не выполнялась, сообщение не отправлено. Аккаунт: \(context.accountID.rawValue)."
            var output: [String: RayJSONValue] = [
                "ok": .bool(true),
                "localPreviewOnly": .bool(true),
                "draftWritten": .bool(false),
                "accountID": .string(context.accountID.rawValue),
                "peerID": .string(String(peerID)),
                "recipientName": .string(recipientName),
                "recipientDescription": .string(recipientParts.joined(separator: " · ")),
                "chatTitle": .string(chat.info.title),
                "fullText": .string(text),
                "consequences": .string(consequences),
                "targetBinding": .string(binding),
                "isRepeatWarning": .bool(repeatWarning)
            ]
            if let threadID {
                output["threadID"] = .string(String(threadID))
                output["threadTitle"] = .string("Тема \(threadID)")
            }
            if let replyTo {
                output["replyTo"] = .string(replyTo.modelReference)
                output["replyAuthor"] = .string(RGRayActionFormatting.authorName(replyMessage))
                output["replyDescription"] = .string(RGRayActionFormatting.replyDescription(ref: replyTo, message: replyMessage))
                output["link"] = .string(RGRayActionLink.modelLink(for: replyTo))
            }
            if repeatWarning {
                output["note"] = .string("Обнаружена предыдущая отправка того же текста; это предупреждение о повторной отправке.")
            }
            return RGRayActionResult.make(tool: tool, status: .ok, output: .object(output))
        } catch let failure as RGRayActionValidationFailure {
            return RGRayActionResult.validationFailure(tool: tool, message: failure.message)
        } catch {
            return RGRayActionResult.validationFailure(tool: tool, message: "invalid arguments")
        }
    }
}
