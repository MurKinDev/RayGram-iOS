import Foundation
import XCTest
import RayContracts

// Host tests of the pure read helpers: strict decimal/ref parsing, marker escaping, time-zone
// aware date parsing, policy scoping, content filtering and formatting. No Telegram imports are
// needed; the file is compiled together with Sources/RGRayReadSupport.swift.

final class RGRayReadSupportTests: XCTestCase {
    private let account = RayAccountID("100")

    private func makeChat(peerID: Int64 = 100, title: String = "Проект", protection: RayTelegramChatProtection = .open) -> RayTelegramChatInfo {
        return RayTelegramChatInfo(peerID: peerID, type: .supergroup, title: title, username: "project", isForum: true, unreadCount: 3, protection: protection, isCurrent: true)
    }

    private func makeSnapshot(currentPeerID: Int64? = 100, threadID: Int64? = 42, selected: [RayTelegramMessageRef] = []) -> RayClientContextSnapshot {
        let chat = currentPeerID.map { self.makeChat(peerID: $0) }
        return RayClientContextSnapshot(accountID: self.account, capabilityGeneration: 1, currentChat: chat, currentThreadID: threadID, selectedMessages: selected, draftDigest: "abc", capturedAt: Date(timeIntervalSince1970: 1_700_000_000), accessRevision: 1)
    }

    private func makeMessage(ref: RayTelegramMessageRef, text: String? = "hello", authorID: Int64? = 7, authorName: String? = "Sasha", date: Date = Date(timeIntervalSince1970: 1_700_000_000), isOutgoing: Bool = false, kind: RayTelegramMessageKind = .text, isUnread: Bool = true, isPaid: Bool = false, restrictions: [String] = [], forumTopicID: Int64? = nil, replyTo: RayTelegramMessageRef? = nil, isService: Bool = false, isUnavailable: Bool = false, isDeleted: Bool = false, hasProtectedContent: Bool = false, isAlbum: Bool = false, albumID: String? = nil) -> RayTelegramMessage {
        return RayTelegramMessage(
            ref: ref,
            authorID: authorID,
            authorName: authorName,
            isOutgoing: isOutgoing,
            isOwn: isOutgoing,
            date: date,
            kind: kind,
            text: text,
            replyTo: replyTo,
            forumTopicID: forumTopicID,
            isUnread: isUnread,
            isUnavailable: isUnavailable,
            isDeleted: isDeleted,
            isService: isService,
            isAlbum: isAlbum,
            albumID: albumID,
            hasProtectedContent: hasProtectedContent,
            isPaid: isPaid,
            restrictions: restrictions
        )
    }

    // MARK: Decimal parsing

    func testDecimalParsingIsStrict() {
        XCTAssertEqual(RGRayReadDecimal.int64("0"), 0)
        XCTAssertEqual(RGRayReadDecimal.int64("-1001234567890"), -1_001_234_567_890)
        XCTAssertEqual(RGRayReadDecimal.int64(String(Int64.max)), Int64.max)
        XCTAssertEqual(RGRayReadDecimal.int64(String(Int64.min)), Int64.min)
        XCTAssertNil(RGRayReadDecimal.int64(""))
        XCTAssertNil(RGRayReadDecimal.int64(" 1"))
        XCTAssertNil(RGRayReadDecimal.int64("1 "))
        XCTAssertNil(RGRayReadDecimal.int64("+1"))
        XCTAssertNil(RGRayReadDecimal.int64("1.0"))
        XCTAssertNil(RGRayReadDecimal.int64("0x10"))
        XCTAssertNil(RGRayReadDecimal.int64("abc"))
        XCTAssertNil(RGRayReadDecimal.int64("--1"))
        XCTAssertNil(RGRayReadDecimal.int64("-0"))
        XCTAssertNil(RGRayReadDecimal.int64("-"))
        XCTAssertNil(RGRayReadDecimal.int64("9223372036854775808"))
        XCTAssertNil(RGRayReadDecimal.int64("-9223372036854775809"))
    }

    func testInt32ParsingRejectsOverflow() {
        XCTAssertEqual(RGRayReadDecimal.int32("2147483647"), Int32.max)
        XCTAssertEqual(RGRayReadDecimal.int32("-2147483648"), Int32.min)
        XCTAssertNil(RGRayReadDecimal.int32("2147483648"))
        XCTAssertNil(RGRayReadDecimal.int32("-2147483649"))
    }

    // MARK: Ref codec

    func testRefParsingThreeAndFourParts() {
        switch RGRayReadRefCodec.parseMessageRef("-1001:0:101", accountID: self.account) {
        case let .success(ref):
            XCTAssertEqual(ref.accountID, self.account)
            XCTAssertEqual(ref.peerID, -1001)
            XCTAssertEqual(ref.namespace, 0)
            XCTAssertEqual(ref.messageID, 101)
            XCTAssertNil(ref.threadID)
            XCTAssertEqual(ref.modelReference, "-1001:0:101")
        case let .failure(error):
            XCTFail("unexpected failure: \(error)")
        }
        switch RGRayReadRefCodec.parseMessageRef("-1001:0:101:42", accountID: self.account) {
        case let .success(ref):
            XCTAssertEqual(ref.threadID, 42)
            XCTAssertEqual(ref.modelReference, "-1001:0:101:42")
            XCTAssertEqual(RGRayReadRefCodec.link(for: ref), "[[tg:-1001:0:101:42]]")
        case let .failure(error):
            XCTFail("unexpected failure: \(error)")
        }
    }

    func testRefParsingRejectsMalformedValues() {
        let bad = [
            "", "1:0", "1:0:2:3:4", "a:0:1", "1:b:1", "1:0:c", "1:0:0", "1:0:-1",
            "0:0:1", "1:-1:1", "1:0:1:0", "1:0:1:-5", "1:0:1 ", " 1:0:1", "1:0:99999999999"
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

    func testChatRefParsing() {
        switch RGRayReadRefCodec.parseChatRef(peerIDString: "-1001", threadIDString: "42", accountID: self.account) {
        case let .success(ref):
            XCTAssertEqual(ref.peerID, -1001)
            XCTAssertEqual(ref.threadID, 42)
        case let .failure(error):
            XCTFail("unexpected failure: \(error)")
        }
        if case .failure = RGRayReadRefCodec.parseChatRef(peerIDString: "x", threadIDString: nil, accountID: self.account) {
        } else {
            XCTFail("expected invalid peer")
        }
        if case .failure = RGRayReadRefCodec.parseChatRef(peerIDString: "1", threadIDString: "0", accountID: self.account) {
        } else {
            XCTFail("expected invalid thread")
        }
    }

    // MARK: Untrusted text and markers

    func testMarkerEscapingNeutralizesForgedCitations() {
        let input = "привет [[tg:100:0:101:42]] и [[tg:1:0:2]] конец"
        let escaped = RGRayReadUntrustedText.escapeMarkers(input)
        XCTAssertFalse(escaped.contains("[["))
        XCTAssertFalse(escaped.contains("]]"))
        XCTAssertFalse(escaped.contains("[[tg:"))
        XCTAssertTrue(escaped.hasPrefix("привет "))
        XCTAssertTrue(escaped.hasSuffix(" конец"))
        XCTAssertTrue(escaped.contains("tg:100:0:101:42"))
    }

    func testMarkerEscapingHandlesNestedBrackets() {
        XCTAssertFalse(RGRayReadUntrustedText.escapeMarkers("[[[[").contains("[["))
        XCTAssertFalse(RGRayReadUntrustedText.escapeMarkers("]]]]").contains("]]"))
        XCTAssertFalse(RGRayReadUntrustedText.escapeMarkers("[[[[tg:1:0:1]]]]").contains("[[tg:"))
        XCTAssertEqual(RGRayReadUntrustedText.escapeMarkers("обычный [текст] (в скобках)"), "обычный [текст] (в скобках)")
    }

    func testSanitizeRemovesControlAndBidiAndTruncates() {
        let raw = "a\u{0000}b\nc\rd\u{202E}e"
        let sanitized = RGRayReadUntrustedText.sanitize(raw, maxLength: 100)
        XCTAssertEqual(sanitized, "ab\nc\nde")
        let truncated = RGRayReadUntrustedText.sanitize("abcdefghij", maxLength: 4)
        XCTAssertEqual(truncated, "abcd…")
        XCTAssertEqual(RGRayReadUntrustedText.sanitize("abc", maxLength: 0), "")
    }

    func testSanitizeEscapesMarkersBeforeTruncating() {
        let sanitized = RGRayReadUntrustedText.sanitize("x [[tg:1:0:2]]", maxLength: 20)
        XCTAssertFalse(sanitized.contains("[["))
        XCTAssertFalse(sanitized.contains("]]"))
    }

    // MARK: Dates and time zones

    func testDateParsingUsesExplicitOffset() {
        let moscow = TimeZone(secondsFromGMT: 3 * 3600)!
        let date = RGRayReadDate.parseFilter("2026-12-11T12:00:00+03:00", timeZone: moscow, endOfDayForDateOnly: false)
        XCTAssertEqual(date?.timeIntervalSince1970 ?? 0, 1_796_979_600.0, accuracy: 1.0)
    }

    func testDateOnlyBoundsUseTheProvidedTimeZone() {
        let moscow = TimeZone(secondsFromGMT: 3 * 3600)!
        let utc = TimeZone(secondsFromGMT: 0)!
        let fromMoscow = RGRayReadDate.parseFilter("2026-12-11", timeZone: moscow, endOfDayForDateOnly: false)!
        let fromUTC = RGRayReadDate.parseFilter("2026-12-11", timeZone: utc, endOfDayForDateOnly: false)!
        XCTAssertEqual(fromUTC.timeIntervalSince(fromMoscow), 3 * 3600, accuracy: 1.0)

        let toMoscow = RGRayReadDate.parseFilter("2026-12-11", timeZone: moscow, endOfDayForDateOnly: true)!
        XCTAssertEqual(toMoscow.timeIntervalSince(fromMoscow), 86_400.0 - 0.001, accuracy: 0.01)
        // A local datetime without an offset is interpreted in the same time zone.
        let noon = RGRayReadDate.parseFilter("2026-12-11 12:00:00", timeZone: moscow, endOfDayForDateOnly: false)!
        XCTAssertEqual(noon.timeIntervalSince(fromMoscow), 12 * 3600, accuracy: 1.0)
        XCTAssertNil(RGRayReadDate.parseFilter("not a date", timeZone: moscow, endOfDayForDateOnly: false))
    }

    func testDateFormattingIncludesTimeZoneOffset() {
        let moscow = TimeZone(secondsFromGMT: 3 * 3600)!
        let date = Date(timeIntervalSince1970: 1_796_979_600.0)
        XCTAssertEqual(RGRayReadDate.format(date, timeZone: moscow), "2026-12-11T12:00:00+03:00")
    }

    // MARK: Access policy

    func testCurrentChatNeedsAllowCurrentChat() {
        let snapshot = self.makeSnapshot()
        let closed = RGRayReadAccess(accountID: self.account, snapshot: snapshot, policy: RayAccessPolicy())
        XCTAssertFalse(closed.allowsChat(peerID: 100))
        XCTAssertEqual(closed.visiblePeerIDs, [])
        XCTAssertNotNil(closed.checkChat(peerID: 100, threadID: nil))

        let open = RGRayReadAccess(accountID: self.account, snapshot: snapshot, policy: RayAccessPolicy(allowCurrentChat: true))
        XCTAssertTrue(open.allowsChat(peerID: 100))
        XCTAssertEqual(open.visiblePeerIDs, [100])
        XCTAssertNil(open.checkChat(peerID: 100, threadID: 42))
        XCTAssertNil(open.checkChat(peerID: 100, threadID: nil))
        XCTAssertNotNil(open.checkChat(peerID: 100, threadID: 41))
        XCTAssertNotNil(open.checkChat(peerID: 200, threadID: nil))
    }

    func testOtherChatNeedsExplicitGrant() {
        let snapshot = self.makeSnapshot()
        let policy = RayAccessPolicy(allowCurrentChat: true, allowedPeerIDs: [200], allowSearchOutsideCurrentChat: false)
        let access = RGRayReadAccess(accountID: self.account, snapshot: snapshot, policy: policy)
        XCTAssertTrue(access.allowsChat(peerID: 200))
        XCTAssertEqual(access.visiblePeerIDs, [100, 200])
        XCTAssertNil(access.checkChat(peerID: 200, threadID: 7))
        XCTAssertNotNil(access.checkChat(peerID: 300, threadID: nil))
        // Discovery needs the separate permission.
        XCTAssertNotNil(access.checkDiscoveryOfOtherChats())
        XCTAssertNotNil(access.checkSearch(peerID: 200, includeOtherChats: false))
        XCTAssertEqual(access.searchableOtherPeerIDs, [])

        let searchablePolicy = RayAccessPolicy(allowCurrentChat: true, allowedPeerIDs: [200], allowSearchOutsideCurrentChat: true)
        let searchable = RGRayReadAccess(accountID: self.account, snapshot: snapshot, policy: searchablePolicy)
        XCTAssertEqual(searchable.searchableOtherPeerIDs, [200])
        XCTAssertNil(searchable.checkSearch(peerID: 200, includeOtherChats: false))
        XCTAssertNil(searchable.checkSearch(peerID: nil, includeOtherChats: true))
        XCTAssertNil(searchable.checkSearch(peerID: 100, includeOtherChats: true))
    }

    func testSearchScopeRejectsUnknownChatAndUnpermittedOutside() {
        let snapshot = self.makeSnapshot()
        let access = RGRayReadAccess(accountID: self.account, snapshot: snapshot, policy: RayAccessPolicy(allowCurrentChat: true))
        XCTAssertNotNil(access.checkSearch(peerID: 200, includeOtherChats: false))
        XCTAssertNotNil(access.checkSearch(peerID: 100, includeOtherChats: true))
        XCTAssertNil(access.checkSearch(peerID: 100, includeOtherChats: false))
        XCTAssertNil(access.checkSearch(peerID: nil, includeOtherChats: false))
    }

    func testAccountMismatchDeniesEverything() {
        let snapshot = self.makeSnapshot()
        let access = RGRayReadAccess(accountID: RayAccountID("999"), snapshot: snapshot, policy: RayAccessPolicy(allowCurrentChat: true, allowedPeerIDs: [100, 200], allowSearchOutsideCurrentChat: true))
        XCTAssertFalse(access.allowsChat(peerID: 100))
        XCTAssertNil(access.currentPeerID)
        XCTAssertEqual(access.visiblePeerIDs, [])
        XCTAssertNotNil(access.checkChat(peerID: 100, threadID: nil))
        XCTAssertNotNil(access.checkSearch(peerID: 100, includeOtherChats: false))
    }

    func testEffectiveThreadAndMessageRefChecks() {
        let snapshot = self.makeSnapshot()
        let access = RGRayReadAccess(accountID: self.account, snapshot: snapshot, policy: RayAccessPolicy(allowCurrentChat: true, allowedPeerIDs: [200]))
        XCTAssertEqual(access.effectiveThreadID(peerID: 100, requested: nil), 42)
        XCTAssertEqual(access.effectiveThreadID(peerID: 100, requested: 42), 42)
        XCTAssertNil(access.effectiveThreadID(peerID: 200, requested: nil))
        XCTAssertEqual(access.effectiveThreadID(peerID: 200, requested: 9), 9)

        let good = RayTelegramMessageRef(accountID: self.account, peerID: 100, namespace: 0, messageID: 1, threadID: 42)
        XCTAssertNil(access.checkMessageRef(good))
        let wrongAccount = RayTelegramMessageRef(accountID: RayAccountID("2"), peerID: 100, namespace: 0, messageID: 1)
        XCTAssertNotNil(access.checkMessageRef(wrongAccount))
        let badThread = RayTelegramMessageRef(accountID: self.account, peerID: 100, namespace: 0, messageID: 1, threadID: 41)
        XCTAssertNotNil(access.checkMessageRef(badThread))
        let filtered = access.filterRefs([good, good, wrongAccount, badThread])
        XCTAssertEqual(filtered, [good])
    }

    // MARK: Content filtering

    func testProtectedFlagsExcludeContent() {
        let ref = RayTelegramMessageRef(accountID: self.account, peerID: 100, namespace: 0, messageID: 1)
        let message = self.makeMessage(ref: ref)
        XCTAssertTrue(RGRayReadContentPolicy.isReadable(message, protection: .open))
        let variants: [RayTelegramChatProtection] = [
            RayTelegramChatProtection(isSecretChat: true),
            RayTelegramChatProtection(isProtectedByApp: true),
            RayTelegramChatProtection(isPasscodeProtected: true),
            RayTelegramChatProtection(hasAutoDelete: true),
            RayTelegramChatProtection(disallowsCopying: true),
            RayTelegramChatProtection(isBlocked: true),
            RayTelegramChatProtection(isHidden: true)
        ]
        for protection in variants {
            XCTAssertTrue(protection.isRestrictedForRay)
            XCTAssertFalse(RGRayReadContentPolicy.isReadable(message, protection: protection))
        }
    }

    func testPaidServiceDeletedAndRestrictedMessagesAreExcluded() {
        let ref = RayTelegramMessageRef(accountID: self.account, peerID: 100, namespace: 0, messageID: 1)
        XCTAssertFalse(RGRayReadContentPolicy.isReadable(self.makeMessage(ref: ref, isPaid: true), protection: .open))
        XCTAssertFalse(RGRayReadContentPolicy.isReadable(self.makeMessage(ref: ref, isService: true), protection: .open))
        XCTAssertFalse(RGRayReadContentPolicy.isReadable(self.makeMessage(ref: ref, isUnavailable: true), protection: .open))
        XCTAssertFalse(RGRayReadContentPolicy.isReadable(self.makeMessage(ref: ref, isDeleted: true), protection: .open))
        XCTAssertFalse(RGRayReadContentPolicy.isReadable(self.makeMessage(ref: ref, hasProtectedContent: true), protection: .open))
        XCTAssertFalse(RGRayReadContentPolicy.isReadable(self.makeMessage(ref: ref, restrictions: ["no_forwards"]), protection: .open))
        XCTAssertTrue(RGRayReadContentPolicy.isReadable(self.makeMessage(ref: ref), protection: .open))
    }

    func testTopicMatchingDoesNotCaptureNeighbouringTopic() {
        let ref = RayTelegramMessageRef(accountID: self.account, peerID: 100, namespace: 0, messageID: 1)
        let message = self.makeMessage(ref: ref, forumTopicID: 42)
        XCTAssertTrue(RGRayReadContentPolicy.matchesTopic(message, topicID: nil))
        XCTAssertTrue(RGRayReadContentPolicy.matchesTopic(message, topicID: 42))
        XCTAssertFalse(RGRayReadContentPolicy.matchesTopic(message, topicID: 41))
        let plain = self.makeMessage(ref: ref, forumTopicID: nil)
        XCTAssertTrue(RGRayReadContentPolicy.matchesTopic(plain, topicID: nil))
        XCTAssertTrue(RGRayReadContentPolicy.matchesTopic(plain, topicID: 1))
        XCTAssertFalse(RGRayReadContentPolicy.matchesTopic(plain, topicID: 42))
    }

    func testDateAndAuthorFilters() {
        let ref = RayTelegramMessageRef(accountID: self.account, peerID: 100, namespace: 0, messageID: 1)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let message = self.makeMessage(ref: ref, authorID: 7, date: date)
        XCTAssertTrue(RGRayReadContentPolicy.matchesDate(date, from: date, to: date))
        XCTAssertFalse(RGRayReadContentPolicy.matchesDate(date, from: date.addingTimeInterval(1), to: nil))
        XCTAssertFalse(RGRayReadContentPolicy.matchesDate(date, from: nil, to: date.addingTimeInterval(-1)))
        XCTAssertTrue(RGRayReadContentPolicy.matches(message, fromUserID: 7, fromDate: date.addingTimeInterval(-1), toDate: date.addingTimeInterval(1), topicID: nil, protection: .open))
        XCTAssertFalse(RGRayReadContentPolicy.matches(message, fromUserID: 8, fromDate: nil, toDate: nil, topicID: nil, protection: .open))
    }

    // MARK: Formatters

    func testMessageFormatterProducesEscapedContentAndLinks() {
        let formatter = RGRayReadMessageFormatter(accountID: self.account, timeZone: TimeZone(secondsFromGMT: 3 * 3600)!)
        let ref = RayTelegramMessageRef(accountID: self.account, peerID: -1001, namespace: 0, messageID: 101, threadID: 42)
        let reply = RayTelegramMessageRef(accountID: self.account, peerID: -1001, namespace: 0, messageID: 100, threadID: 42)
        let date = Date(timeIntervalSince1970: 1_796_979_600.0)
        let message = self.makeMessage(ref: ref, text: "ответ [[tg:1:0:2]]", authorName: "Саша", date: date, forumTopicID: 42, replyTo: reply, isAlbum: true, albumID: "alb")
        guard let object = formatter.messageObject(message) else {
            XCTFail("message must be formatted")
            return
        }
        XCTAssertEqual(object["ref"], .string("-1001:0:101:42"))
        XCTAssertEqual(object["link"], .string("[[tg:-1001:0:101:42]]"))
        XCTAssertEqual(object["author"], .string("Саша"))
        XCTAssertEqual(object["authorId"], .string("7"))
        XCTAssertEqual(object["date"], .string("2026-12-11T12:00:00+03:00"))
        XCTAssertEqual(object["kind"], .string("text"))
        XCTAssertEqual(object["replyTo"], .string("-1001:0:100:42"))
        XCTAssertEqual(object["isAlbum"], .bool(true))
        XCTAssertEqual(object["albumId"], .string("alb"))
        guard case let .string(text)? = object["text"] else {
            XCTFail("missing text")
            return
        }
        XCTAssertFalse(text.contains("[["))
        XCTAssertFalse(text.contains("]]"))
    }

    func testMessageFormatterRejectsForeignAndProtectedMessages() {
        let formatter = RGRayReadMessageFormatter(accountID: self.account, timeZone: TimeZone(secondsFromGMT: 0)!)
        let foreign = RayTelegramMessageRef(accountID: RayAccountID("2"), peerID: 100, namespace: 0, messageID: 1)
        XCTAssertNil(formatter.messageObject(self.makeMessage(ref: foreign)))
        let local = RayTelegramMessageRef(accountID: self.account, peerID: 100, namespace: 0, messageID: 1)
        XCTAssertNil(formatter.messageObject(self.makeMessage(ref: local, isPaid: true)))
        XCTAssertNil(formatter.messageObject(self.makeMessage(ref: local, restrictions: ["no_copy"])))
        XCTAssertNil(formatter.messageObject(self.makeMessage(ref: local, isService: true)))
    }

    func testBoundedMessagesRespectsBudget() {
        let formatter = RGRayReadMessageFormatter(accountID: self.account, timeZone: TimeZone(secondsFromGMT: 0)!, maxTextLength: 1_000)
        let refs = (1 ... 5).map { RayTelegramMessageRef(accountID: self.account, peerID: 100, namespace: 0, messageID: Int32($0)) }
        let messages = refs.map { self.makeMessage(ref: $0, text: String(repeating: "a", count: 200)) }
        let bounded = formatter.boundedMessages(messages, budgetCharacters: 500)
        XCTAssertFalse(bounded.objects.isEmpty)
        XCTAssertLessThan(bounded.objects.count, messages.count)
        XCTAssertTrue(bounded.partial)
        XCTAssertLessThanOrEqual(RayJSONValue.array(bounded.objects).encodedString().utf8.count, 600)
    }

    func testChatFormatterHidesProtectedAndEscapesTitle() {
        let info = self.makeChat(peerID: 100, title: "Проект [[tg:1:0:1]]")
        let object = RGRayReadChatFormatter.chatObject(info, accountID: self.account)
        XCTAssertNotNil(object)
        guard case let .string(title)? = object?["title"] else {
            XCTFail("missing title")
            return
        }
        XCTAssertFalse(title.contains("[["))
        XCTAssertEqual(object?["peerId"], .string("100"))
        XCTAssertEqual(object?["isForum"], .bool(true))
        let protected = self.makeChat(protection: RayTelegramChatProtection(isProtectedByApp: true, reason: "locked"))
        XCTAssertNil(RGRayReadChatFormatter.chatObject(protected, accountID: self.account))
    }

    // MARK: Arguments and gate

    func testArgumentParsing() throws {
        let value = RayJSONValue.object([
            "s": .string("text"),
            "n": .int(5),
            "b": .bool(true),
            "ids": .array([.string("a"), .string("b")])
        ])
        let args = RGRayReadArguments(value)!
        XCTAssertEqual(try args.optionalString("s"), "text")
        XCTAssertEqual(try args.optionalInt("n", min: 1, max: 10), 5)
        XCTAssertEqual(try args.optionalBool("b"), true)
        XCTAssertEqual(try args.optionalStringArray("ids"), ["a", "b"])
        XCTAssertNil(try args.optionalString("missing"))
        XCTAssertThrowsError(try args.optionalInt("n", min: 1, max: 3))
        XCTAssertThrowsError(try args.requiredString("missing"))
        XCTAssertNil(RGRayReadArguments(.string("no")))
    }

    func testToolGateChecksPolicyAndThreadScope() {
        let snapshot = self.makeSnapshot()
        let context = RayToolExecutionContext(
            accountID: self.account,
            sessionID: RaySessionID("s"),
            turnID: RayTurnID("t"),
            operationID: RayOperationID("op"),
            model: "m",
            messageCount: 0,
            iteration: 0,
            authorization: RayAuthorization(allowedToolNames: [], allowedOrigins: [], allowNetwork: false),
            accessPolicy: RayAccessPolicy(allowCurrentChat: true, allowedPeerIDs: [200], allowSearchOutsideCurrentChat: false, allowContextTransfer: true, enabledTools: ["tg_search"]),
            clientContext: snapshot,
            now: Date(),
            timeZone: TimeZone(secondsFromGMT: 0)!,
            locale: Locale(identifier: "en_US")
        )
        let gate = RGRayReadToolGate(context: context)
        XCTAssertNil(gate.checkTool("tg_search"))
        XCTAssertNotNil(gate.checkTool("tg_history"))
        XCTAssertEqual(try? gate.resolvePeerID(nil), 100)
        XCTAssertEqual(try? gate.resolveThreadID(nil, peerID: 100), 42)
        XCTAssertThrowsError(try gate.resolveThreadID("41", peerID: 100))
        XCTAssertNotNil(gate.checkChat(peerID: 300, threadID: nil))
        XCTAssertNil(gate.checkChat(peerID: 200, threadID: 9))
        XCTAssertNotNil(gate.checkDiscovery())
        XCTAssertNotNil(gate.checkSearch(peerID: 200, includeOtherChats: false))
    }
}
