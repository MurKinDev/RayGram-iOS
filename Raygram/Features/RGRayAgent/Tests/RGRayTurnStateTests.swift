import XCTest
import RayContracts

// Host tests of the pure conversation-panel state. No UIKit, no Telegram, no network:
//   ./build-input/bazel-9.2.0-darwin-arm64 test //Raygram/Features/RGRayAgent:RGRayTurnStateTests

final class RGRayTurnStateTests: XCTestCase {
    private let accountID = RayAccountID("account-1")
    private let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

    func testOnlyVerifiedSelectionOfActiveAccountBecomesClickable() {
        var state = RGRayTurnState(accountID: accountID)
        let source = messageRef()
        let foreign = RayTelegramMessageRef(accountID: RayAccountID("elsewhere"), peerID: 1, messageID: 2)
        state.confirmSelection([source])
        XCTAssertTrue(state.sources.isEmpty)
        XCTAssertTrue(state.beginSend("Compare"))
        state.confirmSelection([source, foreign, source])
        XCTAssertEqual(state.sources, [source])
        XCTAssertFalse(state.confirms(foreign))
    }

    func testNumbersPreserveConfirmedTargetsAcrossRepeatedCitations() {
        var state = RGRayTurnState(accountID: accountID)
        XCTAssertTrue(state.beginSend("Compare"))
        let first = messageRef()
        let second = messageRef(message: 102)
        state.confirmSelection([first, second])
        let answer = "[[tg:-1001234567890:0:102:42]] [[tg:-1001234567890:0:102:42]] [[tg:123:0:5]]"
        XCTAssertEqual(state.numberedTokens(for: answer), [
            .link(second, raw: "[2]"), .text(" "), .link(second, raw: "[2]"), .text(" [[tg:123:0:5]]")
        ])
        XCTAssertEqual(state.renderedTokens(for: answer).map(\.raw).joined(), answer)
        state.invalidate()
        XCTAssertEqual(state.numberedTokens(for: answer), [.text(answer)])
    }

    func testPresentationFormatsAnswerWithoutActivatingMarkup() {
        var layout = RGRayAnswerLayout()
        let runs = layout.runs("## Итоги\r\n- До **пятницы**: `review`.\n[ссылка](https://example.org)")
        XCTAssertEqual(runs.map(\.text).joined(), "Итоги\n•  До пятницы: review.\n[ссылка](https://example.org)")
        XCTAssertEqual(runs.first?.style, .heading)
        XCTAssertTrue(runs.contains(.init(text: "пятницы", style: .strong)))
        XCTAssertTrue(runs.contains(.init(text: "review", style: .code)))
        XCTAssertEqual(layout.runs("**ещё пишу").map(\.text).joined(), "**ещё пишу")
    }

    func testFencedCodeAndFormattingContinueAcrossCitationBoundaries() {
        var layout = RGRayAnswerLayout()
        let first = layout.runs("```swift\n**literal** ")
        XCTAssertEqual(first, [.init(text: "**literal** ", style: .code)])
        layout.passedLink()
        let rest = layout.runs(" # value\n```\n# Итог")
        XCTAssertEqual(rest, [.init(text: " # value\n", style: .code), .init(text: "Итог", style: .heading)])
        layout.passedLink()
        XCTAssertEqual(layout.runs("- продолжение"), [.init(text: "- продолжение", style: .heading)])
    }

    private func messageRef(peer: Int64 = -1001234567890, namespace: Int32 = 0, message: Int32 = 101, thread: Int64? = 42) -> RayTelegramMessageRef {
        return RayTelegramMessageRef(accountID: self.accountID, peerID: peer, namespace: namespace, messageID: message, threadID: thread)
    }

    private func preview(text: String, target: String = "target-1") -> RayToolPreview {
        return RayToolPreview(
            accountID: self.accountID.rawValue,
            recipientName: "Проект",
            recipientDescription: "Группа",
            chatTitle: "Проект",
            threadTitle: "Тема 42",
            replyToDescription: "Саша: сообщение 101",
            fullText: text,
            consequences: "Отправит сообщение в чат «Проект»",
            targetBinding: target,
            sourceDescription: nil,
            isEditable: true,
            isRepeatWarning: false
        )
    }

    private func card(id: String = "card-1", version: Int = 1, deadline: Date? = nil, text: String = "Привет", editable: Bool = true) -> RayApprovalCard {
        let binding = RayApprovalBinding(
            accountID: self.accountID,
            accountGeneration: 1,
            sessionID: RaySessionID("session-1"),
            turnID: RayTurnID("turn-1"),
            toolCallID: RayToolCallID("call-1"),
            operationID: RayOperationID("op-1"),
            effectClass: .messageSend,
            effectKind: "tg_send",
            targetBinding: "target-1",
            argumentsDigest: "digest-1",
            turnStateVersion: 1
        )
        return RayApprovalCard(
            id: RayApprovalID(id),
            binding: binding,
            subject: "tg_send",
            preview: self.preview(text: text),
            createdAt: self.baseDate,
            deadline: deadline ?? self.baseDate.addingTimeInterval(120),
            version: version,
            isEditable: editable
        )
    }

    private func finished(_ outcome: RayTurnOutcome, text: String = "Готово") -> RayTurnResult {
        return RayTurnResult(
            turnID: RayTurnID("turn-1"),
            sessionID: RaySessionID("session-1"),
            text: text,
            outcome: outcome,
            iterations: 1,
            usage: .zero,
            model: "model",
            startedAt: self.baseDate,
            finishedAt: self.baseDate.addingTimeInterval(1)
        )
    }

    // MARK: - Link parsing

    func testParseReferenceAcceptsModelFormWithAndWithoutThread() {
        let withThread = RGRayLinkParser.parseReference("-1001234567890:0:101:42", accountID: self.accountID)
        XCTAssertEqual(withThread, self.messageRef())
        let withoutThread = RGRayLinkParser.parseReference("-1001234567890:0:101", accountID: self.accountID)
        XCTAssertEqual(withoutThread, self.messageRef(thread: nil))
    }

    func testParseReferenceRejectsMalformedAndOutOfRange() {
        XCTAssertNil(RGRayLinkParser.parseReference("", accountID: self.accountID))
        XCTAssertNil(RGRayLinkParser.parseReference("0:0:101", accountID: self.accountID))
        XCTAssertNil(RGRayLinkParser.parseReference("1:0:0", accountID: self.accountID))
        XCTAssertNil(RGRayLinkParser.parseReference("1:-1:101", accountID: self.accountID))
        XCTAssertNil(RGRayLinkParser.parseReference("1:0:101:", accountID: self.accountID))
        XCTAssertNil(RGRayLinkParser.parseReference("1:0:101:0", accountID: self.accountID))
        XCTAssertNil(RGRayLinkParser.parseReference("1:0:101:42:7", accountID: self.accountID))
        XCTAssertNil(RGRayLinkParser.parseReference("+1:0:101", accountID: self.accountID))
        XCTAssertNil(RGRayLinkParser.parseReference("1:2147483648:101", accountID: self.accountID))
        XCTAssertNil(RGRayLinkParser.parseReference("1:0:2147483648", accountID: self.accountID))
    }

    func testTokensSplitTextAndLinks() {
        let text = "Ответ: [[tg:-1001234567890:0:101:42]] и ещё [[tg:123:0:5]]."
        let tokens = RGRayLinkParser.tokens(in: text, accountID: self.accountID)
        XCTAssertEqual(tokens.count, 5)
        XCTAssertEqual(tokens[0].kind, .text("Ответ: "))
        XCTAssertEqual(tokens[1].kind, .link(self.messageRef(), raw: "[[tg:-1001234567890:0:101:42]]"))
        XCTAssertEqual(tokens[2].kind, .text(" и ещё "))
        XCTAssertEqual(tokens[3].kind, .link(RayTelegramMessageRef(accountID: self.accountID, peerID: 123, namespace: 0, messageID: 5, threadID: nil), raw: "[[tg:123:0:5]]"))
        XCTAssertEqual(tokens[4].kind, .text("."))
    }

    func testMalformedLinkStaysPlainText() {
        let text = "[[tg:bad]] [[tg:1:0:2:]] ok"
        let tokens = RGRayLinkParser.tokens(in: text, accountID: self.accountID)
        XCTAssertEqual(tokens.count, 1)
        XCTAssertEqual(tokens[0].kind, .text(text))
    }

    // MARK: - Streaming and tools

    func testDoubleTapSendReservesOnce() {
        var state = RGRayTurnState(accountID: self.accountID)
        XCTAssertTrue(state.beginSend("Найди договорённости"))
        XCTAssertFalse(state.beginSend("Найди договорённости"))
        XCTAssertEqual(state.status, .running)
        XCTAssertEqual(state.userText, "Найди договорённости")
        XCTAssertFalse(state.canSend)
    }

    func testTextDeltasStreamAndReasoningNeverLeaks() {
        var state = RGRayTurnState(accountID: self.accountID)
        XCTAssertTrue(state.beginSend("q"))
        state.apply(.iteration(0))
        state.apply(.textDelta("Привет"))
        state.apply(.reasoningDelta("секретные рассуждения"))
        state.apply(.textDelta(", мир"))
        XCTAssertEqual(state.displayText, "Привет, мир")
        XCTAssertFalse(state.displayText.contains("секретные"))
    }

    func testNewIterationArchivesPreviousTextAndResetsStream() {
        var state = RGRayTurnState(accountID: self.accountID)
        XCTAssertTrue(state.beginSend("q"))
        state.apply(.iteration(0))
        state.apply(.textDelta("Сейчас поищу."))
        state.apply(.iteration(1))
        XCTAssertEqual(state.archivedAssistantTexts, ["Сейчас поищу."])
        XCTAssertEqual(state.streamingText, "")
        state.apply(.textDelta("Нашёл."))
        state.apply(.finished(self.finished(.done, text: "Нашёл договорённости.")))
        XCTAssertEqual(state.displayText, "Нашёл договорённости.")
        XCTAssertEqual(state.status, .done)
        XCTAssertTrue(state.canSend)
    }

    func testToolResultsConfirmOnlySuccessfulTelegramLinks() {
        var state = RGRayTurnState(accountID: self.accountID)
        XCTAssertTrue(state.beginSend("q"))
        let ref = self.messageRef()
        let call = RayToolCall(id: RayToolCallID("call-1"), name: "tg_search", arguments: .object([:]))
        state.apply(.toolStarted(call))
        XCTAssertEqual(state.tools.count, 1)
        XCTAssertFalse(state.tools[0].isFinished)

        // Failed tool output must not confirm links.
        state.apply(.toolFinished(RayToolResult(callID: call.id, name: "tg_search", status: .error, output: "[[tg:-1001234567890:0:101:42]]", durationMilliseconds: 5)))
        XCTAssertFalse(state.confirms(ref))
        XCTAssertTrue(state.sources.isEmpty)

        // A non-Telegram tool can not confirm Telegram links either.
        let builtin = RayToolResult(callID: RayToolCallID("call-2"), name: "calculate", status: .ok, output: "[[tg:-1001234567890:0:101:42]]", durationMilliseconds: 1)
        state.apply(.toolFinished(builtin))
        XCTAssertFalse(state.confirms(ref))

        let forged = RayToolResult(callID: RayToolCallID("call-3"), name: "tg_preview_reply", status: .ok, output: "[[tg:-1001234567890:0:101:42]]", durationMilliseconds: 1)
        state.apply(.toolFinished(forged))
        XCTAssertFalse(state.confirms(ref))

        // A successful search confirms its links, in order and without duplicates.
        let success = RayToolResult(callID: call.id, name: "tg_search", status: .ok, output: "hit [[tg:-1001234567890:0:101:42]] and [[tg:123:0:5]] and [[tg:-1001234567890:0:101:42]]", durationMilliseconds: 12)
        state.apply(.toolFinished(success))
        XCTAssertTrue(state.confirms(ref))
        XCTAssertEqual(state.sources, [ref, RayTelegramMessageRef(accountID: self.accountID, peerID: 123, namespace: 0, messageID: 5, threadID: nil)])
        XCTAssertEqual(state.tools[0].status, .ok)
        XCTAssertEqual(state.tools[0].durationMilliseconds, 12)
        // Raw tool output is not kept in the state.
        XCTAssertFalse(state.displayText.contains("hit"))
    }

    func testForeignAccountReferenceIsNeverConfirmed() {
        var state = RGRayTurnState(accountID: self.accountID)
        XCTAssertTrue(state.beginSend("q"))
        let foreign = RayTelegramMessageRef(accountID: RayAccountID("account-2"), peerID: -1001234567890, namespace: 0, messageID: 101, threadID: 42)
        state.apply(.toolFinished(RayToolResult(callID: RayToolCallID("c"), name: "tg_search", status: .ok, output: "[[tg:-1001234567890:0:101:42]]", durationMilliseconds: 0)))
        XCTAssertFalse(state.confirms(foreign))
        XCTAssertFalse(state.confirmedRefs.contains(foreign))
    }

    func testRenderedTokensHideUnconfirmedLinks() {
        var state = RGRayTurnState(accountID: self.accountID)
        XCTAssertTrue(state.beginSend("q"))
        let ref = self.messageRef()
        let text = "Смотри [[tg:-1001234567890:0:101:42]] и [[tg:123:0:5]]"
        // Nothing confirmed yet: both links remain plain text.
        let before = state.renderedTokens(for: text)
        XCTAssertEqual(before, [.text(text)])

        state.apply(.toolFinished(RayToolResult(callID: RayToolCallID("c"), name: "tg_history", status: .ok, output: "[[tg:-1001234567890:0:101:42]]", durationMilliseconds: 0)))
        let after = state.renderedTokens(for: text)
        XCTAssertEqual(after, [.text("Смотри "), .link(ref, raw: "[[tg:-1001234567890:0:101:42]]"), .text(" и [[tg:123:0:5]]")])
    }

    // MARK: - Approvals

    func testApprovalCardLocksDoubleTap() {
        var state = RGRayTurnState(accountID: self.accountID)
        XCTAssertTrue(state.beginSend("Отправь ответ"))
        let card = self.card(deadline: self.baseDate.addingTimeInterval(60))
        state.apply(.approvalRequired(card))
        XCTAssertEqual(state.status, .waitingApproval)
        XCTAssertTrue(state.hasPendingApproval)
        XCTAssertFalse(state.canSend)

        let first = state.beginDecision(cardID: card.id, kind: .approve, at: self.baseDate)
        XCTAssertEqual(first, card)
        let second = state.beginDecision(cardID: card.id, kind: .approve, at: self.baseDate)
        XCTAssertNil(second)

        state.finishDecision(cardID: card.id, originalVersion: 1, outcome: .approved)
        XCTAssertEqual(state.approval(cardID: card.id)?.resolvedOutcome, .approved)
        XCTAssertEqual(state.status, .running)
        XCTAssertFalse(state.hasPendingApproval)
        // The resolved card is not actionable.
        XCTAssertNil(state.beginDecision(cardID: card.id, kind: .deny, at: self.baseDate))
    }

    func testDenyAndExpireAreTerminalForCard() {
        var state = RGRayTurnState(accountID: self.accountID)
        XCTAssertTrue(state.beginSend("q"))
        let card = self.card()
        state.apply(.approvalRequired(card))
        XCTAssertNotNil(state.beginDecision(cardID: card.id, kind: .deny, at: self.baseDate))
        state.apply(.approvalResolved(RayApprovalUpdate(cardID: card.id, outcome: .denied)))
        XCTAssertEqual(state.approval(cardID: card.id)?.resolvedOutcome, .denied)
        XCTAssertEqual(state.status, .running)
    }

    func testEditRequiresFreshPreviewBeforeUnlock() {
        var state = RGRayTurnState(accountID: self.accountID)
        XCTAssertTrue(state.beginSend("q"))
        let first = self.card(version: 1, text: "Старый текст")
        state.apply(.approvalRequired(first))

        XCTAssertNil(state.beginEdit(cardID: first.id, text: "   ", at: self.baseDate))
        let locked = state.beginEdit(cardID: first.id, text: "Новый текст", at: self.baseDate)
        XCTAssertEqual(locked, first)
        XCTAssertNil(state.beginDecision(cardID: first.id, kind: .approve, at: self.baseDate))
        XCTAssertNil(state.beginEdit(cardID: first.id, text: "Ещё текст", at: self.baseDate))

        state.finishDecision(cardID: first.id, originalVersion: 1, outcome: .edited)
        XCTAssertTrue(state.approval(cardID: first.id)?.isAwaitingPreview ?? false)
        XCTAssertFalse(state.approval(cardID: first.id)?.isActionable ?? true)

        let fresh = RayApprovalCard(
            id: first.id,
            binding: first.binding,
            subject: first.subject,
            preview: self.preview(text: "Новый текст"),
            createdAt: first.createdAt,
            deadline: first.deadline,
            version: 2,
            isEditable: true
        )
        state.apply(.approvalRequired(fresh))
        XCTAssertEqual(state.approval(cardID: first.id)?.card.version, 2)
        XCTAssertEqual(state.approval(cardID: first.id)?.previewText, "Новый текст")
        XCTAssertTrue(state.approval(cardID: first.id)?.isActionable ?? false)
        // An older version is ignored.
        state.apply(.approvalRequired(first))
        XCTAssertEqual(state.approval(cardID: first.id)?.card.version, 2)
        // Approving the fresh version sends its own version.
        XCTAssertEqual(state.beginDecision(cardID: first.id, kind: .approve, at: self.baseDate)?.version, 2)
    }

    func testFreshPreviewBeforeEditReplyDoesNotRelock() {
        var state = RGRayTurnState(accountID: self.accountID)
        XCTAssertTrue(state.beginSend("q"))
        let first = self.card(version: 1)
        state.apply(.approvalRequired(first))
        _ = state.beginEdit(cardID: first.id, text: "Новый текст", at: self.baseDate)
        let fresh = RayApprovalCard(id: first.id, binding: first.binding, subject: first.subject, preview: self.preview(text: "Новый текст"), createdAt: first.createdAt, deadline: first.deadline, version: 2, isEditable: true)
        state.apply(.approvalRequired(fresh))
        state.finishDecision(cardID: first.id, originalVersion: 1, outcome: .edited)
        XCTAssertFalse(state.approval(cardID: first.id)?.isAwaitingPreview ?? true)
        XCTAssertTrue(state.approval(cardID: first.id)?.isActionable ?? false)
    }

    func testExpiredCardIsSentForExpiryExactlyOnce() {
        var state = RGRayTurnState(accountID: self.accountID)
        XCTAssertTrue(state.beginSend("q"))
        let card = self.card(deadline: self.baseDate.addingTimeInterval(10))
        state.apply(.approvalRequired(card))
        XCTAssertTrue(state.expiredCards(at: self.baseDate.addingTimeInterval(9)).isEmpty)
        XCTAssertNil(state.beginDecision(cardID: card.id, kind: .approve, at: self.baseDate.addingTimeInterval(10)))
        XCTAssertTrue(state.approval(cardID: card.id)?.isExpired ?? false)

        let secondCard = self.card(id: "card-2", deadline: self.baseDate.addingTimeInterval(10))
        state.apply(.approvalRequired(secondCard))
        let due = state.expiredCards(at: self.baseDate.addingTimeInterval(11))
        XCTAssertEqual(due.map(\.id), [card.id, secondCard.id])
        XCTAssertTrue(state.expiredCards(at: self.baseDate.addingTimeInterval(12)).isEmpty)
        XCTAssertTrue(state.approval(cardID: card.id)?.isExpired ?? false)
        XCTAssertFalse(state.approval(cardID: card.id)?.isActionable ?? true)
        XCTAssertEqual(state.approval(cardID: card.id)?.inFlightDecision, .expire)
        state.apply(.approvalResolved(RayApprovalUpdate(cardID: card.id, outcome: .expired)))
        XCTAssertEqual(state.approval(cardID: card.id)?.resolvedOutcome, .expired)
    }

    func testApproveOneOfTwoCardsKeepsWaiting() {
        var state = RGRayTurnState(accountID: self.accountID)
        XCTAssertTrue(state.beginSend("q"))
        let one = self.card(id: "card-1")
        let two = self.card(id: "card-2")
        state.apply(.approvalRequired(one))
        state.apply(.approvalRequired(two))
        XCTAssertEqual(state.pendingApprovals.count, 2)
        _ = state.beginDecision(cardID: one.id, kind: .approve, at: self.baseDate)
        state.finishDecision(cardID: one.id, originalVersion: 1, outcome: .approved)
        XCTAssertEqual(state.status, .waitingApproval)
        _ = state.beginDecision(cardID: two.id, kind: .deny, at: self.baseDate)
        state.finishDecision(cardID: two.id, originalVersion: 1, outcome: .denied)
        XCTAssertEqual(state.status, .running)
    }

    // MARK: - Compaction, failures, stop, invalidation

    func testCompactionAndUsageAreRecorded() {
        var state = RGRayTurnState(accountID: self.accountID)
        XCTAssertTrue(state.beginSend("q"))
        let info = RayCompactionInfo(tokensBefore: 1000, tokensAfter: 400, prunedCount: 3, compactedCount: 5, usedFallback: true)
        state.apply(.compaction(info))
        let usage = RayUsage(inputTokens: 10, outputTokens: 20, totalTokens: 30)
        state.apply(.usage(usage))
        XCTAssertEqual(state.compaction, info)
        XCTAssertEqual(state.usage, usage)
    }

    func testFailureKeepsPartialTextAndExpiresCards() {
        var state = RGRayTurnState(accountID: self.accountID)
        XCTAssertTrue(state.beginSend("q"))
        let card = self.card()
        state.apply(.approvalRequired(card))
        state.apply(.textDelta("Частичный ответ"))
        state.applyFailure(RayFailure(reason: .timeout, message: "timed out"))
        XCTAssertEqual(state.status, .failed(RayFailure(reason: .timeout, message: "timed out")))
        XCTAssertEqual(state.displayText, "Частичный ответ")
        XCTAssertFalse(state.hasPendingApproval)
        XCTAssertEqual(state.approval(cardID: card.id)?.resolvedOutcome, .expired)
        XCTAssertTrue(state.canSend)
    }

    func testStopCancelsPendingCardsAndKeepsPartial() {
        var state = RGRayTurnState(accountID: self.accountID)
        XCTAssertTrue(state.beginSend("q"))
        let card = self.card()
        state.apply(.approvalRequired(card))
        state.apply(.textDelta("Часть"))
        state.markCancelled()
        XCTAssertEqual(state.status, .cancelled)
        XCTAssertEqual(state.displayText, "Часть")
        XCTAssertEqual(state.approval(cardID: card.id)?.resolvedOutcome, .cancelled)
        XCTAssertFalse(state.hasPendingApproval)
        XCTAssertTrue(state.canSend)
    }

    func testFinishedFailureAndCancelledOutcomes() {
        var state = RGRayTurnState(accountID: self.accountID)
        XCTAssertTrue(state.beginSend("q"))
        state.apply(.finished(self.finished(.failed(RayFailure(reason: .provider, message: "bad")), text: "")))
        XCTAssertEqual(state.status, .failed(RayFailure(reason: .provider, message: "bad")))
        XCTAssertFalse(state.turnActive)

        var cancelled = RGRayTurnState(accountID: self.accountID)
        XCTAssertTrue(cancelled.beginSend("q"))
        cancelled.apply(.finished(self.finished(.cancelled, text: "")))
        XCTAssertEqual(cancelled.status, .cancelled)
    }

    func testInvalidateClearsSensitiveDataAndCards() {
        var state = RGRayTurnState(accountID: self.accountID)
        XCTAssertTrue(state.beginSend("Секретный запрос"))
        let card = self.card(text: "Секретный текст ответа")
        state.apply(.approvalRequired(card))
        state.apply(.textDelta("Секретный поток"))
        state.apply(.toolFinished(RayToolResult(callID: RayToolCallID("c"), name: "tg_search", status: .ok, output: "[[tg:-1001234567890:0:101:42]]", durationMilliseconds: 0)))

        state.invalidate()
        XCTAssertEqual(state.status, .invalidated)
        XCTAssertNil(state.userText)
        XCTAssertEqual(state.displayText, "")
        XCTAssertTrue(state.sources.isEmpty)
        XCTAssertTrue(state.confirmedRefs.isEmpty)
        XCTAssertTrue(state.approvals.isEmpty)
        XCTAssertTrue(state.tools.isEmpty)
        XCTAssertFalse(state.canSend)
        XCTAssertTrue(state.renderedTokens(for: "[[tg:-1001234567890:0:101:42]]").allSatisfy { token in
            if case .text = token { return true }
            return false
        })
        // Events arriving after invalidation are ignored.
        state.apply(.textDelta("поздно"))
        state.apply(.approvalRequired(card))
        XCTAssertEqual(state.displayText, "")
        XCTAssertTrue(state.approvals.isEmpty)
    }
}
