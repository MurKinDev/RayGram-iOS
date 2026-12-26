import Foundation
import XCTest
import RayContracts

// Host tests of the action tools and their pure support code. Every acting/reading call is counted
// by a mock; no Telegram, account, Postbox or UI is created. The suite covers safe local preview,
// draft/card binding, stale draft and target substitution denial, queued/sent/failed/unknown
// delivery mapping, cancellation, navigation, policy/protection gates and the second-queue tools.

final class RecordingTelegramActions: RayTelegramActing, @unchecked Sendable {
    static let allCapabilities = RayTelegramCapabilities(
        canDraft: true,
        canReact: true,
        canSchedule: true,
        canEdit: true,
        canForward: true,
        canDelete: true,
        canArchive: true,
        canPin: true,
        canMute: true
    )

    let accountID: RayAccountID
    let capabilities: RayTelegramCapabilities

    var calls: [String] = []
    var cancelInMethods = Set<String>()

    var draftPreviewFailure: RayTelegramError?
    var existingDraftText: String?
    var existingDraftDigest: String?
    var writeDraftResult: Result<RayTelegramDraftResult, RayTelegramError> = .success(RayTelegramDraftResult(written: true, conflict: false, existingDraftDigest: nil, note: nil))
    var sendMessageResult: Result<RayTelegramSendResult, RayTelegramError> = .success(RayTelegramSendResult(localMessageIDs: ["local-1"], status: .queued, note: nil))
    var scheduleMessageResult: Result<RayTelegramSendResult, RayTelegramError> = .success(RayTelegramSendResult(localMessageIDs: ["scheduled-1"], status: .queued, note: nil))
    var deliveryStatusValue: RayTelegramDeliveryStatus = .unknown
    var openMessageResult: Result<Void, RayTelegramError> = .success(())
    var openChatResult: Result<Void, RayTelegramError> = .success(())
    var reactionResult: Result<Void, RayTelegramError> = .success(())
    var editResult: Result<Void, RayTelegramError> = .success(())
    var forwardResult: Result<Void, RayTelegramError> = .success(())
    var deleteResult: Result<Void, RayTelegramError> = .success(())
    var archiveResult: Result<Void, RayTelegramError> = .success(())
    var pinResult: Result<Void, RayTelegramError> = .success(())
    var muteResult: Result<Void, RayTelegramError> = .success(())

    var draftPreviewRequests: [RayTelegramDraftRequest] = []
    var writeDraftRequests: [RayTelegramDraftRequest] = []
    var sendRequests: [RayTelegramSendRequest] = []
    var scheduleRequests: [RayTelegramSendRequest] = []
    var openMessageRequests: [RayTelegramMessageRef] = []
    var openChatRequests: [RayTelegramChatRef] = []
    var reactionRequests: [RayTelegramReactionRequest] = []
    var editRequests: [RayTelegramEditRequest] = []
    var forwardRequests: [RayTelegramForwardRequest] = []
    var deleteRequests: [RayTelegramDeleteRequest] = []
    var archiveRequests: [RayTelegramChatStateRequest] = []
    var pinRequests: [RayTelegramPinRequest] = []
    var muteRequests: [RayTelegramChatStateRequest] = []

    init(accountID: RayAccountID = RayAccountID("42"), capabilities: RayTelegramCapabilities = RecordingTelegramActions.allCapabilities) {
        self.accountID = accountID
        self.capabilities = capabilities
    }

    private func record(_ name: String) {
        self.calls.append(name)
        if self.cancelInMethods.contains(name) {
            withUnsafeCurrentTask { task in
                task?.cancel()
            }
        }
    }

    func count(_ name: String) -> Int {
        return self.calls.filter { $0 == name }.count
    }

    func draftPreview(_ request: RayTelegramDraftRequest) async -> Result<RayTelegramDraftPreview, RayTelegramError> {
        self.record("draftPreview")
        self.draftPreviewRequests.append(request)
        if let failure = self.draftPreviewFailure {
            return .failure(failure)
        }
        return .success(RayTelegramDraftPreview(
            chat: request.chat,
            recipientName: nil,
            chatTitle: nil,
            threadTitle: nil,
            replyTo: request.replyTo,
            replyToDescription: nil,
            text: request.text,
            targetBinding: "",
            existingDraftText: self.existingDraftText,
            existingDraftDigest: self.existingDraftDigest
        ))
    }

    func writeDraft(_ request: RayTelegramDraftRequest) async -> Result<RayTelegramDraftResult, RayTelegramError> {
        self.record("writeDraft")
        self.writeDraftRequests.append(request)
        return self.writeDraftResult
    }

    func sendMessage(_ request: RayTelegramSendRequest) async -> Result<RayTelegramSendResult, RayTelegramError> {
        self.record("sendMessage")
        self.sendRequests.append(request)
        return self.sendMessageResult
    }

    func scheduleMessage(_ request: RayTelegramSendRequest) async -> Result<RayTelegramSendResult, RayTelegramError> {
        self.record("scheduleMessage")
        self.scheduleRequests.append(request)
        return self.scheduleMessageResult
    }

    func deliveryStatus(localMessageID: String) async -> RayTelegramDeliveryStatus {
        self.record("deliveryStatus")
        return self.deliveryStatusValue
    }

    func openMessage(_ ref: RayTelegramMessageRef) async -> Result<Void, RayTelegramError> {
        self.record("openMessage")
        self.openMessageRequests.append(ref)
        return self.openMessageResult
    }

    func openChat(_ chat: RayTelegramChatRef) async -> Result<Void, RayTelegramError> {
        self.record("openChat")
        self.openChatRequests.append(chat)
        return self.openChatResult
    }

    func setReaction(_ request: RayTelegramReactionRequest) async -> Result<Void, RayTelegramError> {
        self.record("setReaction")
        self.reactionRequests.append(request)
        return self.reactionResult
    }

    func editMessage(_ request: RayTelegramEditRequest) async -> Result<Void, RayTelegramError> {
        self.record("editMessage")
        self.editRequests.append(request)
        return self.editResult
    }

    func forwardMessage(_ request: RayTelegramForwardRequest) async -> Result<Void, RayTelegramError> {
        self.record("forwardMessage")
        self.forwardRequests.append(request)
        return self.forwardResult
    }

    func deleteMessages(_ request: RayTelegramDeleteRequest) async -> Result<Void, RayTelegramError> {
        self.record("deleteMessages")
        self.deleteRequests.append(request)
        return self.deleteResult
    }

    func setArchived(_ request: RayTelegramChatStateRequest) async -> Result<Void, RayTelegramError> {
        self.record("setArchived")
        self.archiveRequests.append(request)
        return self.archiveResult
    }

    func setPinned(_ request: RayTelegramPinRequest) async -> Result<Void, RayTelegramError> {
        self.record("setPinned")
        self.pinRequests.append(request)
        return self.pinResult
    }

    func setMuted(_ request: RayTelegramChatStateRequest) async -> Result<Void, RayTelegramError> {
        self.record("setMuted")
        self.muteRequests.append(request)
        return self.muteResult
    }
}

final class RecordingTelegramReader: RayTelegramReading, @unchecked Sendable {
    let accountID: RayAccountID

    var calls: [String] = []
    var cancelInMethods = Set<String>()

    var chatInfoResults: [Int64: Result<RayTelegramChatInfo, RayTelegramError>] = [:]
    var protectionResults: [Int64: RayTelegramChatProtection] = [:]
    var messages: [RayTelegramMessageRef: RayTelegramMessage] = [:]
    var myRecentResult: Result<[RayTelegramMessage], RayTelegramError> = .success([])

    var readRequests: [[RayTelegramMessageRef]] = []
    var myRecentRequests: [(chat: RayTelegramChatRef, threadID: Int64?, limit: Int)] = []

    init(accountID: RayAccountID = RayAccountID("42")) {
        self.accountID = accountID
    }

    private func record(_ name: String) {
        self.calls.append(name)
        if self.cancelInMethods.contains(name) {
            withUnsafeCurrentTask { task in
                task?.cancel()
            }
        }
    }

    func count(_ name: String) -> Int {
        return self.calls.filter { $0 == name }.count
    }

    func currentChat() async -> RayTelegramCurrentChat? {
        self.record("currentChat")
        return nil
    }

    func selectedMessages() async -> RayTelegramSelection {
        self.record("selectedMessages")
        return RayTelegramSelection(currentChat: nil, currentThreadID: nil, selectedMessages: [], draftText: nil, draftDigest: nil)
    }

    func chatInfo(_ chat: RayTelegramChatRef) async -> Result<RayTelegramChatInfo, RayTelegramError> {
        self.record("chatInfo")
        return self.chatInfoResults[chat.peerID] ?? .failure(.notFound)
    }

    func protection(of chat: RayTelegramChatRef) async -> RayTelegramChatProtection {
        self.record("protection")
        return self.protectionResults[chat.peerID] ?? .open
    }

    func readMessages(_ refs: [RayTelegramMessageRef]) async -> [RayTelegramMessageRead] {
        self.record("readMessages")
        self.readRequests.append(refs)
        return refs.map { ref in
            if let message = self.messages[ref] {
                return RayTelegramMessageRead(ref: ref, message: message, status: "ok", note: nil)
            }
            return RayTelegramMessageRead(ref: ref, message: nil, status: "notFound", note: nil)
        }
    }

    func chatHistory(_ request: RayTelegramHistoryRequest) async -> Result<RayTelegramHistoryPage, RayTelegramError> {
        self.record("chatHistory")
        return .failure(.unavailable)
    }

    func searchMessages(_ request: RayTelegramSearchRequest) async -> Result<RayTelegramSearchResponse, RayTelegramError> {
        self.record("searchMessages")
        return .failure(.unavailable)
    }

    func messageContext(for ref: RayTelegramMessageRef, before: Int, after: Int) async -> Result<RayTelegramMessageContext, RayTelegramError> {
        self.record("messageContext")
        return .failure(.unavailable)
    }

    func listChats(limit: Int, offset: Int) async -> Result<RayTelegramChatListPage, RayTelegramError> {
        self.record("listChats")
        return .failure(.unavailable)
    }

    func searchChats(query: String, limit: Int) async -> Result<[RayTelegramChatInfo], RayTelegramError> {
        self.record("searchChats")
        return .failure(.unavailable)
    }

    func unreadMessages(chats: [RayTelegramChatRef]?, limit: Int) async -> Result<RayTelegramHistoryPage, RayTelegramError> {
        self.record("unreadMessages")
        return .failure(.unavailable)
    }

    func myRecentMessages(chat: RayTelegramChatRef, threadID: Int64?, limit: Int) async -> Result<[RayTelegramMessage], RayTelegramError> {
        self.record("myRecentMessages")
        self.myRecentRequests.append((chat: chat, threadID: threadID, limit: limit))
        return self.myRecentResult
    }

    func members(of chat: RayTelegramChatRef, limit: Int) async -> Result<[RayTelegramMember], RayTelegramError> {
        self.record("members")
        return .failure(.unavailable)
    }
}

final class RGRayActionToolsTests: XCTestCase {
    private let accountID = RayAccountID("42")
    private let fixedNow = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: - Fixtures and helpers

    private func ref(peerID: Int64 = 100, messageID: Int32 = 101, threadID: Int64? = 42, namespace: Int32 = 0, accountID: RayAccountID? = nil) -> RayTelegramMessageRef {
        return RayTelegramMessageRef(accountID: accountID ?? self.accountID, peerID: peerID, namespace: namespace, messageID: messageID, threadID: threadID)
    }

    private func chatInfo(
        peerID: Int64 = 100,
        title: String = "Проект",
        type: RayTelegramChatType = .supergroup,
        isForum: Bool = true,
        canSendMessages: Bool = true,
        protection: RayTelegramChatProtection = .open,
        restrictions: [String] = [],
        isCurrent: Bool = true
    ) -> RayTelegramChatInfo {
        return RayTelegramChatInfo(
            peerID: peerID,
            type: type,
            title: title,
            username: nil,
            isForum: isForum,
            isMuted: false,
            isArchived: false,
            isPinned: false,
            participantsCount: 10,
            unreadCount: 0,
            canSendMessages: canSendMessages,
            canReadHistory: true,
            protection: protection,
            restrictions: restrictions,
            isCurrent: isCurrent
        )
    }

    private func textMessage(
        _ ref: RayTelegramMessageRef,
        authorName: String = "Саша",
        isOwn: Bool = false,
        text: String = "Привет",
        isPaid: Bool = false,
        hasProtectedContent: Bool = false,
        isService: Bool = false,
        isUnavailable: Bool = false,
        isDeleted: Bool = false,
        restrictions: [String] = []
    ) -> RayTelegramMessage {
        return RayTelegramMessage(
            ref: ref,
            authorID: isOwn ? 42 : 777,
            authorName: authorName,
            isOutgoing: isOwn,
            isOwn: isOwn,
            date: Date(timeIntervalSince1970: 1_700_000_000),
            editDate: nil,
            kind: isService ? .service : .text,
            text: text,
            caption: nil,
            mediaDescription: nil,
            replyTo: nil,
            forumTopicID: ref.threadID,
            isUnread: false,
            isUnavailable: isUnavailable,
            isDeleted: isDeleted,
            isService: isService,
            isAlbum: false,
            albumID: nil,
            hasProtectedContent: hasProtectedContent,
            isPaid: isPaid,
            restrictions: restrictions
        )
    }

    private func snapshot(accountID: RayAccountID? = nil) -> RayClientContextSnapshot {
        return RayClientContextSnapshot(
            accountID: accountID ?? self.accountID,
            capabilityGeneration: 1,
            currentChat: self.chatInfo(),
            currentThreadID: 42,
            selectedMessages: [],
            draftDigest: nil,
            capturedAt: self.fixedNow,
            accessRevision: 0
        )
    }

    private func policy(
        allowCurrentChat: Bool = true,
        allowedPeerIDs: Set<Int64> = [],
        allowMutatingActions: Bool = true,
        enabledTools: Set<String> = []
    ) -> RayAccessPolicy {
        return RayAccessPolicy(
            allowCurrentChat: allowCurrentChat,
            allowedPeerIDs: allowedPeerIDs,
            allowSearchOutsideCurrentChat: false,
            allowContextTransfer: false,
            allowMutatingActions: allowMutatingActions,
            allowStorage: false,
            enabledTools: enabledTools,
            maxContextWindow: nil,
            maxHistoryLimit: 50
        )
    }

    private func makeContext(
        toolName: String,
        contextSnapshot: RayClientContextSnapshot,
        contextPolicy: RayAccessPolicy,
        accountID: RayAccountID? = nil,
        authorizedTools: Set<String>? = nil,
        operationID: String = "op-real",
        approvedEffect: RayEffectKey? = nil
    ) -> RayToolExecutionContext {
        let authorization = RayAuthorization(
            allowedToolNames: authorizedTools ?? [toolName],
            allowedOrigins: [.owner],
            allowNetwork: true
        )
        return RayToolExecutionContext(
            accountID: accountID ?? self.accountID,
            sessionID: RaySessionID("session-1"),
            turnID: RayTurnID("turn-1"),
            operationID: RayOperationID(operationID),
            model: "test-model",
            messageCount: 0,
            iteration: 0,
            authorization: authorization,
            accessPolicy: contextPolicy,
            clientContext: contextSnapshot,
            approvedEffect: approvedEffect,
            now: self.fixedNow,
            timeZone: TimeZone(secondsFromGMT: 0)!,
            locale: Locale(identifier: "en_US")
        )
    }

    private func makeApproved(
        tool: RayTool,
        arguments: RayJSONValue,
        targetBinding: String,
        operationID: String = "op-real"
    ) -> RayEffectKey {
        let digest = (try? RayArgumentDigest.make(arguments)) ?? ""
        return RayEffectKey(
            operationID: RayOperationID(operationID),
            effectKind: tool.definition.name,
            targetBinding: targetBinding,
            argumentsDigest: digest
        )
    }

    private func toolMap(actions: RecordingTelegramActions, reader: RecordingTelegramReader) -> [String: RayTool] {
        var result: [String: RayTool] = [:]
        for tool in RGRayActionTools.make(actions: actions, reader: reader) {
            result[tool.definition.name] = tool
        }
        return result
    }

    private func defaultEnvironment(
        capabilities: RayTelegramCapabilities = RecordingTelegramActions.allCapabilities
    ) -> (actions: RecordingTelegramActions, reader: RecordingTelegramReader) {
        let actions = RecordingTelegramActions(capabilities: capabilities)
        let reader = RecordingTelegramReader()
        reader.chatInfoResults[100] = .success(self.chatInfo())
        let defaultRef = self.ref()
        reader.messages[defaultRef] = self.textMessage(defaultRef)
        return (actions, reader)
    }

    private func preview(
        _ tool: RayTool,
        arguments: RayJSONValue,
        context: RayToolExecutionContext
    ) async -> RayToolPreview? {
        guard let previewable = tool as? RayPreviewableTool else {
            XCTFail("tool \(tool.definition.name) is not previewable")
            return nil
        }
        return await previewable.preview(arguments: arguments, context: context)
    }

    private func outputObject(_ result: RayToolResult) -> [String: RayJSONValue] {
        guard let data = result.output.data(using: .utf8),
              let value = try? JSONDecoder().decode(RayJSONValue.self, from: data) else {
            return [:]
        }
        return value.objectValue ?? [:]
    }

    private func replyArguments(text: String = "Ответ по пятнице", replyTo: String = "100:0:101:42") -> RayJSONValue {
        return .object([
            "peer_id": .string("100"),
            "thread_id": .string("42"),
            "reply_to": .string(replyTo),
            "text": .string(text)
        ])
    }

    private func sendArguments(text: String = "Сообщение в чат") -> RayJSONValue {
        return .object([
            "peer_id": .string("100"),
            "thread_id": .string("42"),
            "text": .string(text)
        ])
    }

    // MARK: - Factory and contract shape

    func testFactoryIncludesAllSupportedToolsAndOmitsUnavailableCapabilities() {
        let environment = self.defaultEnvironment()
        let names = Set(RGRayActionTools.make(actions: environment.actions, reader: environment.reader).map { $0.definition.name })
        let expected: Set<String> = [
            "tg_preview_reply", "tg_write_draft", "tg_send", "tg_reply", "tg_open_message", "tg_open_chat",
            "tg_react", "tg_schedule", "tg_edit", "tg_forward", "tg_delete", "tg_archive", "tg_pin", "tg_mute"
        ]
        XCTAssertEqual(names, expected)

        let readOnlyEnvironment = self.defaultEnvironment(capabilities: .readOnly)
        let readOnlyTools = RGRayActionTools.make(actions: readOnlyEnvironment.actions, reader: readOnlyEnvironment.reader)
        let readOnlyNames = Set(readOnlyTools.map { $0.definition.name })
        XCTAssertEqual(readOnlyNames, Set(["tg_preview_reply", "tg_send", "tg_reply", "tg_open_message", "tg_open_chat"]))
        for omitted in ["tg_write_draft", "tg_react", "tg_schedule", "tg_edit", "tg_forward", "tg_delete", "tg_archive", "tg_pin", "tg_mute"] {
            XCTAssertFalse(readOnlyNames.contains(omitted))
        }

        let selectiveCapabilities = RayTelegramCapabilities(
            canDraft: false,
            canReact: true,
            canSchedule: false,
            canEdit: true,
            canForward: false,
            canDelete: false,
            canArchive: true,
            canPin: false,
            canMute: true
        )
        let selectiveEnvironment = self.defaultEnvironment(capabilities: selectiveCapabilities)
        let selectiveNames = Set(RGRayActionTools.make(actions: selectiveEnvironment.actions, reader: selectiveEnvironment.reader).map { $0.definition.name })
        XCTAssertTrue(selectiveNames.contains("tg_react"))
        XCTAssertTrue(selectiveNames.contains("tg_edit"))
        XCTAssertTrue(selectiveNames.contains("tg_archive"))
        XCTAssertTrue(selectiveNames.contains("tg_mute"))
        XCTAssertFalse(selectiveNames.contains("tg_write_draft"))
        XCTAssertFalse(selectiveNames.contains("tg_schedule"))
        XCTAssertFalse(selectiveNames.contains("tg_forward"))
        XCTAssertFalse(selectiveNames.contains("tg_delete"))
        XCTAssertFalse(selectiveNames.contains("tg_pin"))

        let tools = self.toolMap(actions: environment.actions, reader: environment.reader)
        for name in expected {
            guard let tool = tools[name] else {
                XCTFail("missing \(name)")
                continue
            }
            if name == "tg_preview_reply" {
                XCTAssertFalse(tool is RayPreviewableTool)
                XCTAssertEqual(tool.definition.confirmationPolicy, .none)
                XCTAssertEqual(tool.definition.effectClass, .localRead)
            } else {
                XCTAssertTrue(tool is RayPreviewableTool, "\(name) must be previewable")
                XCTAssertEqual(tool.definition.confirmationPolicy, .always, "\(name) must require confirmation")
                XCTAssertEqual(tool.definition.effectClass.isMutating, true)
            }
        }
        XCTAssertEqual(tools["tg_write_draft"]?.definition.effectClass, .draftChange)
        XCTAssertEqual(tools["tg_send"]?.definition.effectClass, .messageSend)
        XCTAssertEqual(tools["tg_reply"]?.definition.effectClass, .messageSend)
        XCTAssertEqual(tools["tg_open_message"]?.definition.effectClass, .clientStateChange)
        XCTAssertEqual(tools["tg_open_chat"]?.definition.effectClass, .clientStateChange)
        XCTAssertEqual(tools["tg_edit"]?.definition.effectClass, .externalEffect)
        XCTAssertEqual(tools["tg_react"]?.definition.effectClass, .externalEffect)
        XCTAssertEqual(tools["tg_schedule"]?.definition.effectClass, .externalEffect)
    }

    // MARK: - Local preview

    func testPreviewReplyIsLocalOnlyAndNeverCallsActingHalf() async throws {
        let environment = self.defaultEnvironment()
        let tool = try XCTUnwrap(self.toolMap(actions: environment.actions, reader: environment.reader)["tg_preview_reply"])
        let policy = self.policy(allowMutatingActions: false)
        let context = self.makeContext(
            toolName: tool.definition.name,
            contextSnapshot: self.snapshot(),
            contextPolicy: policy
        )
        let fullText = String(repeating: "Полный текст ответа. ", count: 20)
        let arguments = self.replyArguments(text: fullText)
        let result = await tool.execute(arguments: arguments, context: context)
        XCTAssertEqual(result.status, .ok)
        let output = self.outputObject(result)
        XCTAssertTrue(output["localPreviewOnly"]?.boolValue == true)
        XCTAssertTrue(output["draftWritten"]?.boolValue == false)
        XCTAssertEqual(output["fullText"]?.stringValue, fullText)
        XCTAssertEqual(output["accountID"]?.stringValue, "42")
        XCTAssertEqual(output["replyAuthor"]?.stringValue, "Саша")
        XCTAssertEqual(output["recipientName"]?.stringValue, "Проект")
        XCTAssertTrue(output["recipientDescription"]?.stringValue?.contains("Саша") == true)
        XCTAssertTrue(output["replyDescription"]?.stringValue?.contains("Саша") == true)
        XCTAssertEqual(output["link"]?.stringValue, "[[tg:100:0:101:42]]")
        XCTAssertTrue(output["consequences"]?.stringValue?.contains("Черновик в Telegram не записан") == true)
        XCTAssertTrue(environment.actions.calls.isEmpty, "local preview must never call the acting half: \(environment.actions.calls)")
        XCTAssertEqual(environment.reader.count("readMessages"), 1)
        XCTAssertEqual(environment.reader.count("chatInfo"), 1)
        XCTAssertEqual(environment.reader.count("protection"), 1)
    }

    // MARK: - Draft cards and writes

    func testDraftPreviewCardAndExistingDraftReplacementSafety() async throws {
        let environment = self.defaultEnvironment()
        let tool = try XCTUnwrap(self.toolMap(actions: environment.actions, reader: environment.reader)["tg_write_draft"])
        let contextSnapshot = self.snapshot()
        let policy = self.policy()
        let fullText = "Полный подготовленный ответ по пятнице, без сокращений."
        let arguments = self.replyArguments(text: fullText)
        let previewContext = self.makeContext(toolName: tool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy)
        guard let preview = await self.preview(tool, arguments: arguments, context: previewContext) else {
            return XCTFail("draft preview missing")
        }
        XCTAssertEqual(preview.accountID, "42")
        XCTAssertEqual(preview.recipientName, "Проект")
        XCTAssertTrue(preview.recipientDescription?.contains("Саша") == true)
        XCTAssertTrue(preview.recipientDescription?.contains("peer 100") == true)
        XCTAssertEqual(preview.chatTitle, "Проект")
        XCTAssertEqual(preview.threadTitle, "Тема 42")
        XCTAssertEqual(preview.fullText, fullText)
        XCTAssertTrue(preview.isEditable)
        XCTAssertTrue(preview.replyToDescription?.contains("Саша") == true)
        XCTAssertTrue(preview.replyToDescription?.contains("100:0:101:42") == true)
        XCTAssertTrue(preview.targetBinding.contains("kind=14:tg_write_draft"))
        XCTAssertTrue(preview.targetBinding.contains("account=2:42"))
        XCTAssertTrue(preview.targetBinding.contains("peer=3:100"))
        XCTAssertTrue(preview.targetBinding.contains("thread=2:42"))
        XCTAssertTrue(preview.targetBinding.contains("draft=4:none"))
        XCTAssertFalse(preview.targetBinding.contains(fullText), "raw text must not be stored in targetBinding")
        XCTAssertFalse(preview.targetBinding.contains("Саша"))
        XCTAssertEqual(environment.actions.count("writeDraft"), 0)
        XCTAssertEqual(environment.actions.count("draftPreview"), 1)

        let approved = self.makeApproved(tool: tool, arguments: arguments, targetBinding: preview.targetBinding)
        let executeContext = self.makeContext(toolName: tool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy, approvedEffect: approved)
        let result = await tool.execute(arguments: arguments, context: executeContext)
        XCTAssertEqual(result.status, .ok)
        let output = self.outputObject(result)
        XCTAssertTrue(output["written"]?.boolValue == true)
        XCTAssertEqual(environment.actions.count("writeDraft"), 1)
        let request = try XCTUnwrap(environment.actions.writeDraftRequests.first)
        XCTAssertEqual(request.chat.peerID, 100)
        XCTAssertEqual(request.chat.threadID, 42)
        XCTAssertEqual(request.replyTo, self.ref())
        XCTAssertEqual(request.text, fullText)
        XCTAssertNil(request.expectedDraftDigest)
        XCTAssertFalse(request.allowReplaceExisting)

        // Existing draft: without explicit replace consent execution is denied and nothing is written.
        environment.actions.calls.removeAll()
        environment.actions.draftPreviewRequests.removeAll()
        environment.actions.writeDraftRequests.removeAll()
        environment.actions.existingDraftText = "старый черновик"
        environment.actions.existingDraftDigest = "draft-v1"
        guard let existingPreview = await self.preview(tool, arguments: arguments, context: previewContext) else {
            return XCTFail("existing draft preview missing")
        }
        XCTAssertTrue(existingPreview.consequences.contains("старый черновик"))
        XCTAssertTrue(existingPreview.consequences.contains("replace_existing"))
        XCTAssertTrue(existingPreview.targetBinding.contains("draft=8:draft-v1"))
        let existingApproved = self.makeApproved(tool: tool, arguments: arguments, targetBinding: existingPreview.targetBinding)
        let existingExecuteContext = self.makeContext(toolName: tool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy, approvedEffect: existingApproved)
        let denied = await tool.execute(arguments: arguments, context: existingExecuteContext)
        XCTAssertEqual(denied.status, .denied)
        XCTAssertEqual(environment.actions.count("writeDraft"), 0)

        // Explicit replace consent binds the existing draft version and passes it to the actor.
        environment.actions.calls.removeAll()
        environment.actions.draftPreviewRequests.removeAll()
        environment.actions.writeDraftRequests.removeAll()
        let replaceArguments = self.replyArguments(text: fullText)
        var replaceObject = try XCTUnwrap(replaceArguments.objectValue)
        replaceObject["replace_existing"] = .bool(true)
        let replaceValue = RayJSONValue.object(replaceObject)
        guard let replacePreview = await self.preview(tool, arguments: replaceValue, context: previewContext) else {
            return XCTFail("replace preview missing")
        }
        let replaceApproved = self.makeApproved(tool: tool, arguments: replaceValue, targetBinding: replacePreview.targetBinding)
        let replaceContext = self.makeContext(toolName: tool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy, approvedEffect: replaceApproved)
        let replaced = await tool.execute(arguments: replaceValue, context: replaceContext)
        XCTAssertEqual(replaced.status, .ok)
        XCTAssertEqual(environment.actions.count("writeDraft"), 1)
        let replaceRequest = try XCTUnwrap(environment.actions.writeDraftRequests.first)
        XCTAssertEqual(replaceRequest.expectedDraftDigest, "draft-v1")
        XCTAssertTrue(replaceRequest.allowReplaceExisting)
    }

    func testStaleDraftTargetChangeAndDraftConflictAreDeniedOrReported() async throws {
        let environment = self.defaultEnvironment()
        let tool = try XCTUnwrap(self.toolMap(actions: environment.actions, reader: environment.reader)["tg_write_draft"])
        let contextSnapshot = self.snapshot()
        let policy = self.policy()
        let arguments = self.replyArguments()
        let previewContext = self.makeContext(toolName: tool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy)
        guard let preview = await self.preview(tool, arguments: arguments, context: previewContext) else {
            return XCTFail("draft preview missing")
        }
        let approved = self.makeApproved(tool: tool, arguments: arguments, targetBinding: preview.targetBinding)

        // Draft changed after approval: execute sees a different digest and denies before writing.
        environment.actions.existingDraftDigest = "draft-v2"
        let executeContext = self.makeContext(toolName: tool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy, approvedEffect: approved)
        let stale = await tool.execute(arguments: arguments, context: executeContext)
        XCTAssertEqual(stale.status, .denied)
        XCTAssertTrue(self.outputObject(stale)["error"]?.stringValue?.contains("changed") == true)
        XCTAssertEqual(environment.actions.count("writeDraft"), 0)

        // Target substitution: approve reply to 101, execute reply to 102 with a matching digest for
        // the new arguments but the old approved targetBinding.
        environment.actions.existingDraftDigest = nil
        let targetPreviewContext = self.makeContext(toolName: tool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy)
        guard let targetPreview = await self.preview(tool, arguments: arguments, context: targetPreviewContext) else {
            return XCTFail("target preview missing")
        }
        let otherRef = self.ref(messageID: 102)
        environment.reader.messages[otherRef] = self.textMessage(otherRef)
        let substitutedArguments = self.replyArguments(replyTo: "100:0:102:42")
        let targetApproved = self.makeApproved(tool: tool, arguments: substitutedArguments, targetBinding: targetPreview.targetBinding)
        let substitutedContext = self.makeContext(toolName: tool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy, approvedEffect: targetApproved)
        let substituted = await tool.execute(arguments: substitutedArguments, context: substitutedContext)
        XCTAssertEqual(substituted.status, .denied)
        XCTAssertEqual(environment.actions.count("writeDraft"), 0)

        // Actor reports a conflict when the state changes inside update.
        let conflictActions = RecordingTelegramActions()
        conflictActions.writeDraftResult = .success(RayTelegramDraftResult(written: false, conflict: true, existingDraftDigest: "draft-v3", note: "changed during write"))
        let conflictReader = RecordingTelegramReader()
        conflictReader.chatInfoResults[100] = .success(self.chatInfo())
        conflictReader.messages[self.ref()] = self.textMessage(self.ref())
        let conflictTool = try XCTUnwrap(self.toolMap(actions: conflictActions, reader: conflictReader)["tg_write_draft"])
        guard let conflictPreview = await self.preview(conflictTool, arguments: arguments, context: previewContext) else {
            return XCTFail("conflict preview missing")
        }
        let conflictApproved = self.makeApproved(tool: conflictTool, arguments: arguments, targetBinding: conflictPreview.targetBinding)
        let conflictContext = self.makeContext(toolName: conflictTool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy, approvedEffect: conflictApproved)
        let conflictResult = await conflictTool.execute(arguments: arguments, context: conflictContext)
        XCTAssertEqual(conflictResult.status, .error)
        let conflictOutput = self.outputObject(conflictResult)
        XCTAssertTrue(conflictOutput["conflict"]?.boolValue == true)
        XCTAssertEqual(conflictOutput["existingDraftDigest"]?.stringValue, "draft-v3")
        XCTAssertEqual(conflictActions.count("writeDraft"), 1)
    }

    // MARK: - Send / reply keys and statuses

    func testSendAndReplyVerifyFullApprovedEffectAndNeverSubstituteTarget() async throws {
        let environment = self.defaultEnvironment()
        let tool = try XCTUnwrap(self.toolMap(actions: environment.actions, reader: environment.reader)["tg_reply"])
        let contextSnapshot = self.snapshot()
        let policy = self.policy()
        let arguments = self.replyArguments(text: "Полный текст ответа")
        let previewContext = self.makeContext(toolName: tool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy)
        guard let preview = await self.preview(tool, arguments: arguments, context: previewContext) else {
            return XCTFail("reply preview missing")
        }
        XCTAssertEqual(preview.fullText, "Полный текст ответа")
        XCTAssertEqual(preview.recipientName, "Проект")
        XCTAssertTrue(preview.recipientDescription?.contains("Саша") == true)
        XCTAssertTrue(preview.recipientDescription?.contains("peer 100") == true)
        XCTAssertEqual(preview.threadTitle, "Тема 42")
        XCTAssertTrue(preview.replyToDescription?.contains("Саша") == true)
        XCTAssertTrue(preview.consequences.contains("42"))
        XCTAssertTrue(preview.consequences.contains("Проект"))

        let approved = self.makeApproved(tool: tool, arguments: arguments, targetBinding: preview.targetBinding)
        let executeContext = self.makeContext(toolName: tool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy, approvedEffect: approved)
        let result = await tool.execute(arguments: arguments, context: executeContext)
        XCTAssertEqual(result.status, .ok)
        let output = self.outputObject(result)
        XCTAssertEqual(output["deliveryStatus"]?.stringValue, "queued")
        XCTAssertEqual(output["localMessageIDs"]?.arrayValue?.compactMap(\.stringValue), ["local-1"])
        XCTAssertTrue(output["localIDsAreNotDeliveryConfirmation"]?.boolValue == true)
        XCTAssertTrue(output["scheduled"]?.boolValue == false)
        XCTAssertEqual(environment.actions.count("sendMessage"), 1)
        XCTAssertEqual(environment.actions.count("scheduleMessage"), 0)
        let request = try XCTUnwrap(environment.actions.sendRequests.first)
        XCTAssertEqual(request.chat, RayTelegramChatRef(accountID: self.accountID, peerID: 100, threadID: 42))
        XCTAssertEqual(request.replyTo, self.ref())
        XCTAssertEqual(request.text, "Полный текст ответа")
        XCTAssertNil(request.scheduleDate)
        XCTAssertFalse(request.silent)
        XCTAssertEqual(request.operationID.rawValue, "op-real")
        XCTAssertEqual(request.effectKey, approved.storageKey)
        XCTAssertEqual(request.originTurnID.rawValue, "turn-1")

        // Missing key, op-unknown, mismatched operation, kind or digest: all denied with zero sends.
        let missingContext = self.makeContext(toolName: tool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy, approvedEffect: nil)
        let missingResult = await tool.execute(arguments: arguments, context: missingContext)
        XCTAssertEqual(missingResult.status, .denied)
        let unknownOpContext = self.makeContext(toolName: tool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy, operationID: "op-unknown", approvedEffect: self.makeApproved(tool: tool, arguments: arguments, targetBinding: preview.targetBinding, operationID: "op-unknown"))
        let unknownOpResult = await tool.execute(arguments: arguments, context: unknownOpContext)
        XCTAssertEqual(unknownOpResult.status, .denied)
        let wrongOpContext = self.makeContext(toolName: tool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy, approvedEffect: self.makeApproved(tool: tool, arguments: arguments, targetBinding: preview.targetBinding, operationID: "op-other"))
        let wrongOpResult = await tool.execute(arguments: arguments, context: wrongOpContext)
        XCTAssertEqual(wrongOpResult.status, .denied)
        let wrongKind = RayEffectKey(operationID: RayOperationID("op-real"), effectKind: "tg_send", targetBinding: preview.targetBinding, argumentsDigest: approved.argumentsDigest)
        let wrongKindContext = self.makeContext(toolName: tool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy, approvedEffect: wrongKind)
        let wrongKindResult = await tool.execute(arguments: arguments, context: wrongKindContext)
        XCTAssertEqual(wrongKindResult.status, .denied)
        let wrongDigest = RayEffectKey(operationID: RayOperationID("op-real"), effectKind: tool.definition.name, targetBinding: preview.targetBinding, argumentsDigest: "0000")
        let wrongDigestContext = self.makeContext(toolName: tool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy, approvedEffect: wrongDigest)
        let wrongDigestResult = await tool.execute(arguments: arguments, context: wrongDigestContext)
        XCTAssertEqual(wrongDigestResult.status, .denied)
        XCTAssertEqual(environment.actions.count("sendMessage"), 1, "denied attempts must not call the acting half")

        // Substituted arguments with a fresh digest but old approved targetBinding.
        let otherRef = self.ref(messageID: 102)
        environment.reader.messages[otherRef] = self.textMessage(otherRef)
        let substitutedArguments = self.replyArguments(replyTo: "100:0:102:42")
        let substitutedApproved = self.makeApproved(tool: tool, arguments: substitutedArguments, targetBinding: preview.targetBinding)
        let substitutedContext = self.makeContext(toolName: tool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy, approvedEffect: substitutedApproved)
        let substituted = await tool.execute(arguments: substitutedArguments, context: substitutedContext)
        XCTAssertEqual(substituted.status, .denied)
        XCTAssertEqual(environment.actions.count("sendMessage"), 1)

        // operation_id / account_id from JSON are strict-schema errors before any call.
        var injected = try XCTUnwrap(arguments.objectValue)
        injected["operation_id"] = .string("op-real")
        let injectedResult = await tool.execute(arguments: .object(injected), context: executeContext)
        XCTAssertEqual(injectedResult.status, .error)
        var injectedAccount = try XCTUnwrap(arguments.objectValue)
        injectedAccount["account_id"] = .string("42")
        let injectedAccountResult = await tool.execute(arguments: .object(injectedAccount), context: executeContext)
        XCTAssertEqual(injectedAccountResult.status, .error)
        XCTAssertEqual(environment.actions.count("sendMessage"), 1)
    }

    func testSendDeliveryStatusesQueuedSentFailedUnknownAndCancellationAfterEnqueue() async throws {
        for status in [RayTelegramDeliveryStatus.queued, .sent, .failed, .unknown] {
            let environment = self.defaultEnvironment()
            let tool = try XCTUnwrap(self.toolMap(actions: environment.actions, reader: environment.reader)["tg_send"])
            environment.actions.sendMessageResult = .success(RayTelegramSendResult(localMessageIDs: ["local-\(status.rawValue)"], status: status, note: nil))
            let contextSnapshot = self.snapshot()
            let policy = self.policy()
            let arguments = self.sendArguments()
            let previewContext = self.makeContext(toolName: tool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy)
            guard let preview = await self.preview(tool, arguments: arguments, context: previewContext) else {
                return XCTFail("send preview missing")
            }
            let approved = self.makeApproved(tool: tool, arguments: arguments, targetBinding: preview.targetBinding)
            let executeContext = self.makeContext(toolName: tool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy, approvedEffect: approved)
            let result = await tool.execute(arguments: arguments, context: executeContext)
            let output = self.outputObject(result)
            if status == .failed {
                XCTAssertEqual(result.status, .error)
                XCTAssertTrue(output["ok"]?.boolValue == false)
            } else {
                XCTAssertEqual(result.status, .ok)
                XCTAssertTrue(output["ok"]?.boolValue == true)
                XCTAssertEqual(output["deliveryStatus"]?.stringValue, status.rawValue)
                XCTAssertTrue(output["localIDsAreNotDeliveryConfirmation"]?.boolValue == true)
                XCTAssertFalse(output["note"]?.stringValue?.isEmpty ?? true)
            }
            XCTAssertEqual(environment.actions.count("sendMessage"), 1, "no automatic retry for \(status.rawValue)")
        }

        // Cancellation requested after the enqueue started: keep the truthful queued result and mark it.
        let environment = self.defaultEnvironment()
        let tool = try XCTUnwrap(self.toolMap(actions: environment.actions, reader: environment.reader)["tg_send"])
        environment.actions.cancelInMethods.insert("sendMessage")
        let contextSnapshot = self.snapshot()
        let policy = self.policy()
        let arguments = self.sendArguments()
        let previewContext = self.makeContext(toolName: tool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy)
        guard let preview = await self.preview(tool, arguments: arguments, context: previewContext) else {
            return XCTFail("send preview missing")
        }
        let approved = self.makeApproved(tool: tool, arguments: arguments, targetBinding: preview.targetBinding)
        let executeContext = self.makeContext(toolName: tool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy, approvedEffect: approved)
        let result = await Task { await tool.execute(arguments: arguments, context: executeContext) }.value
        XCTAssertEqual(result.status, .ok)
        let output = self.outputObject(result)
        XCTAssertTrue(output["cancelledAfterEffect"]?.boolValue == true)
        XCTAssertTrue(output["note"]?.stringValue?.contains("Отмена запрошена после") == true)
        XCTAssertEqual(environment.actions.count("sendMessage"), 1)
    }

    func testCancellationBeforeEffectAndDuringReaderPreventsActionCall() async throws {
        let environment = self.defaultEnvironment()
        let tool = try XCTUnwrap(self.toolMap(actions: environment.actions, reader: environment.reader)["tg_send"])
        let contextSnapshot = self.snapshot()
        let policy = self.policy()
        let arguments = self.sendArguments()
        let previewContext = self.makeContext(toolName: tool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy)
        guard let preview = await self.preview(tool, arguments: arguments, context: previewContext) else {
            return XCTFail("send preview missing")
        }
        let approved = self.makeApproved(tool: tool, arguments: arguments, targetBinding: preview.targetBinding)
        let executeContext = self.makeContext(toolName: tool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy, approvedEffect: approved)
        let readsAfterPreview = environment.reader.calls
        let cancelledBefore = await Task {
            withUnsafeCurrentTask { task in
                task?.cancel()
            }
            return await tool.execute(arguments: arguments, context: executeContext)
        }.value
        XCTAssertEqual(cancelledBefore.status, .interrupted)
        XCTAssertTrue(environment.actions.calls.isEmpty)
        XCTAssertEqual(environment.reader.calls, readsAfterPreview)

        let readerEnvironment = self.defaultEnvironment()
        readerEnvironment.reader.cancelInMethods.insert("chatInfo")
        let readerTool = try XCTUnwrap(self.toolMap(actions: readerEnvironment.actions, reader: readerEnvironment.reader)["tg_send"])
        let readerApproved = self.makeApproved(tool: readerTool, arguments: arguments, targetBinding: preview.targetBinding)
        let readerContext = self.makeContext(toolName: readerTool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy, approvedEffect: readerApproved)
        let cancelledInReader = await Task { await readerTool.execute(arguments: arguments, context: readerContext) }.value
        XCTAssertEqual(cancelledInReader.status, .interrupted)
        XCTAssertTrue(readerEnvironment.actions.calls.isEmpty)
        XCTAssertEqual(readerEnvironment.reader.count("readMessages"), 0)
    }

    // MARK: - Policy, protection and scope

    func testForbiddenChatWrongThreadProtectedPaidAndMutatingPolicyAreDeniedWithoutEffects() async throws {
        // Protected chat.
        let protectedEnvironment = self.defaultEnvironment()
        protectedEnvironment.reader.chatInfoResults[100] = .success(self.chatInfo(protection: RayTelegramChatProtection(isProtectedByApp: true, reason: "locked")))
        let protectedTool = try XCTUnwrap(self.toolMap(actions: protectedEnvironment.actions, reader: protectedEnvironment.reader)["tg_send"])
        let protectedArguments = self.sendArguments()
        let protectedApproved = self.makeApproved(tool: protectedTool, arguments: protectedArguments, targetBinding: "unavailable-preview")
        let protectedContext = self.makeContext(toolName: protectedTool.definition.name, contextSnapshot: self.snapshot(), contextPolicy: self.policy(), approvedEffect: protectedApproved)
        let protectedPreview = await self.preview(protectedTool, arguments: protectedArguments, context: protectedContext)
        XCTAssertNil(protectedPreview)
        let protectedResult = await protectedTool.execute(arguments: protectedArguments, context: protectedContext)
        XCTAssertEqual(protectedResult.status, .denied)
        XCTAssertTrue(protectedEnvironment.actions.calls.isEmpty)
        XCTAssertEqual(protectedEnvironment.reader.count("readMessages"), 0)

        // Wrong thread for the current chat: denied before any reader call.
        let threadEnvironment = self.defaultEnvironment()
        let threadTool = try XCTUnwrap(self.toolMap(actions: threadEnvironment.actions, reader: threadEnvironment.reader)["tg_send"])
        let wrongThreadArguments = RayJSONValue.object([
            "peer_id": .string("100"),
            "thread_id": .string("43"),
            "text": .string("Сообщение")
        ])
        let threadApproved = self.makeApproved(tool: threadTool, arguments: wrongThreadArguments, targetBinding: "unavailable-preview")
        let threadContext = self.makeContext(toolName: threadTool.definition.name, contextSnapshot: self.snapshot(), contextPolicy: self.policy(), approvedEffect: threadApproved)
        let threadPreview = await self.preview(threadTool, arguments: wrongThreadArguments, context: threadContext)
        XCTAssertNil(threadPreview)
        let threadResult = await threadTool.execute(arguments: wrongThreadArguments, context: threadContext)
        XCTAssertEqual(threadResult.status, .denied)
        XCTAssertTrue(threadEnvironment.actions.calls.isEmpty)
        XCTAssertEqual(threadEnvironment.reader.count("chatInfo"), 0)

        // Not-current peer without an explicit grant.
        let forbiddenEnvironment = self.defaultEnvironment()
        forbiddenEnvironment.reader.chatInfoResults[200] = .success(self.chatInfo(peerID: 200, title: "Другой", isCurrent: false))
        let forbiddenTool = try XCTUnwrap(self.toolMap(actions: forbiddenEnvironment.actions, reader: forbiddenEnvironment.reader)["tg_open_chat"])
        let forbiddenArguments = RayJSONValue.object(["peer_id": .string("200")])
        let forbiddenApproved = self.makeApproved(tool: forbiddenTool, arguments: forbiddenArguments, targetBinding: "unavailable-preview")
        let forbiddenContext = self.makeContext(toolName: forbiddenTool.definition.name, contextSnapshot: self.snapshot(), contextPolicy: self.policy(), approvedEffect: forbiddenApproved)
        let forbiddenPreview = await self.preview(forbiddenTool, arguments: forbiddenArguments, context: forbiddenContext)
        XCTAssertNil(forbiddenPreview)
        let forbiddenResult = await forbiddenTool.execute(arguments: forbiddenArguments, context: forbiddenContext)
        XCTAssertEqual(forbiddenResult.status, .denied)
        XCTAssertTrue(forbiddenEnvironment.actions.calls.isEmpty)
        XCTAssertEqual(forbiddenEnvironment.reader.count("chatInfo"), 0)

        // Paid reply target and restricted message.
        let paidEnvironment = self.defaultEnvironment()
        let paidRef = self.ref()
        paidEnvironment.reader.messages[paidRef] = self.textMessage(paidRef, isPaid: true)
        let paidTool = try XCTUnwrap(self.toolMap(actions: paidEnvironment.actions, reader: paidEnvironment.reader)["tg_reply"])
        let paidArguments = self.replyArguments()
        let paidApproved = self.makeApproved(tool: paidTool, arguments: paidArguments, targetBinding: "unavailable-preview")
        let paidContext = self.makeContext(toolName: paidTool.definition.name, contextSnapshot: self.snapshot(), contextPolicy: self.policy(), approvedEffect: paidApproved)
        let paidPreview = await self.preview(paidTool, arguments: paidArguments, context: paidContext)
        XCTAssertNil(paidPreview)
        let paidResult = await paidTool.execute(arguments: paidArguments, context: paidContext)
        XCTAssertEqual(paidResult.status, .denied)
        XCTAssertTrue(paidEnvironment.actions.calls.isEmpty)

        // Wrong reply thread is a validation failure before any call.
        let wrongReplyEnvironment = self.defaultEnvironment()
        let wrongReplyTool = try XCTUnwrap(self.toolMap(actions: wrongReplyEnvironment.actions, reader: wrongReplyEnvironment.reader)["tg_reply"])
        let wrongReplyContext = self.makeContext(toolName: wrongReplyTool.definition.name, contextSnapshot: self.snapshot(), contextPolicy: self.policy())
        let wrongReplyResult = await wrongReplyTool.execute(arguments: self.replyArguments(replyTo: "100:0:101:43"), context: wrongReplyContext)
        XCTAssertEqual(wrongReplyResult.status, .error)
        XCTAssertTrue(wrongReplyEnvironment.actions.calls.isEmpty)
        XCTAssertEqual(wrongReplyEnvironment.reader.count("readMessages"), 0)

        // Account mismatch, missing authorization, disabled mutating actions and disabled tool policy.
        let keyEnvironment = self.defaultEnvironment()
        let keyTool = try XCTUnwrap(self.toolMap(actions: keyEnvironment.actions, reader: keyEnvironment.reader)["tg_send"])
        let wrongAccountContext = self.makeContext(toolName: keyTool.definition.name, contextSnapshot: self.snapshot(), contextPolicy: self.policy(), accountID: RayAccountID("99"))
        let wrongAccountPreview = await self.preview(keyTool, arguments: self.sendArguments(), context: wrongAccountContext)
        XCTAssertNil(wrongAccountPreview)
        let wrongAccountResult = await keyTool.execute(arguments: self.sendArguments(), context: wrongAccountContext)
        XCTAssertEqual(wrongAccountResult.status, .denied)
        let unauthorizedContext = self.makeContext(toolName: keyTool.definition.name, contextSnapshot: self.snapshot(), contextPolicy: self.policy(), authorizedTools: ["tg_reply"])
        let unauthorizedPreview = await self.preview(keyTool, arguments: self.sendArguments(), context: unauthorizedContext)
        XCTAssertNil(unauthorizedPreview)
        let unauthorizedResult = await keyTool.execute(arguments: self.sendArguments(), context: unauthorizedContext)
        XCTAssertEqual(unauthorizedResult.status, .denied)
        let noMutateContext = self.makeContext(toolName: keyTool.definition.name, contextSnapshot: self.snapshot(), contextPolicy: self.policy(allowMutatingActions: false))
        let noMutatePreview = await self.preview(keyTool, arguments: self.sendArguments(), context: noMutateContext)
        XCTAssertNil(noMutatePreview)
        let noMutateResult = await keyTool.execute(arguments: self.sendArguments(), context: noMutateContext)
        XCTAssertEqual(noMutateResult.status, .denied)
        let disabledToolContext = self.makeContext(toolName: keyTool.definition.name, contextSnapshot: self.snapshot(), contextPolicy: self.policy(enabledTools: ["tg_reply"]))
        let disabledToolPreview = await self.preview(keyTool, arguments: self.sendArguments(), context: disabledToolContext)
        XCTAssertNil(disabledToolPreview)
        let disabledToolResult = await keyTool.execute(arguments: self.sendArguments(), context: disabledToolContext)
        XCTAssertEqual(disabledToolResult.status, .denied)
        XCTAssertTrue(keyEnvironment.actions.calls.isEmpty)
        XCTAssertTrue(keyEnvironment.reader.calls.isEmpty)
    }

    // MARK: - Navigation

    func testNavigationPreviewsLinksAndExecution() async throws {
        let environment = self.defaultEnvironment()
        let tools = self.toolMap(actions: environment.actions, reader: environment.reader)
        let contextSnapshot = self.snapshot()
        let policy = self.policy()

        let openMessageTool = try XCTUnwrap(tools["tg_open_message"])
        let messageArguments = RayJSONValue.object(["ref": .string("100:0:101:42")])
        let messagePreviewContext = self.makeContext(toolName: openMessageTool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy)
        guard let messagePreview = await self.preview(openMessageTool, arguments: messageArguments, context: messagePreviewContext) else {
            return XCTFail("open message preview missing")
        }
        XCTAssertEqual(messagePreview.accountID, "42")
        XCTAssertEqual(messagePreview.chatTitle, "Проект")
        XCTAssertEqual(messagePreview.threadTitle, "Тема 42")
        XCTAssertNil(messagePreview.fullText)
        XCTAssertTrue(messagePreview.sourceDescription?.contains("Саша") == true)
        XCTAssertTrue(messagePreview.consequences.contains("100:0:101:42"))
        XCTAssertTrue(messagePreview.targetBinding.contains("kind=15:tg_open_message"))
        let messageApproved = self.makeApproved(tool: openMessageTool, arguments: messageArguments, targetBinding: messagePreview.targetBinding)
        let messageContext = self.makeContext(toolName: openMessageTool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy, approvedEffect: messageApproved)
        let messageResult = await openMessageTool.execute(arguments: messageArguments, context: messageContext)
        XCTAssertEqual(messageResult.status, .ok)
        let messageOutput = self.outputObject(messageResult)
        XCTAssertTrue(messageOutput["opened"]?.boolValue == true)
        XCTAssertEqual(messageOutput["link"]?.stringValue, "[[tg:100:0:101:42]]")
        XCTAssertEqual(environment.actions.count("openMessage"), 1)
        XCTAssertEqual(environment.actions.openMessageRequests.first, self.ref())

        let openChatTool = try XCTUnwrap(tools["tg_open_chat"])
        let chatArguments = RayJSONValue.object(["peer_id": .string("100"), "thread_id": .string("42")])
        let chatPreviewContext = self.makeContext(toolName: openChatTool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy)
        guard let chatPreview = await self.preview(openChatTool, arguments: chatArguments, context: chatPreviewContext) else {
            return XCTFail("open chat preview missing")
        }
        XCTAssertEqual(chatPreview.chatTitle, "Проект")
        XCTAssertEqual(chatPreview.threadTitle, "Тема 42")
        XCTAssertTrue(chatPreview.consequences.contains("Откроется чат"))
        XCTAssertTrue(chatPreview.targetBinding.contains("kind=12:tg_open_chat"))
        let chatApproved = self.makeApproved(tool: openChatTool, arguments: chatArguments, targetBinding: chatPreview.targetBinding)
        let chatContext = self.makeContext(toolName: openChatTool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy, approvedEffect: chatApproved)
        let chatResult = await openChatTool.execute(arguments: chatArguments, context: chatContext)
        XCTAssertEqual(chatResult.status, .ok)
        let chatOutput = self.outputObject(chatResult)
        XCTAssertTrue(chatOutput["opened"]?.boolValue == true)
        XCTAssertEqual(chatOutput["peerID"]?.stringValue, "100")
        XCTAssertEqual(chatOutput["threadID"]?.stringValue, "42")
        XCTAssertEqual(environment.actions.count("openChat"), 1)
        XCTAssertEqual(environment.actions.openChatRequests.first, RayTelegramChatRef(accountID: self.accountID, peerID: 100, threadID: 42))

        XCTAssertEqual(RGRayActionLink.modelLink(for: self.ref(threadID: nil)), "[[tg:100:0:101]]")
        XCTAssertEqual(environment.actions.count("sendMessage"), 0)
        XCTAssertEqual(environment.actions.count("writeDraft"), 0)
    }

    // MARK: - Second-queue actions

    func testReactionAndScheduleToolsPreviewExecuteAndValidate() async throws {
        let environment = self.defaultEnvironment()
        let tools = self.toolMap(actions: environment.actions, reader: environment.reader)
        let contextSnapshot = self.snapshot()
        let policy = self.policy()

        let reactTool = try XCTUnwrap(tools["tg_react"])
        let reactArguments = RayJSONValue.object(["ref": .string("100:0:101:42"), "reaction": .string("👍")])
        let reactPreviewContext = self.makeContext(toolName: reactTool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy)
        guard let reactPreview = await self.preview(reactTool, arguments: reactArguments, context: reactPreviewContext) else {
            return XCTFail("react preview missing")
        }
        XCTAssertTrue(reactPreview.consequences.contains("👍"))
        XCTAssertTrue(reactPreview.sourceDescription?.contains("Саша") == true)
        XCTAssertTrue(reactPreview.sourceDescription?.contains("Привет") == true)
        let reactApproved = self.makeApproved(tool: reactTool, arguments: reactArguments, targetBinding: reactPreview.targetBinding)
        let reactContext = self.makeContext(toolName: reactTool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy, approvedEffect: reactApproved)
        let reactResult = await reactTool.execute(arguments: reactArguments, context: reactContext)
        XCTAssertEqual(reactResult.status, .ok)
        XCTAssertTrue(self.outputObject(reactResult)["reactionSet"]?.boolValue == true)
        XCTAssertEqual(environment.actions.count("setReaction"), 1)
        XCTAssertEqual(environment.actions.reactionRequests.first, RayTelegramReactionRequest(message: self.ref(), reaction: "👍"))
        let paidReaction = await reactTool.execute(arguments: RayJSONValue.object(["ref": .string("100:0:101:42"), "reaction": .string("stars")]), context: reactContext)
        XCTAssertEqual(paidReaction.status, .error)
        XCTAssertEqual(environment.actions.count("setReaction"), 1)

        let scheduleTool = try XCTUnwrap(tools["tg_schedule"])
        let scheduleAt = Int64(self.fixedNow.timeIntervalSince1970) + 60
        let scheduleArguments = RayJSONValue.object([
            "peer_id": .string("100"),
            "thread_id": .string("42"),
            "reply_to": .string("100:0:101:42"),
            "text": .string("Запланированный ответ"),
            "schedule_at": .string(String(scheduleAt))
        ])
        let schedulePreviewContext = self.makeContext(toolName: scheduleTool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy)
        guard let schedulePreview = await self.preview(scheduleTool, arguments: scheduleArguments, context: schedulePreviewContext) else {
            return XCTFail("schedule preview missing")
        }
        XCTAssertTrue(schedulePreview.consequences.contains("запланировано"))
        XCTAssertTrue(schedulePreview.consequences.contains("1800000060"))
        XCTAssertEqual(schedulePreview.fullText, "Запланированный ответ")
        let scheduleApproved = self.makeApproved(tool: scheduleTool, arguments: scheduleArguments, targetBinding: schedulePreview.targetBinding)
        let scheduleContext = self.makeContext(toolName: scheduleTool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy, approvedEffect: scheduleApproved)
        let scheduleResult = await scheduleTool.execute(arguments: scheduleArguments, context: scheduleContext)
        XCTAssertEqual(scheduleResult.status, .ok)
        let scheduleOutput = self.outputObject(scheduleResult)
        XCTAssertTrue(scheduleOutput["scheduled"]?.boolValue == true)
        XCTAssertEqual(scheduleOutput["scheduledAt"]?.stringValue, String(scheduleAt))
        XCTAssertEqual(environment.actions.count("scheduleMessage"), 1)
        XCTAssertEqual(environment.actions.count("sendMessage"), 0)
        let scheduleRequest = try XCTUnwrap(environment.actions.scheduleRequests.first)
        XCTAssertEqual(scheduleRequest.scheduleDate, Date(timeIntervalSince1970: TimeInterval(scheduleAt)))
        XCTAssertEqual(scheduleRequest.replyTo, self.ref())

        let pastArguments = RayJSONValue.object([
            "peer_id": .string("100"),
            "thread_id": .string("42"),
            "text": .string("Прошлое"),
            "schedule_at": .string(String(Int64(self.fixedNow.timeIntervalSince1970) - 1))
        ])
        let pastApproved = self.makeApproved(tool: scheduleTool, arguments: pastArguments, targetBinding: "past")
        let pastContext = self.makeContext(toolName: scheduleTool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy, approvedEffect: pastApproved)
        let pastResult = await scheduleTool.execute(arguments: pastArguments, context: pastContext)
        XCTAssertEqual(pastResult.status, .error)
        XCTAssertEqual(environment.actions.count("scheduleMessage"), 1)
    }

    func testEditForwardDeleteArchivePinAndMuteTools() async throws {
        // Own and foreign messages for edit/delete.
        let environment = self.defaultEnvironment()
        let ownRef = self.ref(messageID: 102)
        let ownRef2 = self.ref(messageID: 103)
        environment.reader.messages[ownRef] = self.textMessage(ownRef, authorName: "Вы", isOwn: true, text: "Моё сообщение")
        environment.reader.messages[ownRef2] = self.textMessage(ownRef2, authorName: "Вы", isOwn: true, text: "Второе моё сообщение")
        let tools = self.toolMap(actions: environment.actions, reader: environment.reader)
        let contextSnapshot = self.snapshot()
        let policy = self.policy()

        let editTool = try XCTUnwrap(tools["tg_edit"])
        let editArguments = RayJSONValue.object(["ref": .string("100:0:102:42"), "text": .string("Новый текст")])
        let editPreviewContext = self.makeContext(toolName: editTool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy)
        guard let editPreview = await self.preview(editTool, arguments: editArguments, context: editPreviewContext) else {
            return XCTFail("edit preview missing")
        }
        XCTAssertEqual(editPreview.fullText, "Новый текст")
        XCTAssertTrue(editPreview.consequences.contains("Моё сообщение"))
        let editApproved = self.makeApproved(tool: editTool, arguments: editArguments, targetBinding: editPreview.targetBinding)
        let editContext = self.makeContext(toolName: editTool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy, approvedEffect: editApproved)
        let editResult = await editTool.execute(arguments: editArguments, context: editContext)
        XCTAssertEqual(editResult.status, .ok)
        XCTAssertEqual(environment.actions.count("editMessage"), 1)
        XCTAssertEqual(environment.actions.editRequests.first, RayTelegramEditRequest(message: ownRef, text: "Новый текст"))

        let foreignArguments = RayJSONValue.object(["ref": .string("100:0:101:42"), "text": .string("Чужое изменение")])
        let foreignBinding = RGRayActionBinding.make(effectKind: "tg_edit", accountID: self.accountID, peerID: 100, threadID: 42, replyTo: nil, targets: [self.ref()])
        let foreignApproved = self.makeApproved(tool: editTool, arguments: foreignArguments, targetBinding: foreignBinding)
        let foreignContext = self.makeContext(toolName: editTool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy, approvedEffect: foreignApproved)
        let foreignPreview = await self.preview(editTool, arguments: foreignArguments, context: foreignContext)
        XCTAssertNil(foreignPreview)
        let foreignResult = await editTool.execute(arguments: foreignArguments, context: foreignContext)
        XCTAssertEqual(foreignResult.status, .denied)
        XCTAssertEqual(environment.actions.count("editMessage"), 1)

        // Forward to an explicitly allowed non-current chat.
        environment.reader.chatInfoResults[200] = .success(self.chatInfo(peerID: 200, title: "Получатели", isForum: false, isCurrent: false))
        let forwardPolicy = self.policy(allowedPeerIDs: [200])
        let forwardTool = try XCTUnwrap(tools["tg_forward"])
        let forwardArguments = RayJSONValue.object([
            "ref": .string("100:0:101:42"),
            "peer_id": .string("200")
        ])
        let forwardPreviewContext = self.makeContext(toolName: forwardTool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: forwardPolicy)
        guard let forwardPreview = await self.preview(forwardTool, arguments: forwardArguments, context: forwardPreviewContext) else {
            return XCTFail("forward preview missing")
        }
        XCTAssertEqual(forwardPreview.chatTitle, "Получатели")
        XCTAssertEqual(forwardPreview.fullText, "Привет")
        XCTAssertTrue(forwardPreview.sourceDescription?.contains("Саша") == true)
        XCTAssertTrue(forwardPreview.targetBinding.contains("kind=10:tg_forward"))
        XCTAssertTrue(forwardPreview.targetBinding.contains("source=12:100:0:101:42"))
        let forwardApproved = self.makeApproved(tool: forwardTool, arguments: forwardArguments, targetBinding: forwardPreview.targetBinding)
        let forwardContext = self.makeContext(toolName: forwardTool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: forwardPolicy, approvedEffect: forwardApproved)
        let forwardResult = await forwardTool.execute(arguments: forwardArguments, context: forwardContext)
        XCTAssertEqual(forwardResult.status, .ok)
        XCTAssertEqual(environment.actions.count("forwardMessage"), 1)
        XCTAssertEqual(environment.actions.forwardRequests.first, RayTelegramForwardRequest(source: self.ref(), destination: RayTelegramChatRef(accountID: self.accountID, peerID: 200, threadID: nil)))

        // Delete two own messages; mixed threads are rejected before any call.
        let deleteTool = try XCTUnwrap(tools["tg_delete"])
        let deleteArguments = RayJSONValue.object(["refs": .array([.string("100:0:102:42"), .string("100:0:103:42")])])
        let deletePreviewContext = self.makeContext(toolName: deleteTool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy)
        guard let deletePreview = await self.preview(deleteTool, arguments: deleteArguments, context: deletePreviewContext) else {
            return XCTFail("delete preview missing")
        }
        XCTAssertTrue(deletePreview.sourceDescription?.contains("100:0:102:42") == true)
        XCTAssertTrue(deletePreview.sourceDescription?.contains("100:0:103:42") == true)
        XCTAssertTrue(deletePreview.consequences.contains("Будут удалены ваши сообщения"))
        let deleteApproved = self.makeApproved(tool: deleteTool, arguments: deleteArguments, targetBinding: deletePreview.targetBinding)
        let deleteContext = self.makeContext(toolName: deleteTool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy, approvedEffect: deleteApproved)
        let deleteResult = await deleteTool.execute(arguments: deleteArguments, context: deleteContext)
        XCTAssertEqual(deleteResult.status, .ok)
        XCTAssertEqual(environment.actions.count("deleteMessages"), 1)
        XCTAssertEqual(environment.actions.deleteRequests.first?.messages, [ownRef, ownRef2])
        let mixedThreads = RayJSONValue.object(["refs": .array([.string("100:0:102:42"), .string("100:0:103:43")])])
        let mixedThreadsPreview = await self.preview(deleteTool, arguments: mixedThreads, context: deletePreviewContext)
        XCTAssertNil(mixedThreadsPreview)
        let mixedThreadsResult = await deleteTool.execute(arguments: mixedThreads, context: deletePreviewContext)
        XCTAssertEqual(mixedThreadsResult.status, .error)
        XCTAssertEqual(environment.actions.count("deleteMessages"), 1)

        // Archive/unarchive a non-current allowed chat.
        let archivePolicy = self.policy(allowedPeerIDs: [200])
        let archiveTool = try XCTUnwrap(tools["tg_archive"])
        let archiveArguments = RayJSONValue.object(["peer_id": .string("200"), "archived": .bool(true)])
        let archivePreviewContext = self.makeContext(toolName: archiveTool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: archivePolicy)
        guard let archivePreview = await self.preview(archiveTool, arguments: archiveArguments, context: archivePreviewContext) else {
            return XCTFail("archive preview missing")
        }
        XCTAssertTrue(archivePreview.consequences.contains("перемещён в архив"))
        let archiveApproved = self.makeApproved(tool: archiveTool, arguments: archiveArguments, targetBinding: archivePreview.targetBinding)
        let archiveContext = self.makeContext(toolName: archiveTool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: archivePolicy, approvedEffect: archiveApproved)
        let archiveResult = await archiveTool.execute(arguments: archiveArguments, context: archiveContext)
        XCTAssertEqual(archiveResult.status, .ok)
        XCTAssertEqual(environment.actions.count("setArchived"), 1)
        XCTAssertEqual(environment.actions.archiveRequests.first, RayTelegramChatStateRequest(chat: RayTelegramChatRef(accountID: self.accountID, peerID: 200, threadID: nil), value: true))

        // Pin a readable message.
        let pinTool = try XCTUnwrap(tools["tg_pin"])
        let pinArguments = RayJSONValue.object(["ref": .string("100:0:101:42"), "pinned": .bool(true)])
        let pinPreviewContext = self.makeContext(toolName: pinTool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy)
        guard let pinPreview = await self.preview(pinTool, arguments: pinArguments, context: pinPreviewContext) else {
            return XCTFail("pin preview missing")
        }
        XCTAssertTrue(pinPreview.consequences.contains("будет закреплено"))
        let pinApproved = self.makeApproved(tool: pinTool, arguments: pinArguments, targetBinding: pinPreview.targetBinding)
        let pinContext = self.makeContext(toolName: pinTool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy, approvedEffect: pinApproved)
        let pinResult = await pinTool.execute(arguments: pinArguments, context: pinContext)
        XCTAssertEqual(pinResult.status, .ok)
        XCTAssertEqual(environment.actions.count("setPinned"), 1)
        XCTAssertEqual(environment.actions.pinRequests.first, RayTelegramPinRequest(message: self.ref(), pinned: true))

        // Mute the current forum topic.
        let muteTool = try XCTUnwrap(tools["tg_mute"])
        let muteArguments = RayJSONValue.object(["peer_id": .string("100"), "thread_id": .string("42"), "muted": .bool(true)])
        let mutePreviewContext = self.makeContext(toolName: muteTool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy)
        guard let mutePreview = await self.preview(muteTool, arguments: muteArguments, context: mutePreviewContext) else {
            return XCTFail("mute preview missing")
        }
        XCTAssertTrue(mutePreview.consequences.contains("отключены"))
        let muteApproved = self.makeApproved(tool: muteTool, arguments: muteArguments, targetBinding: mutePreview.targetBinding)
        let muteContext = self.makeContext(toolName: muteTool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy, approvedEffect: muteApproved)
        let muteResult = await muteTool.execute(arguments: muteArguments, context: muteContext)
        XCTAssertEqual(muteResult.status, .ok)
        XCTAssertEqual(environment.actions.count("setMuted"), 1)
        XCTAssertEqual(environment.actions.muteRequests.first, RayTelegramChatStateRequest(chat: RayTelegramChatRef(accountID: self.accountID, peerID: 100, threadID: 42), value: true))
    }

    // MARK: - Result mapping helpers

    func testToolResultStatusMappingAndBindingNeverContainsText() {
        XCTAssertEqual(RGRayActionResult.status(for: .cancelled), .interrupted)
        XCTAssertEqual(RGRayActionResult.status(for: .protected(reason: "x")), .denied)
        XCTAssertEqual(RGRayActionResult.status(for: .forbidden("x")), .denied)
        XCTAssertEqual(RGRayActionResult.status(for: .ambiguous("x")), .denied)
        XCTAssertEqual(RGRayActionResult.status(for: .noSelection), .denied)
        XCTAssertEqual(RGRayActionResult.status(for: .unsupported("x")), .unavailable)
        XCTAssertEqual(RGRayActionResult.status(for: .notFound), .error)
        XCTAssertEqual(RGRayActionResult.status(for: .unavailable), .error)
        XCTAssertEqual(RGRayActionResult.status(for: .network("x")), .error)
        XCTAssertEqual(RGRayActionResult.status(for: .failed("x")), .error)

        let text = "секретный текст сообщения"
        let binding = RGRayActionBinding.make(
            effectKind: "tg_reply",
            accountID: self.accountID,
            peerID: 100,
            threadID: 42,
            replyTo: self.ref(),
            draftVersion: "v1"
        )
        XCTAssertTrue(binding.contains("kind=8:tg_reply"))
        XCTAssertTrue(binding.contains("account=2:42"))
        XCTAssertTrue(binding.contains("thread=2:42"))
        XCTAssertTrue(binding.contains("reply=12:100:0:101:42"))
        XCTAssertTrue(binding.contains("draft=2:v1"))
        XCTAssertFalse(binding.contains(text))
        XCTAssertEqual(RGRayActionLink.modelLink(for: self.ref()), "[[tg:100:0:101:42]]")
        XCTAssertEqual(RGRayActionLink.modelLink(for: self.ref(threadID: nil)), "[[tg:100:0:101]]")
    }

    // MARK: - Stage 07 audit regression helpers

    func testForumThreadMatchingAndMessageTopicDenialRejectMismatchedTopics() {
        // Forum topics must match exactly; a missing stored topic is the general topic (1), not any topic.
        XCTAssertTrue(RGRayActionThread.matches(storedThreadID: nil, referenceThreadID: nil, chatThreadID: nil, isForum: true))
        XCTAssertTrue(RGRayActionThread.matches(storedThreadID: 1, referenceThreadID: nil, chatThreadID: nil, isForum: true))
        XCTAssertTrue(RGRayActionThread.matches(storedThreadID: nil, referenceThreadID: 1, chatThreadID: 1, isForum: true))
        XCTAssertFalse(RGRayActionThread.matches(storedThreadID: nil, referenceThreadID: 42, chatThreadID: 42, isForum: true))
        XCTAssertFalse(RGRayActionThread.matches(storedThreadID: 1, referenceThreadID: 42, chatThreadID: 42, isForum: true))
        XCTAssertFalse(RGRayActionThread.matches(storedThreadID: 42, referenceThreadID: 43, chatThreadID: 43, isForum: true))
        XCTAssertTrue(RGRayActionThread.matches(storedThreadID: 42, referenceThreadID: 42, chatThreadID: 42, isForum: true))

        // Outside forums the stored thread 1 is the channel/comment default, not a topic scope.
        XCTAssertTrue(RGRayActionThread.matches(storedThreadID: 1, referenceThreadID: nil, chatThreadID: nil, isForum: false))
        XCTAssertFalse(RGRayActionThread.matches(storedThreadID: 1, referenceThreadID: 42, chatThreadID: 42, isForum: false))
        XCTAssertFalse(RGRayActionThread.matches(storedThreadID: 42, referenceThreadID: nil, chatThreadID: nil, isForum: false))
        XCTAssertTrue(RGRayActionThread.matches(storedThreadID: 42, referenceThreadID: 42, chatThreadID: 42, isForum: false))

        let noThreadRef = self.ref(threadID: nil)
        let generalMessage = self.textMessage(noThreadRef)
        XCTAssertNil(RGRayActionPolicy.messageDenial(generalMessage, ref: noThreadRef, requireOwn: false))

        let topicRef = self.ref(threadID: 42)
        let topicMessage = self.textMessage(topicRef)
        XCTAssertNil(RGRayActionPolicy.messageDenial(topicMessage, ref: topicRef, requireOwn: false))

        let forgedNoThread = RayTelegramMessage(
            ref: noThreadRef,
            authorID: 777,
            authorName: "Саша",
            isOutgoing: false,
            isOwn: false,
            date: Date(timeIntervalSince1970: 1_700_000_000),
            editDate: nil,
            kind: .text,
            text: "Привет",
            caption: nil,
            mediaDescription: nil,
            replyTo: nil,
            forumTopicID: 42,
            isUnread: false,
            isUnavailable: false,
            isDeleted: false,
            isService: false,
            isAlbum: false,
            albumID: nil,
            hasProtectedContent: false,
            isPaid: false,
            restrictions: []
        )
        XCTAssertEqual(RGRayActionPolicy.messageDenial(forgedNoThread, ref: noThreadRef, requireOwn: false), .forbidden("message belongs to another thread"))

        // Opposite substitution: the reference claims topic 42 while the message is in the general topic.
        let generalNoTopic = RayTelegramMessage(
            ref: topicRef,
            authorID: 777,
            authorName: "Саша",
            isOutgoing: false,
            isOwn: false,
            date: Date(timeIntervalSince1970: 1_700_000_000),
            editDate: nil,
            kind: .text,
            text: "Привет",
            caption: nil,
            mediaDescription: nil,
            replyTo: nil,
            forumTopicID: nil,
            isUnread: false,
            isUnavailable: false,
            isDeleted: false,
            isService: false,
            isAlbum: false,
            albumID: nil,
            hasProtectedContent: false,
            isPaid: false,
            restrictions: []
        )
        XCTAssertEqual(RGRayActionPolicy.messageDenial(generalNoTopic, ref: topicRef, requireOwn: false), .forbidden("message belongs to another thread"))

        // Forum general topic may be represented as nil or 1 across chat and reply references.
        XCTAssertNil(RGRayActionPolicy.replyThreadDenial(reply: self.ref(threadID: 1), peerID: 100, threadID: nil, isForum: true))
        XCTAssertNil(RGRayActionPolicy.replyThreadDenial(reply: self.ref(threadID: nil), peerID: 100, threadID: 1, isForum: true))
        XCTAssertNotNil(RGRayActionPolicy.replyThreadDenial(reply: self.ref(threadID: 1), peerID: 100, threadID: nil, isForum: false))
    }

    func testEffectKeyParserRoundTripsStorageKeyAndRejectsMalformedKeys() {
        let key = RayEffectKey(
            operationID: RayOperationID("op-real"),
            effectKind: "tg_reply",
            targetBinding: RGRayActionBinding.make(effectKind: "tg_reply", accountID: self.accountID, peerID: 100, threadID: 42, replyTo: self.ref()),
            argumentsDigest: "digest-1"
        )
        let parsed = RGRayEffectKeyParser.parse(key.storageKey)
        XCTAssertEqual(parsed?.operationID, "op-real")
        XCTAssertEqual(parsed?.effectKind, "tg_reply")
        XCTAssertEqual(parsed?.targetBinding, key.targetBinding)
        XCTAssertEqual(parsed?.argumentsDigest, "digest-1")

        XCTAssertNil(RGRayEffectKeyParser.parse(""))
        XCTAssertNil(RGRayEffectKeyParser.parse("1:a2:bc"))
        XCTAssertNil(RGRayEffectKeyParser.parse("0:"))
        XCTAssertNil(RGRayEffectKeyParser.parse(key.storageKey + "x"))
        XCTAssertNil(RGRayEffectKeyParser.parse("5:abc"))
        XCTAssertNil(RGRayEffectKeyParser.parse("7:op-real"))
        let extraEmpty = key.storageKey + "0:"
        XCTAssertNil(RGRayEffectKeyParser.parse(extraEmpty))
        let leadingZero = key.storageKey.replacingOccurrences(of: "7:op-real", with: "07:op-real")
        XCTAssertNil(RGRayEffectKeyParser.parse(leadingZero))
    }

    func testCanonicalSendArgumentsDigestMatchesValidatedToolArguments() throws {
        let sendWithThread = RayJSONValue.object([
            "peer_id": .string("100"),
            "thread_id": .string("42"),
            "text": .string("Сообщение в чат")
        ])
        XCTAssertEqual(
            RGRayActionSendArguments.digest(peerID: 100, threadID: 42, replyTo: nil, text: "Сообщение в чат", scheduleAt: nil),
            try RayArgumentDigest.make(sendWithThread)
        )

        let sendWithoutThread = RayJSONValue.object([
            "peer_id": .string("-100200300"),
            "text": .string("Без темы")
        ])
        XCTAssertEqual(
            RGRayActionSendArguments.digest(peerID: -100200300, threadID: nil, replyTo: nil, text: "Без темы", scheduleAt: nil),
            try RayArgumentDigest.make(sendWithoutThread)
        )

        let replyArguments = self.replyArguments()
        XCTAssertEqual(
            RGRayActionSendArguments.digest(peerID: 100, threadID: 42, replyTo: self.ref(), text: "Ответ по пятнице", scheduleAt: nil),
            try RayArgumentDigest.make(replyArguments)
        )

        let scheduleArguments = RayJSONValue.object([
            "peer_id": .string("100"),
            "thread_id": .string("42"),
            "reply_to": .string("100:0:101:42"),
            "text": .string("Пятница"),
            "schedule_at": .string("1800000000")
        ])
        XCTAssertEqual(
            RGRayActionSendArguments.digest(peerID: 100, threadID: 42, replyTo: self.ref(), text: "Пятница", scheduleAt: 1_800_000_000),
            try RayArgumentDigest.make(scheduleArguments)
        )

        XCTAssertNotEqual(
            RGRayActionSendArguments.digest(peerID: 100, threadID: 42, replyTo: self.ref(), text: "Пятница", scheduleAt: 1_800_000_000),
            try RayArgumentDigest.make(.object([
                "peer_id": .string("100"),
                "thread_id": .string("42"),
                "reply_to": .string("100:0:101:42"),
                "text": .string("Другой текст"),
                "schedule_at": .string("1800000000")
            ]))
        )
    }

    func testDraftFingerprintCoversFormattingReplyAndAuxiliaryDraftState() {
        let empty = RGRayDraftStateFingerprint(
            text: "",
            composeJSON: "compose",
            composeIsPlainText: true,
            composeDisableUrlPreviewsJSON: "W10=",
            replyJSON: nil,
            editJSON: nil,
            forwardMessageIdsJSON: nil,
            forwardOptionsJSON: nil,
            mediaDraftJSON: nil,
            silentPosting: false,
            sendMessageEffect: nil,
            postSuggestionJSON: nil
        )
        XCTAssertFalse(empty.hasContent)

        let plain = RGRayDraftStateFingerprint(
            text: "Черновик",
            composeJSON: "compose-plain",
            composeIsPlainText: true,
            composeDisableUrlPreviewsJSON: "W10=",
            replyJSON: nil,
            editJSON: nil,
            forwardMessageIdsJSON: nil,
            forwardOptionsJSON: nil,
            mediaDraftJSON: nil,
            silentPosting: false,
            sendMessageEffect: nil,
            postSuggestionJSON: nil
        )
        let withReply = RGRayDraftStateFingerprint(
            text: "Черновик",
            composeJSON: "compose-plain",
            composeIsPlainText: true,
            composeDisableUrlPreviewsJSON: "W10=",
            replyJSON: "reply-quote",
            editJSON: nil,
            forwardMessageIdsJSON: nil,
            forwardOptionsJSON: nil,
            mediaDraftJSON: nil,
            silentPosting: false,
            sendMessageEffect: nil,
            postSuggestionJSON: nil
        )
        let formatted = RGRayDraftStateFingerprint(
            text: "Черновик",
            composeJSON: "compose-formatted",
            composeIsPlainText: false,
            composeDisableUrlPreviewsJSON: "W10=",
            replyJSON: nil,
            editJSON: nil,
            forwardMessageIdsJSON: nil,
            forwardOptionsJSON: nil,
            mediaDraftJSON: nil,
            silentPosting: false,
            sendMessageEffect: nil,
            postSuggestionJSON: nil,
            hasUnsafeContent: true
        )
        XCTAssertTrue(plain.hasContent)
        XCTAssertTrue(withReply.hasContent)
        XCTAssertTrue(formatted.hasContent)
        XCTAssertTrue(formatted.hasUnsafeContent)
        XCTAssertNotEqual(plain.digest(), withReply.digest())
        XCTAssertNotEqual(plain.digest(), formatted.digest())
        XCTAssertFalse(plain.digest().contains("Черновик"), "digest must not expose raw draft text")
    }

    func testReactionWorksWithoutSendMessagePermissionWhileSendingIsDenied() async throws {
        let environment = self.defaultEnvironment()
        environment.reader.chatInfoResults[100] = .success(self.chatInfo(canSendMessages: false))
        let tools = self.toolMap(actions: environment.actions, reader: environment.reader)
        let contextSnapshot = self.snapshot()
        let policy = self.policy()
        let reactTool = try XCTUnwrap(tools["tg_react"])
        let arguments = RayJSONValue.object(["ref": .string("100:0:101:42"), "reaction": .string("🔥")])
        let previewContext = self.makeContext(toolName: reactTool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy)
        guard let preview = await self.preview(reactTool, arguments: arguments, context: previewContext) else {
            return XCTFail("reaction preview must work without send-message permission")
        }
        let approved = self.makeApproved(tool: reactTool, arguments: arguments, targetBinding: preview.targetBinding)
        let executeContext = self.makeContext(toolName: reactTool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy, approvedEffect: approved)
        let result = await reactTool.execute(arguments: arguments, context: executeContext)
        XCTAssertEqual(result.status, .ok)
        XCTAssertEqual(environment.actions.count("setReaction"), 1)

        let sendTool = try XCTUnwrap(tools["tg_send"])
        let sendArguments = self.sendArguments()
        let sendPreviewContext = self.makeContext(toolName: sendTool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy)
        let sendPreview = await self.preview(sendTool, arguments: sendArguments, context: sendPreviewContext)
        XCTAssertNil(sendPreview)
        let sendApproved = self.makeApproved(tool: sendTool, arguments: sendArguments, targetBinding: "unavailable-preview")
        let sendExecuteContext = self.makeContext(toolName: sendTool.definition.name, contextSnapshot: contextSnapshot, contextPolicy: policy, approvedEffect: sendApproved)
        let sendResult = await sendTool.execute(arguments: sendArguments, context: sendExecuteContext)
        XCTAssertEqual(sendResult.status, .denied)
        XCTAssertEqual(environment.actions.count("sendMessage"), 0)
    }
}
