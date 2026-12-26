import Foundation
import XCTest
import RayContracts

// Host tests of the twelve read tools against a recording mock reader. They verify schemas,
// policy gates, protection checks, strict Int64 parsing, topic scope, time-zone filtering,
// sanitization, citation links and cancellation without any Telegram dependency.

final class RGRayMockReader: RayTelegramReading, @unchecked Sendable {
    let accountID = RayAccountID("100")

    var calls: [String] = []
    var cancelInMethods = Set<String>()

    var currentChatResult: RayTelegramCurrentChat?
    var selectionResult = RayTelegramSelection(currentChat: nil, currentThreadID: nil, selectedMessages: [], draftText: nil, draftDigest: nil)
    var chatInfoResults: [Int64: Result<RayTelegramChatInfo, RayTelegramError>] = [:]
    var protectionResults: [Int64: RayTelegramChatProtection] = [:]
    var readMessagesResult: [RayTelegramMessageRead] = []
    var historyResult: Result<RayTelegramHistoryPage, RayTelegramError> = .failure(.unavailable)
    var searchResult: Result<RayTelegramSearchResponse, RayTelegramError> = .failure(.unavailable)
    var messageContextResult: Result<RayTelegramMessageContext, RayTelegramError> = .failure(.unavailable)
    var chatListResult: Result<RayTelegramChatListPage, RayTelegramError> = .failure(.unavailable)
    var searchChatsResult: Result<[RayTelegramChatInfo], RayTelegramError> = .failure(.unavailable)
    var unreadResult: Result<RayTelegramHistoryPage, RayTelegramError> = .failure(.unavailable)
    var digestChats: [Int64: RayTelegramChatInfo] = [:]
    var folderResult: Result<Set<Int64>, RayTelegramError> = .failure(.notFound)
    var activityTargets: [RayTelegramChatRef] = []
    var mentions = Set<RayTelegramMessageRef>()
    var myMessagesResult: Result<[RayTelegramMessage], RayTelegramError> = .failure(.unavailable)
    var membersResult: Result<[RayTelegramMember], RayTelegramError> = .failure(.unavailable)

    var readMessageRequests: [[RayTelegramMessageRef]] = []
    var historyRequests: [RayTelegramHistoryRequest] = []
    var searchRequests: [RayTelegramSearchRequest] = []
    var contextRequests: [(ref: RayTelegramMessageRef, before: Int, after: Int)] = []
    var listChatsRequests: [(limit: Int, offset: Int)] = []
    var searchChatsRequests: [(query: String, limit: Int)] = []
    var unreadRequests: [(chats: [RayTelegramChatRef]?, limit: Int)] = []
    var myMessagesRequests: [(chat: RayTelegramChatRef, threadID: Int64?, limit: Int)] = []
    var membersRequests: [(chat: RayTelegramChatRef, limit: Int)] = []

    private func record(_ name: String) {
        self.calls.append(name)
        if self.cancelInMethods.contains(name) {
            withUnsafeCurrentTask { task in
                task?.cancel()
            }
        }
    }

    func currentChat() async -> RayTelegramCurrentChat? {
        self.record("currentChat")
        return self.currentChatResult
    }

    func selectedMessages() async -> RayTelegramSelection {
        self.record("selectedMessages")
        return self.selectionResult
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
        self.readMessageRequests.append(refs)
        return self.readMessagesResult
    }

    func chatHistory(_ request: RayTelegramHistoryRequest) async -> Result<RayTelegramHistoryPage, RayTelegramError> {
        self.record("chatHistory")
        self.historyRequests.append(request)
        return self.historyResult
    }

    func searchMessages(_ request: RayTelegramSearchRequest) async -> Result<RayTelegramSearchResponse, RayTelegramError> {
        self.record("searchMessages")
        self.searchRequests.append(request)
        return self.searchResult
    }

    func messageContext(for ref: RayTelegramMessageRef, before: Int, after: Int) async -> Result<RayTelegramMessageContext, RayTelegramError> {
        self.record("messageContext")
        self.contextRequests.append((ref, before, after))
        return self.messageContextResult
    }

    func listChats(limit: Int, offset: Int) async -> Result<RayTelegramChatListPage, RayTelegramError> {
        self.record("listChats")
        self.listChatsRequests.append((limit, offset))
        return self.chatListResult
    }

    func searchChats(query: String, limit: Int) async -> Result<[RayTelegramChatInfo], RayTelegramError> {
        self.record("searchChats")
        self.searchChatsRequests.append((query, limit))
        return self.searchChatsResult
    }

    func unreadMessages(chats: [RayTelegramChatRef]?, limit: Int) async -> Result<RayTelegramHistoryPage, RayTelegramError> {
        self.record("unreadMessages")
        self.unreadRequests.append((chats, limit))
        return self.unreadResult
    }

    func myRecentMessages(chat: RayTelegramChatRef, threadID: Int64?, limit: Int) async -> Result<[RayTelegramMessage], RayTelegramError> {
        self.record("myRecentMessages")
        self.myMessagesRequests.append((chat, threadID, limit))
        return self.myMessagesResult
    }

    func members(of chat: RayTelegramChatRef, limit: Int) async -> Result<[RayTelegramMember], RayTelegramError> {
        self.record("members")
        self.membersRequests.append((chat, limit))
        return self.membersResult
    }
}

extension RGRayMockReader: RGRayUnreadBatchReading, RGRayActivityReading, RGRayFolderReading {
    func folderPeers(named name: String) async -> Result<Set<Int64>, RayTelegramError> {
        self.record("folderPeers")
        return self.folderResult
    }

    func activity(chats: [RayTelegramChatRef], filter: RGRayActivityFilter, limit: Int) async -> Result<RGRayUnreadBatch, RayTelegramError> {
        self.record("activity")
        self.activityTargets = chats
        return self.historyResult.map { RGRayUnreadBatch(page: $0, chats: self.digestChats, mentions: []) }
    }

    func unreadBatch(chats: [RayTelegramChatRef]?, limit: Int) async -> Result<RGRayUnreadBatch, RayTelegramError> {
        let result = await self.unreadMessages(chats: chats, limit: limit)
        return result.map { page in
            RGRayUnreadBatch(page: page, chats: self.digestChats, mentions: self.mentions)
        }
    }
}

final class RGRayReadToolsTests: XCTestCase {
    private let account = RayAccountID("100")
    private let moscow = TimeZone(secondsFromGMT: 3 * 3600)!
    private let inRange = Date(timeIntervalSince1970: 1_796_979_600.0) // 2026-12-11 12:00 +03:00
    private let afterRange = Date(timeIntervalSince1970: 1_797_066_000.0) // 2026-12-12 12:00 +03:00

    // MARK: Helpers

    private func makeChat(peerID: Int64 = 100, title: String = "Проект", protection: RayTelegramChatProtection = .open, canReadHistory: Bool = true, isCurrent: Bool? = nil) -> RayTelegramChatInfo {
        return RayTelegramChatInfo(peerID: peerID, type: .supergroup, title: title, username: "project", isForum: true, unreadCount: 2, canReadHistory: canReadHistory, protection: protection, isCurrent: isCurrent ?? (peerID == 100))
    }

    private func makeSnapshot(currentPeerID: Int64? = 100, threadID: Int64? = 42, selected: [RayTelegramMessageRef] = [], chat: RayTelegramChatInfo? = nil) -> RayClientContextSnapshot {
        let current = chat ?? currentPeerID.map { self.makeChat(peerID: $0) }
        return RayClientContextSnapshot(accountID: self.account, capabilityGeneration: 1, currentChat: current, currentThreadID: threadID, selectedMessages: selected, draftDigest: "digest", capturedAt: Date(timeIntervalSince1970: 1_796_900_000), accessRevision: 1)
    }

    private func makeContext(snapshot: RayClientContextSnapshot? = nil, policy: RayAccessPolicy? = nil, timeZone: TimeZone? = nil, allowContextTransfer: Bool = true) -> RayToolExecutionContext {
        let resolvedSnapshot = snapshot ?? self.makeSnapshot()
        var resolvedPolicy = policy ?? RayAccessPolicy(allowCurrentChat: true, allowedPeerIDs: [200], allowSearchOutsideCurrentChat: false)
        resolvedPolicy.allowContextTransfer = allowContextTransfer
        return RayToolExecutionContext(
            accountID: self.account,
            sessionID: RaySessionID("session-1"),
            turnID: RayTurnID("turn-1"),
            operationID: RayOperationID("op-1"),
            model: "model",
            messageCount: 0,
            iteration: 0,
            authorization: RayAuthorization(allowedToolNames: [], allowedOrigins: [.owner, .telegram], allowNetwork: true),
            accessPolicy: resolvedPolicy,
            clientContext: resolvedSnapshot,
            now: Date(timeIntervalSince1970: 1_796_979_600.0),
            timeZone: timeZone ?? self.moscow,
            locale: Locale(identifier: "en_US_POSIX")
        )
    }

    private func ref(_ messageID: Int32, peerID: Int64 = 100, threadID: Int64? = 42, namespace: Int32 = 0, account: RayAccountID? = nil) -> RayTelegramMessageRef {
        return RayTelegramMessageRef(accountID: account ?? self.account, peerID: peerID, namespace: namespace, messageID: messageID, threadID: threadID)
    }

    private func makeMessage(_ ref: RayTelegramMessageRef, text: String? = "текст", authorID: Int64? = 7, authorName: String? = "Саша", date: Date? = nil, outgoing: Bool = false, topicID: Int64? = 42, unread: Bool = true, paid: Bool = false, restrictions: [String] = [], service: Bool = false, deleted: Bool = false, unavailable: Bool = false, protectedContent: Bool = false, kind: RayTelegramMessageKind = .text, replyTo: RayTelegramMessageRef? = nil, albumID: String? = nil, isAlbum: Bool = false) -> RayTelegramMessage {
        return RayTelegramMessage(
            ref: ref,
            authorID: authorID,
            authorName: authorName,
            isOutgoing: outgoing,
            isOwn: outgoing,
            date: date ?? self.inRange,
            kind: kind,
            text: text,
            replyTo: replyTo,
            forumTopicID: topicID,
            isUnread: unread,
            isUnavailable: unavailable,
            isDeleted: deleted,
            isService: service,
            isAlbum: isAlbum,
            albumID: albumID,
            hasProtectedContent: protectedContent,
            isPaid: paid,
            restrictions: restrictions
        )
    }

    private func tool(_ name: String, reader: RGRayMockReader) -> RayTool {
        let tools = RGRayReadTools.make(reader: reader)
        guard let tool = tools.first(where: { $0.definition.name == name }) else {
            fatalError("missing tool \(name)")
        }
        return tool
    }

    private func output(_ result: RayToolResult) -> [String: RayJSONValue] {
        return RayJSONValue.object(fromJSONString: result.output) ?? [:]
    }

    private func resultMessage(_ result: RayToolResult, index: Int = 0, key: String = "messages") -> [String: RayJSONValue]? {
        guard case let .array(items)? = self.output(result)[key], index < items.count, let object = items[index].objectValue else {
            return nil
        }
        return object
    }

    private func resultKeys(_ result: RayToolResult, key: String) -> [String] {
        guard case let .array(items)? = self.output(result)[key] else { return [] }
        return items.compactMap { $0.objectValue?["ref"]?.stringValue }
    }

    // MARK: Definitions and schema

    func testFactoryProvidesTwelveReadToolsWithLocalReadEffect() {
        let reader = RGRayMockReader()
        let tools = RGRayReadTools.make(reader: reader)
        let names = Set(tools.map(\.definition.name))
        let expected: Set<String> = [
            "tg_current_chat", "tg_selected_messages", "tg_chat_info", "tg_read_messages",
            "tg_history", "tg_search", "tg_message_context", "tg_list_chats",
            "tg_search_chats", "tg_unread", "tg_my_messages", "tg_members"
        ]
        XCTAssertEqual(names, expected)
        XCTAssertEqual(tools.count, expected.count)
        for tool in tools {
            XCTAssertEqual(tool.definition.effectClass, .localRead)
            XCTAssertEqual(tool.definition.confirmationPolicy, .none)
            XCTAssertEqual(tool.definition.access, .owner)
            XCTAssertFalse(tool.definition.requiresConfirmation)
            XCTAssertFalse(tool.definition.description.isEmpty)
            XCTAssertFalse(tool.definition.consequences.isEmpty)
            XCTAssertLessThanOrEqual(tool.definition.outputLimit, 8_000)
        }
    }

    func testSchemaRejectsUnknownAndWrongTypedArguments() async {
        let reader = RGRayMockReader()
        let context = self.makeContext()
        let history = self.tool("tg_history", reader: reader)
        let wrongType = await history.execute(arguments: .object(["limit": .string("5")]), context: context)
        XCTAssertEqual(wrongType.status, .error)
        let unknown = await history.execute(arguments: .object(["unknown": .string("x")]), context: context)
        XCTAssertEqual(unknown.status, .error)
        let read = self.tool("tg_read_messages", reader: reader)
        let wrongRefs = await read.execute(arguments: .object(["refs": .string("100:0:1")]), context: context)
        XCTAssertEqual(wrongRefs.status, .error)
        XCTAssertTrue(reader.calls.isEmpty)
    }

    func testEnabledToolsFilterIsEnforcedBeforeReader() async {
        let reader = RGRayMockReader()
        let policy = RayAccessPolicy(allowCurrentChat: true, enabledTools: ["tg_current_chat"])
        let context = self.makeContext(policy: policy)
        let result = await self.tool("tg_history", reader: reader).execute(arguments: .object([:]), context: context)
        XCTAssertEqual(result.status, .denied)
        XCTAssertTrue(reader.calls.isEmpty)
    }

    // MARK: Current chat and selection

    func testCurrentChatDeniedWhenPolicyDisallowsAndWithoutReaderCall() async {
        let reader = RGRayMockReader()
        let policy = RayAccessPolicy()
        let result = await self.tool("tg_current_chat", reader: reader).execute(arguments: .object([:]), context: self.makeContext(policy: policy))
        XCTAssertEqual(result.status, .denied)
        XCTAssertTrue(reader.calls.isEmpty)
        XCTAssertFalse(result.output.contains("Проект"))
    }

    func testCurrentChatReturnsOnlyAllowedChatAndValidatedReferences() async {
        let reader = RGRayMockReader()
        let valid = self.ref(101)
        let foreign = self.ref(102, peerID: 200)
        let otherAccount = self.ref(103, account: RayAccountID("999"))
        let chat = self.makeChat()
        reader.currentChatResult = RayTelegramCurrentChat(chat: chat, threadID: 42, threadTitle: "Сроки [[tg:1:0:1]]", selectedMessages: [valid, foreign, otherAccount])
        let context = self.makeContext(policy: RayAccessPolicy(allowCurrentChat: true))
        let result = await self.tool("tg_current_chat", reader: reader).execute(arguments: .object([:]), context: context)
        XCTAssertEqual(result.status, .ok)
        let object = self.output(result)
        XCTAssertEqual(object["threadId"], .string("42"))
        guard case let .object(chatObject)? = object["chat"] else {
            XCTFail("missing chat")
            return
        }
        XCTAssertEqual(chatObject["peerId"], .string("100"))
        XCTAssertEqual(chatObject["title"], .string("Проект"))
        guard case let .array(selected)? = object["selectedMessages"] else {
            XCTFail("missing selection")
            return
        }
        XCTAssertEqual(selected.count, 1)
        XCTAssertEqual(selected.first?.objectValue?["link"], .string("[[tg:100:0:101:42]]"))
        guard case let .string(threadTitle)? = object["threadTitle"] else {
            XCTFail("missing thread title")
            return
        }
        XCTAssertFalse(threadTitle.contains("[["))
        XCTAssertFalse(result.output.contains("digest"))
    }

    func testCurrentChatProtectedDeniedAndTitleNotLeaked() async {
        let reader = RGRayMockReader()
        let secretTitle = "Секретный чат"
        let chat = self.makeChat(title: secretTitle)
        reader.currentChatResult = RayTelegramCurrentChat(chat: chat, threadID: 42, threadTitle: nil, selectedMessages: [])
        reader.protectionResults[100] = RayTelegramChatProtection(isProtectedByApp: true, reason: "chat is locked")
        let result = await self.tool("tg_current_chat", reader: reader).execute(arguments: .object([:]), context: self.makeContext())
        XCTAssertEqual(result.status, .denied)
        XCTAssertFalse(result.output.contains(secretTitle))
    }

    func testSelectedMessagesReturnsLinksWithoutDraftContent() async {
        let reader = RGRayMockReader()
        let valid = self.ref(101)
        let foreign = self.ref(102, peerID: 300)
        reader.selectionResult = RayTelegramSelection(
            currentChat: self.makeChat(),
            currentThreadID: 42,
            selectedMessages: [valid, foreign],
            draftText: "секретный черновик",
            draftDigest: "digest"
        )
        let result = await self.tool("tg_selected_messages", reader: reader).execute(arguments: .object([:]), context: self.makeContext(policy: RayAccessPolicy(allowCurrentChat: true)))
        XCTAssertEqual(result.status, .ok)
        XCTAssertEqual(self.resultKeys(result, key: "selectedMessages"), ["100:0:101:42"])
        XCTAssertEqual(self.output(result)["hasDraft"], .bool(true))
        XCTAssertFalse(result.output.contains("секретный черновик"))
        XCTAssertFalse(result.output.contains("\"draftDigest\""))
    }

    func testSelectedMessagesDeniedForProtectedChat() async {
        let reader = RGRayMockReader()
        reader.selectionResult = RayTelegramSelection(
            currentChat: self.makeChat(title: "Секрет", protection: RayTelegramChatProtection(isSecretChat: true, reason: "secret chat")),
            currentThreadID: nil,
            selectedMessages: [self.ref(101, threadID: nil)],
            draftText: nil,
            draftDigest: nil
        )
        let result = await self.tool("tg_selected_messages", reader: reader).execute(arguments: .object([:]), context: self.makeContext(policy: RayAccessPolicy(allowCurrentChat: true)))
        XCTAssertEqual(result.status, .denied)
        XCTAssertFalse(result.output.contains("Секрет"))
    }

    // MARK: Chat info

    func testChatInfoValidatesPeerIdAndProtection() async {
        let reader = RGRayMockReader()
        reader.chatInfoResults[100] = .success(self.makeChat())
        let context = self.makeContext(policy: RayAccessPolicy(allowCurrentChat: true, allowedPeerIDs: [200]))
        let result = await self.tool("tg_chat_info", reader: reader).execute(arguments: .object([:]), context: context)
        XCTAssertEqual(result.status, .ok)
        XCTAssertEqual(self.output(result)["threadId"], .string("42"))

        reader.calls.removeAll()
        let malformed = await self.tool("tg_chat_info", reader: reader).execute(arguments: .object(["peer_id": .string("abc")]), context: context)
        XCTAssertEqual(malformed.status, .error)
        XCTAssertTrue(reader.calls.isEmpty)

        let forbidden = await self.tool("tg_chat_info", reader: reader).execute(arguments: .object(["peer_id": .string("300")]), context: context)
        XCTAssertEqual(forbidden.status, .denied)
        XCTAssertTrue(reader.calls.isEmpty)

        // An explicitly granted peer is readable directly even without search-outside permission.
        reader.chatInfoResults[200] = .success(self.makeChat(peerID: 200, title: "Other", isCurrent: false))
        let granted = await self.tool("tg_chat_info", reader: reader).execute(arguments: .object(["peer_id": .string("200")]), context: context)
        XCTAssertEqual(granted.status, .ok)
    }

    func testChatInfoProtectedAndPeerMismatchAreDenied() async {
        let reader = RGRayMockReader()
        reader.chatInfoResults[100] = .success(self.makeChat(title: "T"))
        reader.protectionResults[100] = RayTelegramChatProtection(isHidden: true, reason: "hidden")
        let protected = await self.tool("tg_chat_info", reader: reader).execute(arguments: .object([:]), context: self.makeContext())
        XCTAssertEqual(protected.status, .denied)
        XCTAssertFalse(protected.output.contains("\"title\":\"T\""))

        reader.protectionResults[100] = .open
        reader.chatInfoResults[200] = .success(self.makeChat(peerID: 100))
        let mismatch = await self.tool("tg_chat_info", reader: reader).execute(arguments: .object(["peer_id": .string("200")]), context: self.makeContext())
        XCTAssertEqual(mismatch.status, .denied)
    }

    // MARK: Read messages

    func testReadMessagesRejectsMalformedRefsBeforeReader() async {
        let reader = RGRayMockReader()
        let result = await self.tool("tg_read_messages", reader: reader).execute(arguments: .object(["refs": .array([.string("bad")])]), context: self.makeContext())
        XCTAssertEqual(result.status, .error)
        XCTAssertTrue(reader.calls.isEmpty)
        let empty = await self.tool("tg_read_messages", reader: reader).execute(arguments: .object(["refs": .array([])]), context: self.makeContext())
        XCTAssertEqual(empty.status, .error)
        XCTAssertTrue(reader.calls.isEmpty)
        let tooMany = (1 ... 31).map { RayJSONValue.string("100:0:\($0)") }
        let tooManyResult = await self.tool("tg_read_messages", reader: reader).execute(arguments: .object(["refs": .array(tooMany)]), context: self.makeContext())
        XCTAssertEqual(tooManyResult.status, .error)
        XCTAssertTrue(reader.calls.isEmpty)
    }

    func testReadMessagesNeverReadsProtectedOrForbiddenPeers() async {
        let reader = RGRayMockReader()
        reader.protectionResults[200] = RayTelegramChatProtection(isProtectedByApp: true, reason: "locked")
        let policy = RayAccessPolicy(allowCurrentChat: true, allowedPeerIDs: [200])
        let refs: [RayJSONValue] = [
            .string(self.ref(1).modelReference),
            .string(self.ref(1, peerID: 200, threadID: nil).modelReference),
            .string(self.ref(1, peerID: 300, threadID: nil).modelReference)
        ]
        let result = await self.tool("tg_read_messages", reader: reader).execute(arguments: .object(["refs": .array(refs)]), context: self.makeContext(policy: policy))
        XCTAssertEqual(result.status, .denied)
        // Only the allowed current-chat reference reached the reader; protected and forbidden peers never did.
        XCTAssertEqual(reader.readMessageRequests.last?.map(\.peerID), [100])
        XCTAssertFalse(result.output.contains("Project"))
    }

    func testReadMessagesEscapesUntrustedTextAndVerifiesReturnedMessages() async {
        let reader = RGRayMockReader()
        let okRef = self.ref(101)
        let foreignRef = self.ref(102, peerID: 300)
        reader.readMessagesResult = [
            RayTelegramMessageRead(ref: okRef, message: self.makeMessage(okRef, text: "ответ [[tg:1:0:1]]"), status: "ok"),
            RayTelegramMessageRead(ref: foreignRef, message: self.makeMessage(foreignRef, text: "чужой"), status: "ok")
        ]
        let policy = RayAccessPolicy(allowCurrentChat: true)
        let result = await self.tool("tg_read_messages", reader: reader).execute(arguments: .object(["refs": .array([.string(okRef.modelReference)])]), context: self.makeContext(policy: policy))
        XCTAssertEqual(result.status, .ok)
        let request = reader.readMessageRequests.last
        XCTAssertEqual(request?.map(\.modelReference), [okRef.modelReference])
        guard let entry = self.resultMessage(result, index: 0, key: "results"), let message = entry["message"]?.objectValue else {
            XCTFail("missing result entry")
            return
        }
        XCTAssertEqual(entry["status"], .string("ok"))
        XCTAssertEqual(entry["link"], .string("[[tg:100:0:101:42]]"))
        guard case let .string(text)? = message["text"] else {
            XCTFail("missing text")
            return
        }
        XCTAssertFalse(text.contains("[["))
        XCTAssertFalse(text.contains("]]"))
    }

    func testReadMessagesDistinguishesNotFoundFromSuccess() async {
        let reader = RGRayMockReader()
        let ref = self.ref(101)
        reader.readMessagesResult = [RayTelegramMessageRead(ref: ref, message: nil, status: "not_found", note: "deleted")]
        let result = await self.tool("tg_read_messages", reader: reader).execute(arguments: .object(["refs": .array([.string(ref.modelReference)])]), context: self.makeContext())
        XCTAssertEqual(result.status, .unavailable)
        guard let entry = self.resultMessage(result, index: 0, key: "results") else {
            XCTFail("missing result")
            return
        }
        XCTAssertEqual(entry["status"], .string("not_found"))
    }

    func testReadMessagesKeysByFullReferenceAndRejectsOtherThread() async {
        let reader = RGRayMockReader()
        let first = self.ref(101, peerID: 200, threadID: 41)
        let second = self.ref(101, peerID: 200, threadID: 42)
        reader.readMessagesResult = [
            RayTelegramMessageRead(ref: first, message: self.makeMessage(first, text: "ветка 41", topicID: 41), status: "ok")
        ]
        let policy = RayAccessPolicy(allowCurrentChat: true, allowedPeerIDs: [200])
        let result = await self.tool("tg_read_messages", reader: reader).execute(arguments: .object([
            "refs": .array([.string(first.modelReference), .string(second.modelReference)])
        ]), context: self.makeContext(policy: policy))
        XCTAssertEqual(result.status, .ok)
        XCTAssertEqual(reader.readMessageRequests.last, [first, second])
        guard case let .array(entries)? = self.output(result)["results"] else {
            XCTFail("missing results")
            return
        }
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[0].objectValue?["status"], .string("ok"))
        XCTAssertEqual(entries[1].objectValue?["status"], .string("unavailable"))
        XCTAssertNil(entries[1].objectValue?["message"])
    }

    func testReadMessagesAcceptsThreePartRefAndDeniesWrongCurrentThread() async {
        let reader = RGRayMockReader()
        let readRef = self.ref(101, peerID: 200, threadID: 41)
        reader.readMessagesResult = [
            RayTelegramMessageRead(ref: readRef, message: self.makeMessage(readRef, text: "ok", topicID: 41), status: "ok")
        ]
        let policy = RayAccessPolicy(allowCurrentChat: true, allowedPeerIDs: [200])
        let threePart = RayTelegramMessageRef(accountID: self.account, peerID: 200, namespace: 0, messageID: 101, threadID: nil)
        let result = await self.tool("tg_read_messages", reader: reader).execute(arguments: .object([
            "refs": .array([.string(threePart.modelReference)])
        ]), context: self.makeContext(policy: policy))
        XCTAssertEqual(result.status, .ok)
        guard let entry = self.resultMessage(result, index: 0, key: "results") else {
            XCTFail("missing result")
            return
        }
        XCTAssertEqual(entry["status"], .string("ok"))
        XCTAssertEqual(entry["ref"], .string(readRef.modelReference))
        XCTAssertEqual(entry["threadId"], .string("41"))

        reader.calls.removeAll()
        reader.readMessagesResult = []
        let wrongRef = self.ref(102, threadID: 41)
        let wrong = await self.tool("tg_read_messages", reader: reader).execute(arguments: .object([
            "refs": .array([.string(wrongRef.modelReference)])
        ]), context: self.makeContext())
        XCTAssertEqual(wrong.status, .denied)
        XCTAssertFalse(reader.calls.contains("readMessages"))
        guard let wrongEntry = self.resultMessage(wrong, index: 0, key: "results") else {
            XCTFail("missing denied result")
            return
        }
        XCTAssertEqual(wrongEntry["status"], .string("forbidden"))
    }

    func testReadMessagesCancellationAfterAwaitDiscardsData() async {
        let reader = RGRayMockReader()
        reader.cancelInMethods = ["readMessages"]
        let ref = self.ref(101)
        reader.readMessagesResult = [RayTelegramMessageRead(ref: ref, message: self.makeMessage(ref, text: "secret"), status: "ok")]
        let result = await self.tool("tg_read_messages", reader: reader).execute(arguments: .object(["refs": .array([.string(ref.modelReference)])]), context: self.makeContext())
        XCTAssertEqual(result.status, .interrupted)
        XCTAssertEqual(self.output(result)["error"], .string("cancelled"))
        XCTAssertFalse(result.output.contains("secret"))
    }

    // MARK: History

    func testCompactHistoryOnePageWithSourcesAndNoForeignTopic() async {
        let reader = RGRayMockReader()
        var messages = (1 ... 30).map { self.makeMessage(self.ref(Int32($0)), text: "Созвон в пятницу") }
        messages.insert(self.makeMessage(self.ref(31, threadID: 41), text: "не показывать", topicID: 41), at: 0)
        reader.historyResult = .success(RayTelegramHistoryPage(messages: messages, hasMore: false, nextCursor: nil, partial: false))
        let result = await self.tool("tg_history", reader: reader).execute(arguments: .object(["compact": .bool(true)]), context: self.makeContext())
        XCTAssertEqual(result.status, .ok)
        XCTAssertEqual(reader.historyRequests.count, 1)
        XCTAssertEqual(reader.historyRequests.first?.limit, 30)
        XCTAssertEqual(self.output(result)["messages"]?.arrayValue?.count, 30)
        XCTAssertEqual(self.resultMessage(result)?["link"], .string("[[tg:100:0:1:42]]"))
        XCTAssertFalse(result.output.contains("не показывать"))
        XCTAssertEqual(self.output(result)["partial"], .bool(true))
        XCTAssertLessThanOrEqual(result.output.utf8.count, RGRayReadLimits.maxToolOutputCharacters)
    }

    func testHistoryValidatesArgumentsAndTopicScopeBeforeReading() async {
        let reader = RGRayMockReader()
        let context = self.makeContext()
        let invalidLimit = await self.tool("tg_history", reader: reader).execute(arguments: .object(["limit": .int(100)]), context: context)
        XCTAssertEqual(invalidLimit.status, .error)
        let badBefore = await self.tool("tg_history", reader: reader).execute(arguments: .object(["before_message_id": .string("-5")]), context: context)
        XCTAssertEqual(badBefore.status, .error)
        let badDate = await self.tool("tg_history", reader: reader).execute(arguments: .object(["from_date": .string("nope")]), context: context)
        XCTAssertEqual(badDate.status, .error)
        let otherTopic = await self.tool("tg_history", reader: reader).execute(arguments: .object(["topic_id": .string("41")]), context: context)
        XCTAssertEqual(otherTopic.status, .denied)
        let mismatchedTopics = await self.tool("tg_history", reader: reader).execute(arguments: .object(["thread_id": .string("42"), "topic_id": .string("43")]), context: context)
        XCTAssertEqual(mismatchedTopics.status, .error)
        XCTAssertTrue(reader.calls.isEmpty)
    }

    func testHistoryDefaultsToCurrentTopicFiltersByDateAndTimezoneAndMarksPartial() async {
        let reader = RGRayMockReader()
        let inRangeRef = self.ref(101)
        let wrongTopicRef = self.ref(102)
        let lateRef = self.ref(103)
        let foreignRef = self.ref(104, peerID: 300)
        reader.historyResult = .success(RayTelegramHistoryPage(
            messages: [
                self.makeMessage(inRangeRef, text: "на месте", date: self.inRange, topicID: 42),
                self.makeMessage(wrongTopicRef, text: "соседняя тема", date: self.inRange, topicID: 41),
                self.makeMessage(lateRef, text: "позже", date: self.afterRange, topicID: 42),
                self.makeMessage(foreignRef, text: "чужой чат", date: self.inRange, topicID: 42)
            ],
            hasMore: true,
            nextCursor: 101,
            partial: false,
            note: "local"
        ))
        let result = await self.tool("tg_history", reader: reader).execute(arguments: .object([
            "from_date": .string("2026-12-11"),
            "to_date": .string("2026-12-11"),
            "limit": .int(10)
        ]), context: self.makeContext())
        XCTAssertEqual(result.status, .ok)
        let request = reader.historyRequests.last
        XCTAssertEqual(request?.chat.peerID, 100)
        XCTAssertEqual(request?.chat.threadID, 42)
        XCTAssertEqual(request?.topicID, 42)
        XCTAssertEqual(request?.limit, 10)
        XCTAssertEqual(request?.fromDate?.timeIntervalSince1970 ?? 0, 1_796_936_400.0, accuracy: 1.0)
        XCTAssertEqual(request?.toDate?.timeIntervalSince1970 ?? 0, 1_797_022_799.999, accuracy: 0.01)
        XCTAssertEqual(self.resultKeys(result, key: "messages"), ["100:0:101:42"])
        let object = self.output(result)
        XCTAssertEqual(object["partial"], .bool(true))
        XCTAssertEqual(object["hasMore"], .bool(true))
        XCTAssertEqual(object["nextCursor"], .string("101"))
        XCTAssertEqual(object["topicId"], .string("42"))
    }

    func testHistoryEmptyResultIsDistinctFromUnavailable() async {
        let reader = RGRayMockReader()
        let empty = RayTelegramHistoryPage(messages: [], hasMore: false, nextCursor: nil, partial: false, note: nil)
        reader.historyResult = .success(empty)
        let result = await self.tool("tg_history", reader: reader).execute(arguments: .object([:]), context: self.makeContext())
        XCTAssertEqual(result.status, .ok)
        XCTAssertEqual(self.output(result)["partial"], .bool(false))
        XCTAssertEqual(self.resultKeys(result, key: "messages"), [])

        reader.historyResult = .failure(.unavailable)
        let unavailable = await self.tool("tg_history", reader: reader).execute(arguments: .object([:]), context: self.makeContext())
        XCTAssertEqual(unavailable.status, .unavailable)
    }

    func testHistoryProtectedChatIsDeniedWithoutReading() async {
        let reader = RGRayMockReader()
        reader.protectionResults[100] = RayTelegramChatProtection(hasAutoDelete: true, reason: "auto-delete")
        let result = await self.tool("tg_history", reader: reader).execute(arguments: .object([:]), context: self.makeContext())
        XCTAssertEqual(result.status, .denied)
        XCTAssertFalse(reader.calls.contains("chatHistory"))
    }

    // MARK: Search

    func testActivityIntersectsFolderGrantsAndDateWithoutUnreadFilter() async {
        let reader = RGRayMockReader()
        reader.folderResult = .success([200, 999])
        reader.digestChats[200] = self.makeChat(peerID: 200)
        reader.digestChats[999] = self.makeChat(peerID: 999)
        let ref = self.ref(4, peerID: 200, threadID: nil)
        reader.historyResult = .success(RayTelegramHistoryPage(messages: [
            self.makeMessage(ref, topicID: nil, unread: false),
            self.makeMessage(self.ref(5, peerID: 200, threadID: nil), text: "late", date: self.afterRange, topicID: nil),
            self.makeMessage(self.ref(6, peerID: 999, threadID: nil), text: "excluded", topicID: nil)
        ], hasMore: false, nextCursor: nil, partial: false))
        let policy = RayAccessPolicy(allowCurrentChat: true, allowedPeerIDs: [200, 300], allowSearchOutsideCurrentChat: true)
        let args: RayJSONValue = .object(["mode": .string("activity"), "folder": .string("Работа"),
            "include_other_chats": .bool(true), "to_date": .string("2026-12-11")])
        let tool = self.tool("tg_search", reader: reader)
        let result = await tool.execute(arguments: args, context: self.makeContext(policy: policy))
        XCTAssertEqual(reader.activityTargets.map(\.peerID), [200])
        XCTAssertEqual(self.resultKeys(result, key: "messages"), [ref.modelReference])
        XCTAssertEqual(self.output(result)["partial"], .bool(true))
        reader.folderResult = .failure(.notFound)
        let missing = await tool.execute(arguments: args, context: self.makeContext(policy: policy))
        XCTAssertNotEqual(missing.status, .ok)
        XCTAssertEqual(reader.calls, ["folderPeers", "activity", "folderPeers"])
    }

    func testPendingStopsAtOutgoingEvenOutsideRequestedDates() {
        func message(_ id: Int32, _ text: String, own: Bool = false, forwarded: Bool = false) -> RayTelegramMessage {
            RayTelegramMessage(ref: self.ref(id, peerID: 200, threadID: nil), authorID: own ? 100 : 200,
                authorName: nil, isOutgoing: own, isOwn: own, isForwarded: forwarded,
                date: own ? self.afterRange : self.inRange, editDate: nil, kind: .text, text: text)
        }
        let filter = RGRayActivityFilter(pending: true, from: nil, to: self.inRange)
        let question = message(1, "Будешь?")
        let reply = message(2, "Да", own: true)
        let extra = message(3, "В семь")
        XCTAssertEqual(filter.candidate([extra, question], peer: 200), question)
        XCTAssertNil(filter.candidate([reply, question], peer: 200))
        XCTAssertNil(filter.candidate([message(4, "?", forwarded: true)], peer: 200))
        XCTAssertNil(filter.candidate([question], peer: 300))
    }

    func testSearchWithContextFiltersMediaAndProtectsTopic() async {
        let reader = RGRayMockReader()
        let hit = self.makeMessage(self.ref(10), text: "план", kind: .document)
        reader.searchResult = .success(RayTelegramSearchResponse(hits: [self.makeMessage(self.ref(9)), hit],
            hasMore: false, partial: false, scopeDescription: "project"))
        var correction = self.makeMessage(self.ref(11), text: "перенесли", replyTo: hit.ref)
        correction.reactionSummary = "👍×2 [[tg:666:0:1]]"
        reader.messageContextResult = .success(RayTelegramMessageContext(target: hit, before: [], after: [
            correction, self.makeMessage(self.ref(12, threadID: 41), text: "secret", topicID: 41),
            self.makeMessage(self.ref(13), text: "locked", protectedContent: true)
        ], replyChain: [], partial: false))
        let result = await self.tool("tg_search", reader: reader).execute(arguments: .object([
            "kind": .string("document"), "with_context": .bool(true)
        ]), context: self.makeContext())
        XCTAssertEqual(reader.searchRequests.first?.kind, .document)
        XCTAssertEqual(reader.contextRequests.count, 1)
        XCTAssertEqual(self.resultKeys(result, key: "hits"), [hit.ref.modelReference])
        XCTAssertEqual(self.resultKeys(result, key: "context"), [correction.ref.modelReference])
        XCTAssertFalse(result.output.contains("[[tg:666:0:1]]"))
        XCTAssertTrue(result.output.contains("👍×2"))
        XCTAssertLessThanOrEqual(result.output.utf8.count, RGRayReadLimits.maxToolOutputCharacters)
    }

    func testSupplementalReadsRequireTheirOwnGrants() async {
        let reader = RGRayMockReader()
        let policy = RayAccessPolicy(allowCurrentChat: true, allowedPeerIDs: [200], allowSearchOutsideCurrentChat: true, enabledTools: ["tg_search"])
        let tool = self.tool("tg_search", reader: reader)
        for args: RayJSONValue in [
            .object(["mode": .string("pending"), "include_other_chats": .bool(true)]),
            .object(["query": .string("адрес"), "with_context": .bool(true)])
        ] {
            let result = await tool.execute(arguments: args, context: self.makeContext(policy: policy))
            XCTAssertEqual(result.status, .denied)
        }
        XCTAssertTrue(reader.calls.isEmpty)
    }

    func testSearchAdvancesChatsSeparatelyFromMessageOffset() async {
        let reader = RGRayMockReader()
        var page = RayTelegramSearchResponse(hits: [self.makeMessage(self.ref(1, peerID: 200, threadID: nil), topicID: nil)],
            hasMore: true, partial: true, scopeDescription: "batch")
        page.nextChatOffset = 40
        reader.searchResult = .success(page)
        let policy = RayAccessPolicy(allowCurrentChat: true, allowedPeerIDs: [200], allowSearchOutsideCurrentChat: true)
        let result = await self.tool("tg_search", reader: reader).execute(arguments: .object([
            "query": .string("адрес"), "include_other_chats": .bool(true), "chat_offset": .int(20), "offset": .int(3)
        ]), context: self.makeContext(policy: policy))
        XCTAssertEqual(reader.searchRequests.first?.chatOffset, 20)
        XCTAssertEqual(self.output(result)["nextChatOffset"], .int(40))
        XCTAssertEqual(self.output(result)["nextOffset"], .int(4))
    }

    func testSearchRequiresQueryOrFiltersAndValidatesScope() async {
        let reader = RGRayMockReader()
        let context = self.makeContext()
        let emptyQuery = await self.tool("tg_search", reader: reader).execute(arguments: .object(["query": .string("   ")]), context: context)
        XCTAssertEqual(emptyQuery.status, .error)
        let outside = await self.tool("tg_search", reader: reader).execute(arguments: .object(["query": .string("договор"), "include_other_chats": .bool(true)]), context: context)
        XCTAssertEqual(outside.status, .denied)
        let otherPeer = await self.tool("tg_search", reader: reader).execute(arguments: .object(["query": .string("договор"), "peer_id": .string("300")]), context: context)
        XCTAssertEqual(otherPeer.status, .denied)
        let wrongTopic = await self.tool("tg_search", reader: reader).execute(arguments: .object(["query": .string("договор"), "topic_id": .string("41")]), context: context)
        XCTAssertEqual(wrongTopic.status, .denied)
        let badUser = await self.tool("tg_search", reader: reader).execute(arguments: .object(["query": .string("договор"), "from_user_id": .string("0")]), context: context)
        XCTAssertEqual(badUser.status, .error)
        XCTAssertTrue(reader.calls.isEmpty)
    }

    func testSearchStaysInTopicAndFiltersHitsByScopeDateAndAuthor() async {
        let reader = RGRayMockReader()
        let good = self.ref(201)
        let neighbour = self.ref(202)
        let foreign = self.ref(203, peerID: 200, threadID: nil)
        let otherAccount = self.ref(204, account: RayAccountID("999"))
        let wrongAuthor = self.ref(205)
        let paid = self.ref(206)
        let late = self.ref(207)
        reader.searchResult = .success(RayTelegramSearchResponse(
            hits: [
                self.makeMessage(good, text: "договорились о пятнице", authorID: 7, date: self.inRange, topicID: 42),
                self.makeMessage(neighbour, text: "соседняя", authorID: 7, date: self.inRange, topicID: 41),
                self.makeMessage(foreign, text: "чужой", authorID: 7, date: self.inRange, topicID: nil),
                self.makeMessage(otherAccount, text: "другой аккаунт", authorID: 7, date: self.inRange, topicID: 42),
                self.makeMessage(wrongAuthor, text: "другой автор", authorID: 8, date: self.inRange, topicID: 42),
                self.makeMessage(paid, text: "платное", authorID: 7, date: self.inRange, topicID: 42, paid: true),
                self.makeMessage(late, text: "позже", authorID: 7, date: self.afterRange, topicID: 42)
            ],
            hasMore: true,
            partial: false,
            scopeDescription: "chat topic 42",
            note: nil,
            requiresNetwork: true
        ))
        let policy = RayAccessPolicy(allowCurrentChat: true)
        let result = await self.tool("tg_search", reader: reader).execute(arguments: .object([
            "query": .string("договорённости"),
            "from_user_id": .string("7"),
            "from_date": .string("2026-12-11"),
            "to_date": .string("2026-12-11")
        ]), context: self.makeContext(policy: policy))
        XCTAssertEqual(result.status, .ok)
        let request = reader.searchRequests.last
        XCTAssertEqual(request?.query, "договорённости")
        XCTAssertEqual(request?.chat?.peerID, 100)
        XCTAssertEqual(request?.topicID, 42)
        XCTAssertEqual(request?.fromUserID, 7)
        XCTAssertEqual(request?.includeOtherChats, false)
        XCTAssertEqual(request?.fromDate?.timeIntervalSince1970 ?? 0, 1_796_936_400.0, accuracy: 1.0)
        XCTAssertEqual(request?.toDate?.timeIntervalSince1970 ?? 0, 1_797_022_799.999, accuracy: 0.01)
        XCTAssertEqual(self.resultKeys(result, key: "hits"), ["100:0:201:42"])
        let object = self.output(result)
        XCTAssertEqual(object["partial"], .bool(true))
        XCTAssertEqual(object["requiresNetwork"], .bool(true))
        XCTAssertEqual(object["scope"], .string("chat topic 42"))
    }

    func testSearchIncludeOtherChatsOnlyWithGrantAndPermission() async {
        let reader = RGRayMockReader()
        let own = self.ref(301)
        let other = self.ref(302, peerID: 200, threadID: nil)
        let notGranted = self.ref(303, peerID: 300, threadID: nil)
        reader.searchResult = .success(RayTelegramSearchResponse(
            hits: [
                self.makeMessage(own, text: "a", topicID: 42),
                self.makeMessage(other, text: "b", topicID: nil),
                self.makeMessage(notGranted, text: "c", topicID: nil)
            ],
            hasMore: false,
            partial: false,
            scopeDescription: "allowed chats",
            note: nil,
            requiresNetwork: false
        ))
        let policy = RayAccessPolicy(allowCurrentChat: true, allowedPeerIDs: [200], allowSearchOutsideCurrentChat: true)
        let result = await self.tool("tg_search", reader: reader).execute(arguments: .object([
            "query": .string("x"),
            "include_other_chats": .bool(true)
        ]), context: self.makeContext(policy: policy))
        XCTAssertEqual(result.status, .ok)
        XCTAssertEqual(reader.searchRequests.last?.includeOtherChats, true)
        XCTAssertEqual(self.resultKeys(result, key: "hits"), ["100:0:301:42", "200:0:302"])
    }

    func testSearchProtectedChatIsDeniedWithoutSearching() async {
        let reader = RGRayMockReader()
        reader.protectionResults[100] = RayTelegramChatProtection(disallowsCopying: true, reason: "copying disabled")
        let result = await self.tool("tg_search", reader: reader).execute(arguments: .object(["query": .string("x")]), context: self.makeContext())
        XCTAssertEqual(result.status, .denied)
        XCTAssertFalse(reader.calls.contains("searchMessages"))
    }

    func testSearchRechecksProtectionForEveryHitPeerAndDropsRestrictedHits() async {
        let reader = RGRayMockReader()
        let own = self.ref(301)
        let other = self.ref(302, peerID: 200, threadID: nil)
        reader.protectionResults[200] = RayTelegramChatProtection(isBlocked: true, reason: "blocked")
        reader.searchResult = .success(RayTelegramSearchResponse(
            hits: [
                self.makeMessage(own, text: "своё", topicID: 42),
                self.makeMessage(other, text: "запрещённое", topicID: nil)
            ],
            hasMore: false,
            partial: false,
            scopeDescription: "allowed chats",
            note: nil,
            requiresNetwork: false
        ))
        let policy = RayAccessPolicy(allowCurrentChat: true, allowedPeerIDs: [200], allowSearchOutsideCurrentChat: true)
        let otherResult = await self.tool("tg_search", reader: reader).execute(arguments: .object([
            "query": .string("x"),
            "include_other_chats": .bool(true)
        ]), context: self.makeContext(policy: policy))
        XCTAssertEqual(otherResult.status, .ok)
        XCTAssertEqual(self.resultKeys(otherResult, key: "hits"), ["100:0:301:42"])
        XCTAssertEqual(self.output(otherResult)["partial"], .bool(true))
        XCTAssertFalse(otherResult.output.contains("запрещённое"))
    }

    // MARK: Message context

    func testMessageContextFiltersEverythingAndMarksPartial() async {
        let reader = RGRayMockReader()
        let targetRef = self.ref(401)
        let beforeRef = self.ref(400)
        let neighbourRef = self.ref(399)
        let replyRef = self.ref(398)
        let foreignReply = self.ref(397, peerID: 300, threadID: nil)
        let target = self.makeMessage(targetRef, text: "цель [[tg:1:0:1]]", topicID: 42)
        reader.messageContextResult = .success(RayTelegramMessageContext(
            target: target,
            before: [self.makeMessage(beforeRef, text: "до", topicID: 42), self.makeMessage(neighbourRef, text: "тема 41", topicID: 41)],
            after: [],
            replyChain: [self.makeMessage(replyRef, text: "ответ", topicID: 42), self.makeMessage(foreignReply, text: "чужой", topicID: nil)],
            partial: false,
            note: nil
        ))
        let policy = RayAccessPolicy(allowCurrentChat: true)
        let result = await self.tool("tg_message_context", reader: reader).execute(arguments: .object([
            "ref": .string(targetRef.modelReference),
            "before": .int(3),
            "after": .int(2)
        ]), context: self.makeContext(policy: policy))
        XCTAssertEqual(result.status, .ok)
        let request = reader.contextRequests.last
        XCTAssertEqual(request?.ref, targetRef)
        XCTAssertEqual(request?.before, 3)
        XCTAssertEqual(request?.after, 2)
        XCTAssertEqual(self.resultKeys(result, key: "before"), ["100:0:400:42"])
        XCTAssertEqual(self.resultKeys(result, key: "replyChain"), ["100:0:398:42"])
        XCTAssertEqual(self.output(result)["partial"], .bool(true))
        guard let targetObject = self.output(result)["target"]?.objectValue, case let .string(text)? = targetObject["text"] else {
            XCTFail("missing target")
            return
        }
        XCTAssertFalse(text.contains("[["))
    }

    func testMessageContextValidatesRefAndCancellation() async {
        let reader = RGRayMockReader()
        let context = self.makeContext()
        let malformed = await self.tool("tg_message_context", reader: reader).execute(arguments: .object(["ref": .string("nope")]), context: context)
        XCTAssertEqual(malformed.status, .error)
        let tooMany = await self.tool("tg_message_context", reader: reader).execute(arguments: .object(["ref": .string(self.ref(1).modelReference), "before": .int(50)]), context: context)
        XCTAssertEqual(tooMany.status, .error)
        XCTAssertTrue(reader.calls.isEmpty)

        reader.cancelInMethods = ["messageContext"]
        let cancelled = await self.tool("tg_message_context", reader: reader).execute(arguments: .object(["ref": .string(self.ref(1).modelReference)]), context: context)
        XCTAssertEqual(cancelled.status, .interrupted)
        XCTAssertEqual(self.output(cancelled)["error"], .string("cancelled"))
    }

    // MARK: Discovery

    func testListChatsNeedsDiscoveryPermissionAndFiltersScope() async {
        let reader = RGRayMockReader()
        let noPermission = await self.tool("tg_list_chats", reader: reader).execute(arguments: .object([:]), context: self.makeContext(policy: RayAccessPolicy(allowCurrentChat: true, allowedPeerIDs: [200])))
        XCTAssertEqual(noPermission.status, .denied)
        XCTAssertTrue(reader.calls.isEmpty)

        reader.chatListResult = .success(RayTelegramChatListPage(
            chats: [
                self.makeChat(peerID: 100),
                self.makeChat(peerID: 200, title: "Other", isCurrent: false),
                self.makeChat(peerID: 300, title: "Unknown", isCurrent: false),
                self.makeChat(peerID: 200, title: "Other", isCurrent: false),
                self.makeChat(peerID: 100, title: "Секрет", protection: RayTelegramChatProtection(isProtectedByApp: true), isCurrent: true)
            ],
            hasMore: true,
            nextOffset: 5,
            partial: false,
            note: nil
        ))
        let policy = RayAccessPolicy(allowCurrentChat: true, allowedPeerIDs: [200], allowSearchOutsideCurrentChat: true)
        let result = await self.tool("tg_list_chats", reader: reader).execute(arguments: .object(["limit": .int(10), "offset": .int(2)]), context: self.makeContext(policy: policy))
        XCTAssertEqual(result.status, .ok)
        XCTAssertEqual(reader.listChatsRequests.last?.limit, 10)
        XCTAssertEqual(reader.listChatsRequests.last?.offset, 2)
        guard case let .array(chats)? = self.output(result)["chats"] else {
            XCTFail("missing chats")
            return
        }
        XCTAssertEqual(chats.compactMap { $0.objectValue?["peerId"]?.stringValue }, ["100", "200"])
        XCTAssertEqual(self.output(result)["partial"], .bool(true))
        XCTAssertEqual(self.output(result)["nextOffset"], .int(5))
    }

    func testSearchChatsNeedsDiscoveryPermissionAndFiltersScope() async {
        let reader = RGRayMockReader()
        let noPermission = await self.tool("tg_search_chats", reader: reader).execute(arguments: .object(["query": .string("Саша")]), context: self.makeContext(policy: RayAccessPolicy(allowCurrentChat: true, allowedPeerIDs: [200])))
        XCTAssertEqual(noPermission.status, .denied)
        XCTAssertTrue(reader.calls.isEmpty)

        reader.searchChatsResult = .success([
            self.makeChat(peerID: 100),
            self.makeChat(peerID: 200, title: "Other", isCurrent: false),
            self.makeChat(peerID: 300, title: "Unknown", isCurrent: false),
            self.makeChat(peerID: 100)
        ])
        let policy = RayAccessPolicy(allowCurrentChat: true, allowedPeerIDs: [200], allowSearchOutsideCurrentChat: true)
        let result = await self.tool("tg_search_chats", reader: reader).execute(arguments: .object(["query": .string("Саша"), "limit": .int(5)]), context: self.makeContext(policy: policy))
        XCTAssertEqual(result.status, .ok)
        XCTAssertEqual(reader.searchChatsRequests.last?.query, "Саша")
        guard case let .array(chats)? = self.output(result)["chats"] else {
            XCTFail("missing chats")
            return
        }
        XCTAssertEqual(chats.compactMap { $0.objectValue?["peerId"]?.stringValue }, ["100", "200"])
        XCTAssertEqual(self.output(result)["partial"], .bool(true))

        let emptyQuery = await self.tool("tg_search_chats", reader: reader).execute(arguments: .object(["query": .string(" ")]), context: self.makeContext(policy: policy))
        XCTAssertEqual(emptyQuery.status, .error)
    }

    // MARK: Unread, own messages, members

    func testHundredUnreadChatsInTwoBriefPages() async {
        let reader = RGRayMockReader()
        let peers = (1...100).map { Int64(1_000_000_000 + $0) }
        var policy = RayAccessPolicy(allowedPeerIDs: Set(peers), allowSearchOutsideCurrentChat: true)
        policy.unreadOrder = peers
        let tool = self.tool("tg_unread", reader: reader)
        for offset in [0, 50] {
            let messages = peers.dropFirst(offset).prefix(50).map { peer in
                reader.digestChats[peer] = self.makeChat(peerID: peer, title: "Чат \(peer)")
                return self.makeMessage(self.ref(100001, peerID: peer, threadID: nil), text: "Нужен ответ до завтра", topicID: nil)
            }
            reader.unreadResult = .success(RayTelegramHistoryPage(messages: messages, hasMore: false, nextCursor: nil, partial: false))
            let result = await tool.execute(arguments: .object(["brief": .bool(true), "chat_offset": .int(Int64(offset))]),
                                            context: self.makeContext(policy: policy))
            XCTAssertEqual(self.output(result)["representedChats"], .int(50))
            XCTAssertEqual(self.output(result)["nextChatOffset"], offset == 0 ? .int(50) : nil)
            XCTAssertLessThanOrEqual(result.output.utf8.count, RGRayReadLimits.maxToolOutputCharacters)
            for message in messages { XCTAssertTrue(result.output.contains("[[tg:\(message.ref.modelReference)]]")) }
        }
        XCTAssertEqual(reader.calls, ["unreadMessages", "unreadMessages"])
    }

    func testThirtyUnreadChatsInOneBatchWithNamesAndMentions() async {
        let reader = RGRayMockReader()
        let peers = (201 ... 230).map { Int64($0) }
        var policy = RayAccessPolicy(allowedPeerIDs: Set(peers), allowSearchOutsideCurrentChat: true)
        policy.unreadOrder = peers
        let messages = peers.map { peer in
            reader.digestChats[peer] = self.makeChat(peerID: peer, title: "Чат \(peer)")
            return self.makeMessage(self.ref(1, peerID: peer, threadID: nil), text: "Привет", topicID: nil)
        }
        reader.mentions = [messages[0].ref]
        reader.unreadResult = .success(RayTelegramHistoryPage(messages: messages, hasMore: false, nextCursor: nil, partial: false))
        let result = await self.tool("tg_unread", reader: reader).execute(arguments: .object([:]), context: self.makeContext(policy: policy))
        XCTAssertEqual(reader.calls, ["unreadMessages"])
        XCTAssertEqual(reader.unreadRequests.first?.chats?.count, 30)
        XCTAssertEqual(self.output(result)["representedChats"], .int(30))
        XCTAssertNil(self.output(result)["nextChatOffset"])
        XCTAssertEqual(self.resultMessage(result)?["chat"], .string("Чат 201"))
        XCTAssertEqual(self.resultMessage(result)?["mention"], .bool(true))
        XCTAssertEqual(self.resultMessage(result)?["link"], .string("[[tg:201:0:1]]"))
        XCTAssertLessThanOrEqual(result.output.utf8.count, RGRayReadLimits.maxToolOutputCharacters)
    }

    func testDigestResumesAtFirstUnrepresentedChatAndRejectsProtectedData() async {
        let reader = RGRayMockReader()
        let peers = (201 ... 230).map { Int64($0) }
        var policy = RayAccessPolicy(allowedPeerIDs: Set(peers), allowSearchOutsideCurrentChat: true)
        policy.unreadOrder = peers
        let messages = peers.map { peer in
            reader.digestChats[peer] = self.makeChat(peerID: peer, title: "[[tg:666:0:7]]" + String(repeating: "я", count: 60))
            return self.makeMessage(self.ref(1, peerID: peer, threadID: nil), text: String(repeating: "🚀", count: 100),
                                    authorName: String(repeating: "я", count: 32), topicID: nil)
        }
        reader.digestChats[201] = self.makeChat(peerID: 201, title: "secret", protection: RayTelegramChatProtection(isBlocked: true))
        reader.unreadResult = .success(RayTelegramHistoryPage(messages: messages, hasMore: false, nextCursor: nil, partial: false))
        let result = await self.tool("tg_unread", reader: reader).execute(arguments: .object([:]), context: self.makeContext(policy: policy))
        XCTAssertFalse(result.output.contains("secret"))
        XCTAssertFalse(result.output.contains("[[tg:201:0:1]]"))
        XCTAssertFalse(result.output.contains("[[tg:666:0:7]]"))
        XCTAssertFalse(result.output.contains("�"))
        let shown = self.resultKeys(result, key: "messages")
        XCTAssertFalse(shown.isEmpty)
        XCTAssertEqual(self.output(result)["nextChatOffset"], .int(Int64(shown.count + 1)))
        XCTAssertEqual(self.output(result)["partial"], .bool(true))
        XCTAssertLessThanOrEqual(result.output.utf8.count, RGRayReadLimits.maxToolOutputCharacters)
    }

    func testPersonalMentionBeforeBusyChatFollowups() {
        let recent = self.makeMessage(self.ref(101))
        let olderMention = self.makeMessage(self.ref(99))
        let second = self.makeMessage(self.ref(100, peerID: 200))
        let ordered = RGRayDigest.ordered([recent, second, olderMention], mentions: [olderMention.ref])
        XCTAssertEqual(ordered, [olderMention, second, recent])
    }

    func testUnreadScansOnlyAllowedChatsAndDoesNotMarkRead() async {
        let reader = RGRayMockReader()
        let chatRef = RayTelegramChatRef(accountID: self.account, peerID: 100, threadID: 42)
        let goodRef = self.ref(501)
        let notUnreadRef = self.ref(502)
        let otherThreadRef = self.ref(503)
        reader.unreadResult = .success(RayTelegramHistoryPage(
            messages: [
                self.makeMessage(goodRef, text: "новое", topicID: 42, unread: true),
                self.makeMessage(notUnreadRef, text: "прочитано", topicID: 42, unread: false),
                self.makeMessage(otherThreadRef, text: "соседняя", topicID: 41, unread: true)
            ],
            hasMore: false,
            nextCursor: nil,
            partial: false,
            note: nil
        ))
        let policy = RayAccessPolicy(allowCurrentChat: true, allowedPeerIDs: [200], allowSearchOutsideCurrentChat: false)
        let result = await self.tool("tg_unread", reader: reader).execute(arguments: .object(["limit": .int(10)]), context: self.makeContext(policy: policy))
        XCTAssertEqual(result.status, .ok)
        XCTAssertEqual(reader.unreadRequests.last?.chats, [chatRef])
        XCTAssertEqual(reader.unreadRequests.last?.limit, 10)
        XCTAssertEqual(self.resultKeys(result, key: "messages"), ["100:0:501:42"])
        XCTAssertEqual(self.output(result)["partial"], .bool(true))
    }

    func testUnreadPagesSkipExcludedAndReadChats() async {
        let reader = RGRayMockReader()
        reader.unreadResult = .success(RayTelegramHistoryPage(messages: [], hasMore: false, nextCursor: nil, partial: false, note: nil))
        var policy = RayAccessPolicy(allowCurrentChat: true, allowedPeerIDs: [100, 200, 300, 400], allowSearchOutsideCurrentChat: true)
        policy.unreadOrder = [999, 300, 300, 200]
        let tool = self.tool("tg_unread", reader: reader)
        let context = self.makeContext(policy: policy)
        let first = await tool.execute(arguments: .object(["limit": .int(1)]), context: context)
        XCTAssertEqual(self.output(first)["nextChatOffset"], .int(1))
        XCTAssertEqual(reader.unreadRequests.last?.chats, [RayTelegramChatRef(accountID: self.account, peerID: 300, threadID: nil)])
        let last = await tool.execute(arguments: .object(["chat_offset": .int(1)]), context: context)
        XCTAssertNil(self.output(last)["nextChatOffset"])
        XCTAssertEqual(reader.unreadRequests.last?.chats, [RayTelegramChatRef(accountID: self.account, peerID: 200, threadID: nil)])
        policy.unreadOrder = []
        let empty = await tool.execute(arguments: .object([:]), context: self.makeContext(policy: policy))
        XCTAssertEqual(empty.status, .ok)
        XCTAssertEqual(self.output(empty)["hasMore"], .bool(false))
        XCTAssertEqual(reader.unreadRequests.count, 2)
    }

    func testUnreadExplicitPeerChecksGrantAndProtection() async {
        let reader = RGRayMockReader()
        let context = self.makeContext(policy: RayAccessPolicy(allowCurrentChat: true, allowedPeerIDs: [200]))
        let forbidden = await self.tool("tg_unread", reader: reader).execute(arguments: .object(["peer_id": .string("300")]), context: context)
        XCTAssertEqual(forbidden.status, .denied)
        XCTAssertTrue(reader.calls.isEmpty)

        reader.protectionResults[200] = RayTelegramChatProtection(isBlocked: true, reason: "blocked")
        let protected = await self.tool("tg_unread", reader: reader).execute(arguments: .object(["peer_id": .string("200")]), context: context)
        XCTAssertEqual(protected.status, .denied)
        XCTAssertFalse(reader.calls.contains("unreadMessages"))
    }

    func testUnreadDoesNotScanDisabledCurrentChatEvenWhenGranted() async {
        let reader = RGRayMockReader()
        reader.unreadResult = .success(RayTelegramHistoryPage(messages: [], hasMore: false, nextCursor: nil, partial: false, note: nil))
        let policy = RayAccessPolicy(allowCurrentChat: false, allowedPeerIDs: [100, 200], allowSearchOutsideCurrentChat: true)
        let result = await self.tool("tg_unread", reader: reader).execute(arguments: .object([:]), context: self.makeContext(policy: policy))
        XCTAssertEqual(result.status, .ok)
        XCTAssertEqual(reader.unreadRequests.last?.chats, [
            RayTelegramChatRef(accountID: self.account, peerID: 200, threadID: nil)
        ])
        XCTAssertEqual(self.resultKeys(result, key: "messages"), [])

        let threadOnly = await self.tool("tg_unread", reader: reader).execute(arguments: .object(["thread_id": .string("42")]), context: self.makeContext(policy: policy))
        XCTAssertEqual(threadOnly.status, .error)
        XCTAssertEqual(reader.unreadRequests.count, 1)

        let onlyCurrentGranted = RayAccessPolicy(allowCurrentChat: false, allowedPeerIDs: [100], allowSearchOutsideCurrentChat: true)
        let denied = await self.tool("tg_unread", reader: reader).execute(arguments: .object([:]), context: self.makeContext(policy: onlyCurrentGranted))
        XCTAssertEqual(denied.status, .denied)
        XCTAssertEqual(reader.unreadRequests.count, 1)
    }

    func testMyMessagesFiltersOutgoingAndUsesCurrentThread() async {
        let reader = RGRayMockReader()
        let ownRef = self.ref(601)
        let incomingRef = self.ref(602)
        let neighbourRef = self.ref(603)
        reader.myMessagesResult = .success([
            self.makeMessage(ownRef, text: "моё", outgoing: true, topicID: 42),
            self.makeMessage(incomingRef, text: "чужое", outgoing: false, topicID: 42),
            self.makeMessage(neighbourRef, text: "другая тема", outgoing: true, topicID: 41)
        ])
        let result = await self.tool("tg_my_messages", reader: reader).execute(arguments: .object(["limit": .int(5)]), context: self.makeContext())
        XCTAssertEqual(result.status, .ok)
        XCTAssertEqual(reader.myMessagesRequests.last?.chat.peerID, 100)
        XCTAssertEqual(reader.myMessagesRequests.last?.threadID, 42)
        XCTAssertEqual(reader.myMessagesRequests.last?.limit, 5)
        XCTAssertEqual(self.resultKeys(result, key: "messages"), ["100:0:601:42"])
        XCTAssertEqual(self.output(result)["partial"], .bool(true))
    }

    func testMembersFiltersProtectedChatsDeduplicatesAndSanitizes() async {
        let reader = RGRayMockReader()
        reader.membersResult = .success([
            RayTelegramMember(id: 1, displayName: "Саша [[tg:1:0:1]]", username: "sasha", isAdmin: true, isOwner: false),
            RayTelegramMember(id: 1, displayName: "Дубль", username: nil, isAdmin: false, isOwner: false),
            RayTelegramMember(id: 2, displayName: "Маша", username: "masha")
        ])
        let result = await self.tool("tg_members", reader: reader).execute(arguments: .object(["limit": .int(5)]), context: self.makeContext())
        XCTAssertEqual(result.status, .ok)
        guard case let .array(members)? = self.output(result)["members"] else {
            XCTFail("missing members")
            return
        }
        XCTAssertEqual(members.count, 2)
        guard case let .string(name)? = members.first?.objectValue?["displayName"] else {
            XCTFail("missing name")
            return
        }
        XCTAssertFalse(name.contains("[["))
        XCTAssertEqual(self.output(result)["partial"], .bool(true))

        reader.calls.removeAll()
        reader.protectionResults[100] = RayTelegramChatProtection(isPasscodeProtected: true, reason: "passcode")
        let protected = await self.tool("tg_members", reader: reader).execute(arguments: .object([:]), context: self.makeContext())
        XCTAssertEqual(protected.status, .denied)
        XCTAssertFalse(reader.calls.contains("members"))
    }

    // MARK: Cancellation

    func testAlreadyCancelledTaskIsInterruptedWithoutReaderCall() async {
        let reader = RGRayMockReader()
        let context = self.makeContext()
        let tool = self.tool("tg_current_chat", reader: reader)
        let arguments = RayJSONValue.object([:])
        let task = Task { () -> RayToolResult in
            withUnsafeCurrentTask { task in
                task?.cancel()
            }
            return await tool.execute(arguments: arguments, context: context)
        }
        let result = await task.value
        // Either the task was already cancelled before execute (interrupted, zero calls) or the
        // cancellation raced into currentChat; in both cases no content is returned.
        if result.status == .ok {
            XCTAssertEqual(reader.calls, ["currentChat", "protection"])
        } else {
            XCTAssertEqual(result.status, .interrupted)
            XCTAssertTrue(reader.calls.isEmpty)
        }
        XCTAssertFalse(result.output.contains("\"chat\""))
    }

    func testCancellationInsideReaderStopsTheToolWithInterrupted() async {
        let reader = RGRayMockReader()
        reader.cancelInMethods = ["chatInfo"]
        reader.chatInfoResults[100] = .success(self.makeChat())
        let result = await self.tool("tg_chat_info", reader: reader).execute(arguments: .object([:]), context: self.makeContext())
        XCTAssertEqual(result.status, .interrupted)
        XCTAssertEqual(self.output(result)["error"], .string("cancelled"))
        XCTAssertFalse(result.output.contains("Проект"))
    }
}
