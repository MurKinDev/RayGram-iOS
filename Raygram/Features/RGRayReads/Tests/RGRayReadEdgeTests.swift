import Foundation
import XCTest
import RayContracts

// Edge-case host tests for the Foundation-only read helpers and the twelve read tools.
// Compiled together with Sources/RGRayReadSupport.swift and Sources/RGRayReadTools.swift.

final class EdgeForeignAccountReader: RayTelegramReading, @unchecked Sendable {
    let accountID = RayAccountID("999")
    private(set) var calls: [String] = []

    private func record(_ name: String) {
        self.calls.append(name)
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
        return .failure(.notFound)
    }

    func protection(of chat: RayTelegramChatRef) async -> RayTelegramChatProtection {
        self.record("protection")
        return .open
    }

    func readMessages(_ refs: [RayTelegramMessageRef]) async -> [RayTelegramMessageRead] {
        self.record("readMessages")
        return []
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
        return .failure(.unavailable)
    }

    func members(of chat: RayTelegramChatRef, limit: Int) async -> Result<[RayTelegramMember], RayTelegramError> {
        self.record("members")
        return .failure(.unavailable)
    }
}

final class RGRayReadEdgeTests: XCTestCase {
    private let account = RayAccountID("100")
    private let moscow = TimeZone(secondsFromGMT: 3 * 3600)!
    private let inRange = Date(timeIntervalSince1970: 1_796_979_600.0) // 2026-12-11 12:00 +03:00

    // MARK: - Helpers

    private func makeChat(peerID: Int64 = 100, title: String = "Проект", username: String = "project", protection: RayTelegramChatProtection = .open, canReadHistory: Bool = true, isCurrent: Bool? = nil, restrictions: [String] = [], unreadCount: Int = 2, participantsCount: Int? = nil, canSendMessages: Bool = true) -> RayTelegramChatInfo {
        return RayTelegramChatInfo(
            peerID: peerID,
            type: .supergroup,
            title: title,
            username: username.isEmpty ? nil : username,
            isForum: true,
            participantsCount: participantsCount,
            unreadCount: unreadCount,
            canSendMessages: canSendMessages,
            canReadHistory: canReadHistory,
            protection: protection,
            restrictions: restrictions,
            isCurrent: isCurrent ?? (peerID == 100)
        )
    }

    private func makeSnapshot(account: RayAccountID? = nil, currentPeerID: Int64? = 100, threadID: Int64? = 42, selected: [RayTelegramMessageRef] = [], chat: RayTelegramChatInfo? = nil) -> RayClientContextSnapshot {
        let current = chat ?? currentPeerID.map { self.makeChat(peerID: $0) }
        return RayClientContextSnapshot(
            accountID: account ?? self.account,
            capabilityGeneration: 1,
            currentChat: current,
            currentThreadID: threadID,
            selectedMessages: selected,
            draftDigest: "digest",
            capturedAt: Date(timeIntervalSince1970: 1_796_900_000),
            accessRevision: 1
        )
    }

    private func makeContext(snapshot: RayClientContextSnapshot? = nil, policy: RayAccessPolicy? = nil, timeZone: TimeZone? = nil, allowContextTransfer: Bool = true) -> RayToolExecutionContext {
        let resolvedSnapshot = snapshot ?? self.makeSnapshot()
        var resolvedPolicy = policy ?? RayAccessPolicy(allowCurrentChat: true, allowedPeerIDs: [200], allowSearchOutsideCurrentChat: false)
        resolvedPolicy.allowContextTransfer = allowContextTransfer
        return RayToolExecutionContext(
            accountID: self.account,
            sessionID: RaySessionID("session-edge"),
            turnID: RayTurnID("turn-edge"),
            operationID: RayOperationID("op-edge"),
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

    private func makeMessage(
        _ ref: RayTelegramMessageRef,
        text: String? = "текст",
        caption: String? = nil,
        mediaDescription: String? = nil,
        authorID: Int64? = 7,
        authorName: String? = "Саша",
        date: Date? = nil,
        editDate: Date? = nil,
        outgoing: Bool = false,
        topicID: Int64? = 42,
        unread: Bool = true,
        paid: Bool = false,
        restrictions: [String] = [],
        service: Bool = false,
        deleted: Bool = false,
        unavailable: Bool = false,
        protectedContent: Bool = false,
        kind: RayTelegramMessageKind = .text,
        replyTo: RayTelegramMessageRef? = nil,
        albumID: String? = nil,
        isAlbum: Bool = false
    ) -> RayTelegramMessage {
        return RayTelegramMessage(
            ref: ref,
            authorID: authorID,
            authorName: authorName,
            isOutgoing: outgoing,
            isOwn: outgoing,
            date: date ?? self.inRange,
            editDate: editDate,
            kind: kind,
            text: text,
            caption: caption,
            mediaDescription: mediaDescription,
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

    private func resultKeys(_ result: RayToolResult, key: String) -> [String] {
        guard case let .array(items)? = self.output(result)[key] else { return [] }
        return items.compactMap { $0.objectValue?["ref"]?.stringValue }
    }

    private func validArguments(for toolName: String) -> RayJSONValue {
        switch toolName {
        case "tg_read_messages":
            return .object(["refs": .array([.string(self.ref(1).modelReference)])])
        case "tg_search":
            return .object(["query": .string("x")])
        case "tg_message_context":
            return .object(["ref": .string(self.ref(1).modelReference)])
        case "tg_search_chats":
            return .object(["query": .string("x")])
        default:
            return .object([:])
        }
    }

    private func assertReadError(_ actual: RGRayReadToolError?, _ expected: RGRayReadToolError, file: StaticString = #filePath, line: UInt = #line) {
        guard let actual = actual else {
            XCTFail("expected \(expected), got nil", file: file, line: line)
            return
        }
        XCTAssertEqual(actual, expected, file: file, line: line)
    }

    private func runCancelledTool(
        _ name: String,
        arguments: [String: RayJSONValue] = [:],
        context: RayToolExecutionContext,
        configure: (RGRayMockReader) -> Void
    ) async -> (result: RayToolResult, reader: RGRayMockReader) {
        let reader = RGRayMockReader()
        configure(reader)
        let tool = self.tool(name, reader: reader)
        let value = RayJSONValue.object(arguments)
        let result = await Task { () -> RayToolResult in
            return await tool.execute(arguments: value, context: context)
        }.value
        return (result, reader)
    }

    // MARK: - Tool gate

    func testAllToolsDeniedWhenContextTransferDisabledWithZeroReaderCalls() async {
        let reader = RGRayMockReader()
        let tools = RGRayReadTools.make(reader: reader)
        let policy = RayAccessPolicy(allowCurrentChat: true, allowedPeerIDs: [200], allowSearchOutsideCurrentChat: true, allowContextTransfer: false)
        let context = self.makeContext(policy: policy, allowContextTransfer: false)
        for tool in tools {
            reader.calls.removeAll()
            let result = await tool.execute(arguments: self.validArguments(for: tool.definition.name), context: context)
            XCTAssertEqual(result.status, .denied, "tool \(tool.definition.name)")
            XCTAssertEqual(self.output(result)["error"], .string("denied"), "tool \(tool.definition.name)")
            XCTAssertTrue(reader.calls.isEmpty, "tool \(tool.definition.name)")
        }
    }

    func testAllToolsDeniedWhenSnapshotBelongsToAnotherAccount() async {
        let reader = RGRayMockReader()
        let tools = RGRayReadTools.make(reader: reader)
        let foreignSnapshot = self.makeSnapshot(account: RayAccountID("999"))
        let policy = RayAccessPolicy(allowCurrentChat: true, allowedPeerIDs: [200], allowSearchOutsideCurrentChat: true)
        let context = self.makeContext(snapshot: foreignSnapshot, policy: policy)
        for tool in tools {
            reader.calls.removeAll()
            let result = await tool.execute(arguments: self.validArguments(for: tool.definition.name), context: context)
            XCTAssertEqual(result.status, .denied, "tool \(tool.definition.name)")
            XCTAssertEqual(self.output(result)["error"], .string("denied"), "tool \(tool.definition.name)")
            XCTAssertTrue(reader.calls.isEmpty, "tool \(tool.definition.name)")
        }
    }

    func testAllToolsDeniedWhenReaderBelongsToAnotherAccount() async {
        let reader = EdgeForeignAccountReader()
        let tools = RGRayReadTools.make(reader: reader)
        let policy = RayAccessPolicy(allowCurrentChat: true, allowedPeerIDs: [200], allowSearchOutsideCurrentChat: true)
        let context = self.makeContext(policy: policy)
        for tool in tools {
            let result = await tool.execute(arguments: self.validArguments(for: tool.definition.name), context: context)
            XCTAssertEqual(result.status, .denied, "tool \(tool.definition.name)")
            XCTAssertEqual(self.output(result)["error"], .string("denied"), "tool \(tool.definition.name)")
        }
        XCTAssertTrue(reader.calls.isEmpty)
    }

    // MARK: - History limit cap

    func testHistoryUnreadAndMyMessagesCapLimitByPolicyMaxHistoryLimit() async {
        let reader = RGRayMockReader()
        let policy = RayAccessPolicy(allowCurrentChat: true, maxHistoryLimit: 3)
        let context = self.makeContext(policy: policy)

        let historyMessages = (1 ... 5).map { self.makeMessage(self.ref(Int32($0)), text: "m\($0)", topicID: 42) }
        reader.historyResult = .success(RayTelegramHistoryPage(messages: historyMessages, hasMore: false, nextCursor: nil, partial: false, note: nil))
        let history = await self.tool("tg_history", reader: reader).execute(arguments: .object(["limit": .int(20)]), context: context)
        XCTAssertEqual(history.status, .ok)
        XCTAssertEqual(reader.historyRequests.last?.limit, 3)
        XCTAssertEqual(self.resultKeys(history, key: "messages").count, 3)
        XCTAssertEqual(self.output(history)["partial"], .bool(true))

        let unreadMessages = (1 ... 5).map { self.makeMessage(self.ref(10 + Int32($0)), text: "u\($0)", topicID: 42, unread: true) }
        reader.unreadResult = .success(RayTelegramHistoryPage(messages: unreadMessages, hasMore: false, nextCursor: nil, partial: false, note: nil))
        let unread = await self.tool("tg_unread", reader: reader).execute(arguments: .object(["limit": .int(20)]), context: context)
        XCTAssertEqual(unread.status, .ok)
        XCTAssertEqual(reader.unreadRequests.last?.limit, 3)
        XCTAssertEqual(self.resultKeys(unread, key: "messages").count, 3)
        XCTAssertEqual(self.output(unread)["partial"], .bool(true))

        let mineMessages = (1 ... 5).map { self.makeMessage(self.ref(20 + Int32($0)), text: "my\($0)", outgoing: true, topicID: 42) }
        reader.myMessagesResult = .success(mineMessages)
        let mine = await self.tool("tg_my_messages", reader: reader).execute(arguments: .object(["limit": .int(20)]), context: context)
        XCTAssertEqual(mine.status, .ok)
        XCTAssertEqual(reader.myMessagesRequests.last?.limit, 3)
        XCTAssertEqual(self.resultKeys(mine, key: "messages").count, 3)
        XCTAssertEqual(self.output(mine)["partial"], .bool(true))
    }

    func testHistoryLimitCapClampsNonPositivePolicyToAtLeastOne() async {
        let reader = RGRayMockReader()
        let policy = RayAccessPolicy(allowCurrentChat: true, maxHistoryLimit: 0)
        let context = self.makeContext(policy: policy)
        reader.historyResult = .success(RayTelegramHistoryPage(messages: [], hasMore: false, nextCursor: nil, partial: false, note: nil))
        let result = await self.tool("tg_history", reader: reader).execute(arguments: .object(["limit": .int(20)]), context: context)
        XCTAssertEqual(result.status, .ok)
        XCTAssertEqual(reader.historyRequests.last?.limit, 1)
    }

    // MARK: - Access policy edges

    func testGrantedCurrentPeerHiddenWhenAllowCurrentChatDisabled() {
        let snapshot = self.makeSnapshot(currentPeerID: 100, threadID: 42)
        let policy = RayAccessPolicy(allowCurrentChat: false, allowedPeerIDs: [100, 200], allowSearchOutsideCurrentChat: true)
        let access = RGRayReadAccess(accountID: self.account, snapshot: snapshot, policy: policy)
        XCTAssertFalse(access.allowsChat(peerID: 100))
        XCTAssertTrue(access.allowsChat(peerID: 200))
        XCTAssertNotNil(access.checkChat(peerID: 100, threadID: nil))
        XCTAssertNotNil(access.checkSearch(peerID: 100, includeOtherChats: false))
        XCTAssertNil(access.checkChat(peerID: 200, threadID: nil))
        XCTAssertEqual(access.visiblePeerIDs, [200])
        XCTAssertFalse(access.visiblePeerIDs.contains(100))
        XCTAssertEqual(access.searchableOtherPeerIDs, [200])
        XCTAssertFalse(access.searchableOtherPeerIDs.contains(100))
        self.assertReadError(access.checkMessageRef(self.ref(1)), .denied("chat is outside the allowed scope"))
        XCTAssertNil(access.checkMessageRef(self.ref(1, peerID: 200, threadID: nil)))
    }

    func testOnlyGrantedCurrentPeerGivesNoVisibleOrSearchablePeers() {
        let snapshot = self.makeSnapshot(currentPeerID: 100, threadID: 42)
        let policy = RayAccessPolicy(allowCurrentChat: false, allowedPeerIDs: [100], allowSearchOutsideCurrentChat: true)
        let access = RGRayReadAccess(accountID: self.account, snapshot: snapshot, policy: policy)
        XCTAssertFalse(access.allowsChat(peerID: 100))
        XCTAssertEqual(access.visiblePeerIDs, [])
        XCTAssertEqual(access.searchableOtherPeerIDs, [])
        XCTAssertNotNil(access.checkSearch(peerID: 100, includeOtherChats: false))
        XCTAssertNotNil(access.checkChat(peerID: 100, threadID: nil))
    }

    func testSearchableOtherPeerIDsExcludeCurrentPeerWhenAllowed() {
        let snapshot = self.makeSnapshot(currentPeerID: 100, threadID: 42)
        let policy = RayAccessPolicy(allowCurrentChat: true, allowedPeerIDs: [100, 200, 300], allowSearchOutsideCurrentChat: true)
        let access = RGRayReadAccess(accountID: self.account, snapshot: snapshot, policy: policy)
        XCTAssertTrue(access.allowsChat(peerID: 100))
        XCTAssertEqual(access.visiblePeerIDs, [100, 200, 300])
        XCTAssertEqual(access.searchableOtherPeerIDs, [200, 300])
        XCTAssertFalse(access.searchableOtherPeerIDs.contains(100))
    }

    // MARK: - Refs and formats

    func testRefCodecAcceptsInt64Int32BoundariesAndLeadingZeros() {
        let maxPeerRef = "9223372036854775807:2147483647:2147483647:9223372036854775807"
        switch RGRayReadRefCodec.parseMessageRef(maxPeerRef, accountID: self.account) {
        case let .success(ref):
            XCTAssertEqual(ref.peerID, Int64.max)
            XCTAssertEqual(ref.namespace, Int32.max)
            XCTAssertEqual(ref.messageID, Int32.max)
            XCTAssertEqual(ref.threadID, Int64.max)
            XCTAssertEqual(ref.modelReference, maxPeerRef)
            XCTAssertEqual(RGRayReadRefCodec.link(for: ref), "[[tg:\(maxPeerRef)]]")
        case let .failure(error):
            XCTFail("unexpected failure: \(error)")
        }

        let minPeerRef = "-9223372036854775808:0:1"
        switch RGRayReadRefCodec.parseMessageRef(minPeerRef, accountID: self.account) {
        case let .success(ref):
            XCTAssertEqual(ref.peerID, Int64.min)
            XCTAssertNil(ref.threadID)
            XCTAssertEqual(ref.modelReference, "-9223372036854775808:0:1")
            XCTAssertEqual(RGRayReadRefCodec.link(for: ref), "[[tg:-9223372036854775808:0:1]]")
        case let .failure(error):
            XCTFail("unexpected failure: \(error)")
        }

        // The decimal parser accepts leading zeros and the model reference normalizes them.
        switch RGRayReadRefCodec.parseMessageRef("007:00:0001:0042", accountID: self.account) {
        case let .success(ref):
            XCTAssertEqual(ref.peerID, 7)
            XCTAssertEqual(ref.namespace, 0)
            XCTAssertEqual(ref.messageID, 1)
            XCTAssertEqual(ref.threadID, 42)
            XCTAssertEqual(ref.modelReference, "7:0:1:42")
            XCTAssertEqual(RGRayReadRefCodec.link(for: ref), "[[tg:7:0:1:42]]")
        case let .failure(error):
            XCTFail("unexpected failure: \(error)")
        }

        if case .success = RGRayReadRefCodec.parseMessageRef("100:0:1:-9223372036854775808", accountID: self.account) {
            XCTFail("expected Int64.min thread to be rejected")
        }
        let bad = [
            "9223372036854775808:0:1",
            "-9223372036854775809:0:1",
            "100:2147483648:1",
            "100:0:2147483648",
            "100:0:1:9223372036854775808",
            "100:0:1:0",
            "100:0:1:",
            "100::1",
            ":0:1",
            "00:0:1",
            "-0:0:1",
            "0000000000000000000001:0:1"
        ]
        for raw in bad {
            switch RGRayReadRefCodec.parseMessageRef(raw, accountID: self.account) {
            case .success:
                XCTFail("expected failure for \(raw)")
            case .failure:
                break
            }
        }
    }

    func testRefValidationAndChatRefBoundaries() {
        let valid = RayTelegramMessageRef(accountID: self.account, peerID: Int64.min, namespace: Int32.max, messageID: Int32.max, threadID: Int64.max)
        XCTAssertTrue(RGRayReadRefCodec.isValid(valid))
        XCTAssertFalse(RGRayReadRefCodec.isValid(RayTelegramMessageRef(accountID: self.account, peerID: 0, namespace: 0, messageID: 1)))
        XCTAssertFalse(RGRayReadRefCodec.isValid(RayTelegramMessageRef(accountID: self.account, peerID: 1, namespace: -1, messageID: 1)))
        XCTAssertFalse(RGRayReadRefCodec.isValid(RayTelegramMessageRef(accountID: self.account, peerID: 1, namespace: 0, messageID: 0)))
        XCTAssertFalse(RGRayReadRefCodec.isValid(RayTelegramMessageRef(accountID: self.account, peerID: 1, namespace: 0, messageID: 1, threadID: 0)))
        XCTAssertFalse(RGRayReadRefCodec.isValid(RayTelegramMessageRef(accountID: self.account, peerID: 1, namespace: 0, messageID: 1, threadID: -1)))
        XCTAssertFalse(RGRayReadRefCodec.isValidPeerID(0))
        XCTAssertTrue(RGRayReadRefCodec.isValidPeerID(Int64.min))
        XCTAssertTrue(RGRayReadRefCodec.isValidPeerID(Int64.max))

        switch RGRayReadRefCodec.parseChatRef(peerIDString: "-9223372036854775808", threadIDString: "9223372036854775807", accountID: self.account) {
        case let .success(ref):
            XCTAssertEqual(ref.accountID, self.account)
            XCTAssertEqual(ref.peerID, Int64.min)
            XCTAssertEqual(ref.threadID, Int64.max)
        case let .failure(error):
            XCTFail("unexpected failure: \(error)")
        }

        switch RGRayReadRefCodec.parseChatRef(peerIDString: "0100", threadIDString: "0007", accountID: self.account) {
        case let .success(ref):
            XCTAssertEqual(ref.peerID, 100)
            XCTAssertEqual(ref.threadID, 7)
        case let .failure(error):
            XCTFail("unexpected failure: \(error)")
        }

        let badPairs: [(String, String?)] = [
            ("0", nil), ("00", nil), ("-0", nil), ("9223372036854775808", nil), ("", nil),
            ("100", "0"), ("100", "-0"), ("100", "-1"), ("100", "9223372036854775808"),
            ("100", ""), ("100", " 7"), ("100", "+7")
        ]
        for (peer, thread) in badPairs {
            switch RGRayReadRefCodec.parseChatRef(peerIDString: peer, threadIDString: thread, accountID: self.account) {
            case .success:
                XCTFail("expected failure for peer \(peer) thread \(String(describing: thread))")
            case .failure:
                break
            }
        }
    }

    func testAccessCheckMessageRefRejectsMalformedForeignAndTopicMismatch() {
        let snapshot = self.makeSnapshot(currentPeerID: 100, threadID: 42)
        let policy = RayAccessPolicy(allowCurrentChat: true, allowedPeerIDs: [200], allowSearchOutsideCurrentChat: true)
        let access = RGRayReadAccess(accountID: self.account, snapshot: snapshot, policy: policy)
        XCTAssertNil(access.checkMessageRef(self.ref(1, peerID: 200, threadID: 7)))
        XCTAssertNil(access.checkMessageRef(self.ref(1, peerID: 100, threadID: 42)))

        let foreignMalformed = RayTelegramMessageRef(accountID: RayAccountID("999"), peerID: 0, namespace: -1, messageID: 0, threadID: -1)
        self.assertReadError(access.checkMessageRef(foreignMalformed), .denied("reference belongs to another account"))
        self.assertReadError(access.checkMessageRef(self.ref(1, peerID: 0, threadID: 42)), .invalidArgument("reference is malformed"))
        self.assertReadError(access.checkMessageRef(self.ref(1, peerID: 100, namespace: -1)), .invalidArgument("reference is malformed"))
        self.assertReadError(access.checkMessageRef(self.ref(0, peerID: 100)), .invalidArgument("reference is malformed"))
        self.assertReadError(access.checkMessageRef(self.ref(1, peerID: 100, threadID: 0)), .invalidArgument("reference is malformed"))
        self.assertReadError(access.checkMessageRef(self.ref(1, peerID: 100, threadID: 41)), .denied("topic is outside the current scope"))
        self.assertReadError(access.checkMessageRef(self.ref(1, peerID: 300, threadID: nil)), .denied("chat is outside the allowed scope"))
    }

    func testModelReferenceCitationLinkAndChatRefObjectFormats() {
        let plain = RayTelegramMessageRef(accountID: self.account, peerID: -1_001_234_567_890, namespace: 2, messageID: 77, threadID: nil)
        XCTAssertEqual(plain.modelReference, "-1001234567890:2:77")
        XCTAssertEqual(RGRayReadRefCodec.link(for: plain), "[[tg:-1001234567890:2:77]]")

        let threaded = RayTelegramMessageRef(accountID: self.account, peerID: 100, namespace: 0, messageID: 1, threadID: 9_223_372_036_854_775_807)
        XCTAssertEqual(threaded.modelReference, "100:0:1:9223372036854775807")
        XCTAssertEqual(RGRayReadRefCodec.link(for: threaded), "[[tg:100:0:1:9223372036854775807]]")

        let withThread = RGRayReadChatFormatter.refObject(RayTelegramChatRef(accountID: self.account, peerID: 200, threadID: 7), threadTitle: "Тема [[tg:1:0:1]]")
        XCTAssertEqual(withThread["peerId"], .string("200"))
        XCTAssertEqual(withThread["accountId"], .string("100"))
        XCTAssertEqual(withThread["threadId"], .string("7"))
        guard case let .string(title)? = withThread["threadTitle"] else {
            XCTFail("missing threadTitle")
            return
        }
        XCTAssertFalse(title.contains("[["))
        XCTAssertFalse(title.contains("]]"))

        let withoutThread = RGRayReadChatFormatter.refObject(RayTelegramChatRef(accountID: self.account, peerID: 200, threadID: nil))
        XCTAssertEqual(withoutThread["peerId"], .string("200"))
        XCTAssertNil(withoutThread["threadId"])
        XCTAssertNil(withoutThread["threadTitle"])
    }

    // MARK: - Untrusted text and dates

    func testMarkerEscapingSanitizerBoundariesAndControlCharacters() {
        XCTAssertEqual(RGRayReadUntrustedText.escapeMarkers(""), "")
        XCTAssertEqual(RGRayReadUntrustedText.escapeMarkers("[["), "[\u{200B}[")
        XCTAssertEqual(RGRayReadUntrustedText.escapeMarkers("]]"), "]\u{200B}]")

        let marker = "a[[tg:1:0:1]]b"
        for maxLength in 1 ... 20 {
            let sanitized = RGRayReadUntrustedText.sanitize(marker, maxLength: maxLength)
            XCTAssertFalse(sanitized.contains("[["), "maxLength \(maxLength)")
            XCTAssertFalse(sanitized.contains("]]"), "maxLength \(maxLength)")
            XCTAssertLessThanOrEqual(sanitized.count, maxLength + 1, "maxLength \(maxLength)")
        }

        XCTAssertEqual(RGRayReadUntrustedText.sanitize("abcd", maxLength: 4), "abcd")
        XCTAssertEqual(RGRayReadUntrustedText.sanitize("abcde", maxLength: 4), "abcd…")
        XCTAssertEqual(RGRayReadUntrustedText.sanitize("[[", maxLength: 3), "[\u{200B}[")
        XCTAssertEqual(RGRayReadUntrustedText.sanitize("", maxLength: 10), "")
        XCTAssertEqual(RGRayReadUntrustedText.sanitize("abc", maxLength: -1), "")

        let controls = "a\u{000B}\u{000C}\u{007F}\u{202A}\u{202E}\u{2066}\u{2069}b\tc"
        XCTAssertEqual(RGRayReadUntrustedText.sanitize(controls, maxLength: 100), "ab\tc")

        let longTitle = RGRayReadUntrustedText.sanitizeTitle(String(repeating: "a", count: 205))
        XCTAssertEqual(longTitle.count, RGRayReadLimits.maxTitleLength + 1)
        XCTAssertTrue(longTitle.hasSuffix("…"))
        let longAuthor = RGRayReadUntrustedText.sanitizeAuthor(String(repeating: "b", count: 125))
        XCTAssertEqual(longAuthor.count, RGRayReadLimits.maxAuthorLength + 1)
        XCTAssertTrue(longAuthor.hasSuffix("…"))
    }

    func testDateParsingFractionalOffsetsLocalPatternsAndInclusiveDayEnd() {
        let utc = TimeZone(secondsFromGMT: 0)!
        let fractional = RGRayReadDate.parseFilter("2026-12-11T12:00:00.500+03:00", timeZone: utc, endOfDayForDateOnly: false)
        XCTAssertEqual(fractional?.timeIntervalSince1970 ?? 0, 1_796_979_600.5, accuracy: 0.0005)

        let zulu = RGRayReadDate.parseFilter("2026-12-11T09:00:00Z", timeZone: self.moscow, endOfDayForDateOnly: false)
        XCTAssertEqual(zulu?.timeIntervalSince1970 ?? 0, 1_796_979_600.0, accuracy: 0.001)

        for raw in [" 2026-12-11 12:00:00 ", "2026-12-11 12:00", "2026-12-11T12:00:00", "2026-12-11T12:00"] {
            let parsed = RGRayReadDate.parseFilter(raw, timeZone: utc, endOfDayForDateOnly: false)
            XCTAssertEqual(parsed?.timeIntervalSince1970 ?? 0, 1_796_990_400.0, accuracy: 0.001, raw)
        }

        let dayStart = RGRayReadDate.parseFilter("2026-12-11", timeZone: self.moscow, endOfDayForDateOnly: false)!
        let dayEnd = RGRayReadDate.parseFilter("2026-12-11", timeZone: self.moscow, endOfDayForDateOnly: true)!
        XCTAssertEqual(dayStart.timeIntervalSince1970, 1_796_936_400.0, accuracy: 0.001)
        XCTAssertEqual(dayEnd.timeIntervalSince(dayStart), 86_400.0 - 0.001, accuracy: 0.01)
        XCTAssertTrue(RGRayReadContentPolicy.matchesDate(dayStart, from: dayStart, to: dayEnd))
        XCTAssertTrue(RGRayReadContentPolicy.matchesDate(dayEnd, from: dayStart, to: dayEnd))
        XCTAssertFalse(RGRayReadContentPolicy.matchesDate(dayEnd.addingTimeInterval(0.001), from: dayStart, to: dayEnd))
        XCTAssertFalse(RGRayReadContentPolicy.matchesDate(dayStart.addingTimeInterval(-0.001), from: dayStart, to: dayEnd))

        let newYork = TimeZone(secondsFromGMT: -5 * 3600)!
        XCTAssertEqual(RGRayReadDate.format(Date(timeIntervalSince1970: 1_796_979_600.0), timeZone: newYork), "2026-12-11T04:00:00-05:00")
        XCTAssertNil(RGRayReadDate.parseFilter("", timeZone: utc, endOfDayForDateOnly: false))
        XCTAssertNil(RGRayReadDate.parseFilter("   ", timeZone: utc, endOfDayForDateOnly: false))
    }

    // MARK: - Content policy and scoped validation

    func testContentPolicyChatReadabilityGeneralTopicAndCombinedFilters() {
        XCTAssertTrue(RGRayReadContentPolicy.isReadableChat(self.makeChat(canReadHistory: true)))
        XCTAssertFalse(RGRayReadContentPolicy.isReadableChat(self.makeChat(canReadHistory: false)))
        XCTAssertFalse(RGRayReadContentPolicy.isReadableChat(self.makeChat(protection: RayTelegramChatProtection(isHidden: true))))
        XCTAssertFalse(RGRayReadContentPolicy.isReadableChat(self.makeChat(protection: RayTelegramChatProtection(isBlocked: true), canReadHistory: false)))

        let general = self.makeMessage(self.ref(1), topicID: 1)
        XCTAssertTrue(RGRayReadContentPolicy.matchesTopic(general, topicID: nil))
        XCTAssertTrue(RGRayReadContentPolicy.matchesTopic(general, topicID: 1))
        XCTAssertFalse(RGRayReadContentPolicy.matchesTopic(general, topicID: 2))
        XCTAssertFalse(RGRayReadContentPolicy.matchesTopic(general, topicID: 0))

        let otherTopic = self.makeMessage(self.ref(2), topicID: 2)
        XCTAssertFalse(RGRayReadContentPolicy.matchesTopic(otherTopic, topicID: 1))
        XCTAssertTrue(RGRayReadContentPolicy.matchesTopic(otherTopic, topicID: 2))

        let plain = self.makeMessage(self.ref(3), topicID: nil)
        XCTAssertTrue(RGRayReadContentPolicy.matchesTopic(plain, topicID: 1))
        XCTAssertFalse(RGRayReadContentPolicy.matchesTopic(plain, topicID: 0))
        XCTAssertFalse(RGRayReadContentPolicy.matchesTopic(plain, topicID: 2))

        let ref = self.ref(4)
        let date = self.inRange
        XCTAssertFalse(RGRayReadContentPolicy.matches(self.makeMessage(ref, topicID: 2), fromUserID: nil, fromDate: date, toDate: date, topicID: 1, protection: .open))
        XCTAssertFalse(RGRayReadContentPolicy.matches(self.makeMessage(ref, topicID: 1), fromUserID: 7, fromDate: date, toDate: date, topicID: 1, protection: RayTelegramChatProtection(isPasscodeProtected: true)))
        XCTAssertFalse(RGRayReadContentPolicy.matches(self.makeMessage(ref, topicID: 1, restrictions: ["no_copy"]), fromUserID: nil, fromDate: nil, toDate: nil, topicID: nil, protection: .open))
        XCTAssertTrue(RGRayReadContentPolicy.matches(self.makeMessage(ref, authorID: 7, date: date, topicID: 1), fromUserID: 7, fromDate: date, toDate: date, topicID: 1, protection: .open))
        XCTAssertFalse(RGRayReadContentPolicy.matches(self.makeMessage(ref, authorID: 8, date: date, topicID: 1), fromUserID: 7, fromDate: nil, toDate: nil, topicID: nil, protection: .open))
    }

    func testAllowsProtectedEnforcesAccountScopeAndTopic() {
        let snapshot = self.makeSnapshot(currentPeerID: 100, threadID: 42)
        let policy = RayAccessPolicy(allowCurrentChat: true, allowedPeerIDs: [200], allowSearchOutsideCurrentChat: true)
        let access = RGRayReadAccess(accountID: self.account, snapshot: snapshot, policy: policy)
        XCTAssertTrue(access.allowsProtected(ref: self.ref(1, peerID: 100, threadID: 42), actualThreadID: nil))
        XCTAssertTrue(access.allowsProtected(ref: self.ref(1, peerID: 100, threadID: nil), actualThreadID: 42))
        XCTAssertFalse(access.allowsProtected(ref: self.ref(1, peerID: 100, threadID: 42), actualThreadID: 41))
        XCTAssertFalse(access.allowsProtected(ref: self.ref(1, peerID: 100, threadID: 41), actualThreadID: nil))
        XCTAssertFalse(access.allowsProtected(ref: self.ref(1, peerID: 100, threadID: nil), actualThreadID: nil))
        XCTAssertTrue(access.allowsProtected(ref: self.ref(1, peerID: 200, threadID: nil), actualThreadID: nil))
        XCTAssertFalse(access.allowsProtected(ref: self.ref(1, peerID: 300, threadID: nil), actualThreadID: nil))

        let foreign = RGRayReadAccess(accountID: RayAccountID("999"), snapshot: snapshot, policy: policy)
        XCTAssertFalse(foreign.allowsProtected(ref: self.ref(1, peerID: 100, threadID: 42), actualThreadID: 42))
    }

    func testScopedMessageValidationChecksAccountScopeProtectionAndTopic() {
        let snapshot = self.makeSnapshot(currentPeerID: 100, threadID: 42)
        let policy = RayAccessPolicy(allowCurrentChat: true, allowedPeerIDs: [200], allowSearchOutsideCurrentChat: true)
        let context = self.makeContext(snapshot: snapshot, policy: policy)
        let gate = RGRayReadToolGate(context: context)
        let currentRef = self.ref(1, peerID: 100, threadID: 42)
        XCTAssertTrue(RGRayReadToolFilters.isValidScopedMessage(self.makeMessage(currentRef, topicID: 42), accountID: self.account, gate: gate))
        XCTAssertFalse(RGRayReadToolFilters.isValidScopedMessage(self.makeMessage(currentRef, topicID: 41), accountID: self.account, gate: gate))
        XCTAssertFalse(RGRayReadToolFilters.isValidScopedMessage(self.makeMessage(self.ref(1, account: RayAccountID("999")), topicID: 42), accountID: self.account, gate: gate))
        XCTAssertFalse(RGRayReadToolFilters.isValidScopedMessage(self.makeMessage(self.ref(1, peerID: 300, threadID: nil), topicID: nil), accountID: self.account, gate: gate))
        XCTAssertFalse(RGRayReadToolFilters.isValidScopedMessage(self.makeMessage(currentRef, topicID: 42, paid: true), accountID: self.account, gate: gate))
        XCTAssertTrue(RGRayReadToolFilters.isValidScopedMessage(self.makeMessage(self.ref(1, peerID: 200, threadID: nil), topicID: nil), accountID: self.account, gate: gate))
    }

    // MARK: - Output and formatter edges

    func testSanitizedNoteAndReadToolErrorMappingEdges() {
        XCTAssertEqual(RGRayReadOutput.sanitizedNote(nil), .null)
        XCTAssertEqual(RGRayReadOutput.sanitizedNote(""), .null)
        XCTAssertEqual(RGRayReadOutput.sanitizedNote("заметка"), .string("заметка"))

        let longNote = RGRayReadOutput.sanitizedNote("[[tg:1:0:1]]" + String(repeating: "x", count: 400))
        guard case let .string(noteText) = longNote else {
            XCTFail("expected sanitized note string")
            return
        }
        XCTAssertFalse(noteText.contains("[["))
        XCTAssertFalse(noteText.contains("]]"))
        XCTAssertTrue(noteText.hasSuffix("…"))
        XCTAssertEqual(noteText.count, RGRayReadLimits.maxNoteLength + 1)

        XCTAssertEqual(RayTelegramError.notFound.readToolError, .unavailable("not found"))
        XCTAssertEqual(RayTelegramError.unavailable.readToolError, .unavailable("unavailable"))
        XCTAssertEqual(RayTelegramError.protected(reason: "locked").readToolError, .denied("locked"))
        XCTAssertEqual(RayTelegramError.protected(reason: nil).readToolError, .denied("chat is protected"))
        XCTAssertEqual(RayTelegramError.forbidden("nope").readToolError, .denied("nope"))
        XCTAssertEqual(RayTelegramError.noSelection.readToolError, .unavailable("nothing is selected"))
        XCTAssertEqual(RayTelegramError.ambiguous("many").readToolError, .failed("many"))
        XCTAssertEqual(RayTelegramError.unsupported("no").readToolError, .unavailable("no"))
        XCTAssertEqual(RayTelegramError.network("offline").readToolError, .failed("offline"))
        XCTAssertEqual(RayTelegramError.cancelled.readToolError, .cancelled)
        XCTAssertEqual(RayTelegramError.failed("bad").readToolError, .failed("bad"))

        XCTAssertEqual(RGRayReadToolError.invalidArgument("x").status, .error)
        XCTAssertEqual(RGRayReadToolError.failed("x").status, .error)
        XCTAssertEqual(RGRayReadToolError.denied("x").status, .denied)
        XCTAssertEqual(RGRayReadToolError.unavailable("x").status, .unavailable)
        XCTAssertEqual(RGRayReadToolError.cancelled.status, .interrupted)
        XCTAssertEqual(RGRayReadToolError.cancelled.code, "cancelled")
    }

    func testMessageFormatterAuthorFallbacksOptionalFieldsAndDropsUnformattable() {
        let formatter = RGRayReadMessageFormatter(accountID: self.account, timeZone: self.moscow)
        let ref = self.ref(700, peerID: 100, threadID: nil)
        let reply = self.ref(699, peerID: 100, threadID: nil)
        let outgoing = self.makeMessage(
            ref,
            text: nil,
            caption: "подпись",
            mediaDescription: "фото",
            authorID: nil,
            authorName: "",
            date: self.inRange,
            editDate: self.inRange.addingTimeInterval(60),
            outgoing: true,
            topicID: nil,
            unread: false,
            replyTo: reply,
            albumID: ""
        )
        guard let object = formatter.messageObject(outgoing) else {
            XCTFail("expected message object")
            return
        }
        XCTAssertEqual(object["author"], .string("you"))
        XCTAssertNil(object["authorId"])
        XCTAssertNil(object["threadId"])
        XCTAssertNil(object["albumId"])
        XCTAssertEqual(object["edited"], .bool(true))
        XCTAssertNil(object["unread"])
        XCTAssertEqual(object["replyTo"], .string("100:0:699"))
        XCTAssertEqual(object["link"], .string("[[tg:100:0:700]]"))
        guard case let .string(text)? = object["text"] else {
            XCTFail("missing text")
            return
        }
        XCTAssertEqual(text, "подпись [фото]")

        let incoming = self.makeMessage(self.ref(701, threadID: nil), text: "вход", authorName: nil, topicID: nil, unread: true)
        guard let incomingObject = formatter.messageObject(incoming) else {
            XCTFail("expected incoming object")
            return
        }
        XCTAssertEqual(incomingObject["author"], .string("unknown"))
        XCTAssertEqual(incomingObject["unread"], .bool(true))

        let good = self.makeMessage(self.ref(702, threadID: nil), text: "ok", topicID: nil)
        let paid = self.makeMessage(self.ref(703, threadID: nil), text: "paid", topicID: nil, paid: true)
        let bounded = formatter.boundedMessages([good, paid], budgetCharacters: 10_000)
        XCTAssertEqual(bounded.objects.count, 1)
        XCTAssertTrue(bounded.partial)
        XCTAssertEqual(bounded.objects.first?.objectValue?["ref"], .string("100:0:702"))
    }

    func testChatFormatterClampsCountsSanitizesRestrictionsAndHidesUnreadableHistory() {
        let info = self.makeChat(
            peerID: 100,
            title: "Чат [[tg:1:0:1]]",
            username: "",
            protection: RayTelegramChatProtection(reason: "причина [[tg:1:0:1]]"),
            restrictions: ["no_copy [[tg:1:0:1]]"],
            unreadCount: -3,
            participantsCount: -5,
            canSendMessages: false
        )
        let object = RGRayReadChatFormatter.chatObject(info, accountID: self.account)
        XCTAssertNotNil(object)
        XCTAssertEqual(object?["unreadCount"], .int(0))
        XCTAssertEqual(object?["participantsCount"], .int(0))
        XCTAssertNil(object?["username"])
        guard case let .string(title)? = object?["title"] else {
            XCTFail("missing title")
            return
        }
        XCTAssertFalse(title.contains("[["))
        guard case let .array(restrictions)? = object?["restrictions"], case let .string(restriction)? = restrictions.first else {
            XCTFail("missing restrictions")
            return
        }
        XCTAssertFalse(restriction.contains("[["))
        guard case let .string(reason)? = object?["protectionReason"] else {
            XCTFail("missing protectionReason")
            return
        }
        XCTAssertFalse(reason.contains("[["))

        let unreadable = self.makeChat(peerID: 100, title: "Hidden", canReadHistory: false)
        XCTAssertFalse(RGRayReadContentPolicy.isReadableChat(unreadable))
        XCTAssertNil(RGRayReadChatFormatter.chatObject(unreadable, accountID: self.account))
    }

    func testGateResolvePeerAndThreadEdgesWithoutCurrentChat() {
        let snapshot = self.makeSnapshot(currentPeerID: nil, threadID: nil)
        let policy = RayAccessPolicy(allowCurrentChat: true, allowedPeerIDs: [200], allowSearchOutsideCurrentChat: true)
        let context = self.makeContext(snapshot: snapshot, policy: policy)
        let gate = RGRayReadToolGate(context: context)

        XCTAssertThrowsError(try gate.resolvePeerID(nil)) { error in
            guard let toolError = error as? RGRayReadToolError else {
                XCTFail("expected read tool error")
                return
            }
            XCTAssertEqual(toolError, .unavailable("there is no current chat"))
        }
        XCTAssertThrowsError(try gate.resolvePeerID("0")) { error in
            guard let toolError = error as? RGRayReadToolError else {
                XCTFail("expected read tool error")
                return
            }
            XCTAssertEqual(toolError, .invalidArgument("peer_id must be a decimal Int64 string"))
        }
        XCTAssertThrowsError(try gate.resolveThreadID("0", peerID: 200)) { error in
            guard let toolError = error as? RGRayReadToolError else {
                XCTFail("expected read tool error")
                return
            }
            XCTAssertEqual(toolError, .invalidArgument("thread_id must be a positive decimal Int64 string"))
        }
        XCTAssertEqual(try? gate.resolvePeerID("0200"), 200)
        XCTAssertEqual(try? gate.resolveThreadID("0007", peerID: 200), 7)
        do {
            let threadID = try gate.resolveThreadID(nil, peerID: 200)
            XCTAssertNil(threadID)
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    // MARK: - Tool edge cases

    func testSearchRejectsGlobalOutsideScopeAndMalformedArgumentsBeforeReader() async {
        let reader = RGRayMockReader()
        let defaultContext = self.makeContext()

        let noChatContext = self.makeContext(snapshot: self.makeSnapshot(currentPeerID: nil, threadID: nil), policy: RayAccessPolicy(allowCurrentChat: true))
        let noChat = await self.tool("tg_search", reader: reader).execute(arguments: .object(["query": .string("x")]), context: noChatContext)
        XCTAssertEqual(noChat.status, .unavailable)
        XCTAssertEqual(self.output(noChat)["error"], .string("unavailable"))

        let noAllowedPeersPolicy = RayAccessPolicy(allowCurrentChat: true, allowedPeerIDs: [], allowSearchOutsideCurrentChat: true)
        let noAllowedPeersContext = self.makeContext(policy: noAllowedPeersPolicy)
        let noAllowedPeers = await self.tool("tg_search", reader: reader).execute(arguments: .object(["query": .string("x"), "include_other_chats": .bool(true)]), context: noAllowedPeersContext)
        XCTAssertEqual(noAllowedPeers.status, .denied)

        let noSearchOutsidePolicy = RayAccessPolicy(allowCurrentChat: true, allowedPeerIDs: [200], allowSearchOutsideCurrentChat: false)
        let noSearchOutsideContext = self.makeContext(policy: noSearchOutsidePolicy)
        let grantedPeer = await self.tool("tg_search", reader: reader).execute(arguments: .object(["query": .string("x"), "peer_id": .string("200")]), context: noSearchOutsideContext)
        XCTAssertEqual(grantedPeer.status, .denied)

        let longQuery = await self.tool("tg_search", reader: reader).execute(arguments: .object(["query": .string(String(repeating: "a", count: 201))]), context: defaultContext)
        XCTAssertEqual(longQuery.status, .error)

        let topicMismatch = await self.tool("tg_search", reader: reader).execute(arguments: .object(["query": .string("x"), "thread_id": .string("7"), "topic_id": .string("8")]), context: defaultContext)
        XCTAssertEqual(topicMismatch.status, .error)

        let badOffset = await self.tool("tg_search", reader: reader).execute(arguments: .object(["query": .string("x"), "offset": .int(1001)]), context: defaultContext)
        XCTAssertEqual(badOffset.status, .error)

        let badLimit = await self.tool("tg_search", reader: reader).execute(arguments: .object(["query": .string("x"), "limit": .int(0)]), context: defaultContext)
        XCTAssertEqual(badLimit.status, .error)

        XCTAssertTrue(reader.calls.isEmpty)
    }

    func testReadMessagesRejectsMalformedRefsAndDeduplicatesAtThirtyBoundary() async {
        let reader = RGRayMockReader()
        let context = self.makeContext()
        let first = self.ref(1).modelReference

        let malformedAfterValid = await self.tool("tg_read_messages", reader: reader).execute(arguments: .object(["refs": .array([.string(first), .string("100:0:1:42:extra")])]), context: context)
        XCTAssertEqual(malformedAfterValid.status, .error)
        let nonString = await self.tool("tg_read_messages", reader: reader).execute(arguments: .object(["refs": .array([.string(first), .int(7)])]), context: context)
        XCTAssertEqual(nonString.status, .error)
        let zeroThread = await self.tool("tg_read_messages", reader: reader).execute(arguments: .object(["refs": .array([.string("100:0:1:0")])]), context: context)
        XCTAssertEqual(zeroThread.status, .error)
        XCTAssertTrue(reader.calls.isEmpty)

        let duplicate = await self.tool("tg_read_messages", reader: reader).execute(arguments: .object(["refs": .array([.string(first), .string(first)])]), context: context)
        XCTAssertEqual(duplicate.status, .unavailable)
        XCTAssertEqual(reader.readMessageRequests.last?.map(\.modelReference), [first])

        let boundaryReader = RGRayMockReader()
        let refs = (1 ... 30).map { RayJSONValue.string("100:0:\($0):42") }
        let boundary = await self.tool("tg_read_messages", reader: boundaryReader).execute(arguments: .object(["refs": .array(refs)]), context: context)
        XCTAssertEqual(boundary.status, .unavailable)
        XCTAssertEqual(boundaryReader.readMessageRequests.last?.count, 30)
        guard case let .array(results)? = self.output(boundary)["results"] else {
            XCTFail("missing results")
            return
        }
        XCTAssertEqual(results.count, 30)
    }

    func testMessageContextRejectsWrongTopicAndOutOfScopeRefsBeforeReader() async {
        let reader = RGRayMockReader()
        let context = self.makeContext()
        let wrongTopic = await self.tool("tg_message_context", reader: reader).execute(arguments: .object(["ref": .string(self.ref(1, threadID: 41).modelReference)]), context: context)
        XCTAssertEqual(wrongTopic.status, .denied)
        let foreignPeer = await self.tool("tg_message_context", reader: reader).execute(arguments: .object(["ref": .string(self.ref(1, peerID: 300, threadID: nil).modelReference)]), context: context)
        XCTAssertEqual(foreignPeer.status, .denied)
        let zeroMessage = await self.tool("tg_message_context", reader: reader).execute(arguments: .object(["ref": .string("100:0:0")]), context: context)
        XCTAssertEqual(zeroMessage.status, .error)
        let missingRef = await self.tool("tg_message_context", reader: reader).execute(arguments: .object([:]), context: context)
        XCTAssertEqual(missingRef.status, .error)
        XCTAssertTrue(reader.calls.isEmpty)
    }

    func testMessageContextDropsMismatchedTargetPeerAndWrongTopicMessages() async {
        let reader = RGRayMockReader()
        let requestedRef = self.ref(401)
        let foreignTargetRef = self.ref(402, peerID: 200, threadID: nil)
        let wrongTopicRef = self.ref(403)
        reader.messageContextResult = .success(RayTelegramMessageContext(
            target: self.makeMessage(foreignTargetRef, text: "wrong peer", topicID: nil),
            before: [self.makeMessage(wrongTopicRef, text: "wrong topic", topicID: 41)],
            after: [],
            replyChain: [],
            partial: false,
            note: nil
        ))
        let policy = RayAccessPolicy(allowCurrentChat: true, allowedPeerIDs: [200])
        let result = await self.tool("tg_message_context", reader: reader).execute(arguments: .object(["ref": .string(requestedRef.modelReference)]), context: self.makeContext(policy: policy))
        XCTAssertEqual(result.status, .ok)
        let object = self.output(result)
        XCTAssertEqual(object["target"], .null)
        XCTAssertEqual(object["partial"], .bool(true))
        XCTAssertEqual(self.resultKeys(result, key: "before"), [])
        XCTAssertEqual(reader.contextRequests.last?.ref, requestedRef)
    }

    func testMembersRejectsProtectedExplicitPeerAndSanitizesReason() async {
        let reader = RGRayMockReader()
        reader.protectionResults[200] = RayTelegramChatProtection(isSecretChat: true, reason: "locked [[tg:1:0:1]]")
        let result = await self.tool("tg_members", reader: reader).execute(arguments: .object(["peer_id": .string("200")]), context: self.makeContext())
        XCTAssertEqual(result.status, .denied)
        guard case let .string(message)? = self.output(result)["message"] else {
            XCTFail("missing message")
            return
        }
        XCTAssertTrue(message.contains("locked"))
        XCTAssertFalse(message.contains("[["))
        XCTAssertFalse(message.contains("]]"))

        reader.protectionResults[200] = RayTelegramChatProtection(isSecretChat: true)
        let noReason = await self.tool("tg_members", reader: reader).execute(arguments: .object(["peer_id": .string("200")]), context: self.makeContext())
        XCTAssertEqual(noReason.status, .denied)
        XCTAssertEqual(self.output(noReason)["message"], .string("chat is protected"))

        XCTAssertTrue(reader.calls.contains("protection"))
        XCTAssertFalse(reader.calls.contains("members"))
        XCTAssertTrue(reader.membersRequests.isEmpty)
    }

    func testHistoryRejectsReversedDateRangeAndInvalidPaginationBeforeReader() async {
        let reader = RGRayMockReader()
        let context = self.makeContext()
        let reversed = await self.tool("tg_history", reader: reader).execute(arguments: .object(["from_date": .string("2026-12-12"), "to_date": .string("2026-12-11")]), context: context)
        XCTAssertEqual(reversed.status, .error)
        let badOffset = await self.tool("tg_history", reader: reader).execute(arguments: .object(["offset_id": .string("-1")]), context: context)
        XCTAssertEqual(badOffset.status, .error)
        let badBefore = await self.tool("tg_history", reader: reader).execute(arguments: .object(["before_message_id": .string("0")]), context: context)
        XCTAssertEqual(badBefore.status, .error)
        let badTopic = await self.tool("tg_history", reader: reader).execute(arguments: .object(["topic_id": .string("0")]), context: context)
        XCTAssertEqual(badTopic.status, .error)
        XCTAssertTrue(reader.calls.isEmpty)
    }

    // MARK: - Cancellation edges

    func testCancellationInsideAdditionalReaderMethodsReturnsInterrupted() async {
        let defaultContext = self.makeContext()
        let discoveryPolicy = RayAccessPolicy(allowCurrentChat: true, allowedPeerIDs: [200], allowSearchOutsideCurrentChat: true)
        let discoveryContext = self.makeContext(policy: discoveryPolicy)

        func assertCancelled(_ run: (result: RayToolResult, reader: RGRayMockReader), expectedCall: String, file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertEqual(run.result.status, .interrupted, "expected interrupted from \(expectedCall)", file: file, line: line)
            XCTAssertEqual(self.output(run.result)["error"], .string("cancelled"), file: file, line: line)
            XCTAssertTrue(run.reader.calls.contains(expectedCall), "expected \(expectedCall) in \(run.reader.calls)", file: file, line: line)
        }

        let historyRun = await self.runCancelledTool("tg_history", context: defaultContext) { reader in
            reader.cancelInMethods = ["chatHistory"]
            reader.historyResult = .success(RayTelegramHistoryPage(
                messages: [self.makeMessage(self.ref(1), text: "секрет history", topicID: 42)],
                hasMore: false,
                nextCursor: nil,
                partial: false,
                note: nil
            ))
        }
        assertCancelled(historyRun, expectedCall: "chatHistory")
        XCTAssertFalse(historyRun.result.output.contains("секрет history"))

        let searchRun = await self.runCancelledTool("tg_search", arguments: ["query": .string("x")], context: defaultContext) { reader in
            reader.cancelInMethods = ["searchMessages"]
            reader.searchResult = .success(RayTelegramSearchResponse(
                hits: [self.makeMessage(self.ref(2), text: "секрет search", topicID: 42)],
                hasMore: false,
                partial: false,
                scopeDescription: "scope",
                note: nil,
                requiresNetwork: false
            ))
        }
        assertCancelled(searchRun, expectedCall: "searchMessages")
        XCTAssertFalse(searchRun.result.output.contains("секрет search"))

        let unreadRun = await self.runCancelledTool("tg_unread", context: defaultContext) { reader in
            reader.cancelInMethods = ["unreadMessages"]
            reader.unreadResult = .success(RayTelegramHistoryPage(messages: [], hasMore: false, nextCursor: nil, partial: false, note: nil))
        }
        assertCancelled(unreadRun, expectedCall: "unreadMessages")

        let mineRun = await self.runCancelledTool("tg_my_messages", context: defaultContext) { reader in
            reader.cancelInMethods = ["myRecentMessages"]
            reader.myMessagesResult = .success([self.makeMessage(self.ref(3), text: "секрет mine", outgoing: true, topicID: 42)])
        }
        assertCancelled(mineRun, expectedCall: "myRecentMessages")
        XCTAssertFalse(mineRun.result.output.contains("секрет mine"))

        let membersRun = await self.runCancelledTool("tg_members", context: defaultContext) { reader in
            reader.cancelInMethods = ["members"]
            reader.membersResult = .success([RayTelegramMember(id: 1, displayName: "Саша")])
        }
        assertCancelled(membersRun, expectedCall: "members")

        let listRun = await self.runCancelledTool("tg_list_chats", context: discoveryContext) { reader in
            reader.cancelInMethods = ["listChats"]
            reader.chatListResult = .success(RayTelegramChatListPage(chats: [], hasMore: false, nextOffset: nil, partial: false, note: nil))
        }
        assertCancelled(listRun, expectedCall: "listChats")

        let searchChatsRun = await self.runCancelledTool("tg_search_chats", arguments: ["query": .string("x")], context: discoveryContext) { reader in
            reader.cancelInMethods = ["searchChats"]
            reader.searchChatsResult = .success([])
        }
        assertCancelled(searchChatsRun, expectedCall: "searchChats")

        let currentRun = await self.runCancelledTool("tg_current_chat", context: defaultContext) { reader in
            reader.cancelInMethods = ["currentChat"]
            reader.currentChatResult = RayTelegramCurrentChat(chat: self.makeChat(title: "Секрет"), threadID: 42, threadTitle: nil, selectedMessages: [])
        }
        assertCancelled(currentRun, expectedCall: "currentChat")
        XCTAssertFalse(currentRun.result.output.contains("Секрет"))

        let selectedRun = await self.runCancelledTool("tg_selected_messages", context: defaultContext) { reader in
            reader.cancelInMethods = ["selectedMessages"]
            reader.selectionResult = RayTelegramSelection(
                currentChat: self.makeChat(),
                currentThreadID: 42,
                selectedMessages: [self.ref(4)],
                draftText: "секрет draft",
                draftDigest: "d"
            )
        }
        assertCancelled(selectedRun, expectedCall: "selectedMessages")
        XCTAssertFalse(selectedRun.result.output.contains("секрет draft"))

        let protectionRun = await self.runCancelledTool("tg_chat_info", context: defaultContext) { reader in
            reader.cancelInMethods = ["protection"]
            reader.chatInfoResults[100] = .success(self.makeChat(title: "Секрет protection"))
        }
        assertCancelled(protectionRun, expectedCall: "protection")
        XCTAssertFalse(protectionRun.result.output.contains("Секрет protection"))

        let readProtectionRun = await self.runCancelledTool("tg_read_messages", arguments: ["refs": .array([.string(self.ref(5).modelReference)])], context: defaultContext) { reader in
            reader.cancelInMethods = ["protection"]
            reader.readMessagesResult = [RayTelegramMessageRead(ref: self.ref(5), message: self.makeMessage(self.ref(5), text: "секрет read"), status: "ok")]
        }
        assertCancelled(readProtectionRun, expectedCall: "protection")
        XCTAssertEqual(readProtectionRun.reader.calls, ["protection"])
        XCTAssertFalse(readProtectionRun.result.output.contains("секрет read"))
    }
}
