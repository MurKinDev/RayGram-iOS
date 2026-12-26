import XCTest
import Foundation
import RayContracts

final class RayStorageV4Tests: XCTestCase {
    private var directory: URL!
    private let account = RayAccountID("account-1")

    override func setUpWithError() throws {
        self.directory = FileManager.default.temporaryDirectory.appendingPathComponent("ray-storage-v4-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let directory = self.directory {
            try? FileManager.default.removeItem(at: directory)
        }
    }

    private func key(_ value: UInt8) -> Data {
        return Data(repeating: value, count: 48)
    }

    private func open(_ account: RayAccountID? = nil) throws -> RayStorage {
        return try RayStorage.open(accountID: account ?? self.account, basePath: self.directory.path, key: self.key(1))
    }

    private func session(_ id: String, retention: RayRetention = .persistent, profile: String = "p1", baseURL: String = "https://a.example/v1") -> RaySession {
        return RaySession(
            id: RaySessionID(id),
            title: id,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000),
            retention: retention,
            messageCount: 0,
            profileID: RayProfileID(profile),
            baseURL: baseURL
        )
    }

    private func message(_ text: String, sequence: Int64, role: RayRole = .user) -> RayMessage {
        let blocks: [RayContentBlock]
        switch role {
        case .assistant:
            blocks = [.text(text)]
        case .tool:
            blocks = [.toolResult(RayToolResult(callID: RayToolCallID("call-\(sequence)"), name: "calculate", status: .ok, output: text, durationMilliseconds: 1))]
        case .system, .user:
            blocks = [.text(text)]
        }
        return RayMessage(
            sequence: RayMessageSequence(sequence),
            role: role,
            blocks: blocks,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(sequence))
        )
    }

    private func blocksJSON(_ blocks: [RayContentBlock]) throws -> String {
        let data = try JSONEncoder().encode(blocks)
        return try XCTUnwrap(String(data: data, encoding: .utf8))
    }

    private func turn(_ id: String, sessionID: String = "s", status: RayTurnStatus = .running, stateVersion: Int = 0) -> RayTurn {
        return RayTurn(
            id: RayTurnID(id),
            sessionID: RaySessionID(sessionID),
            status: status,
            startedAt: Date(timeIntervalSince1970: 1_700_000_000),
            finishedAt: nil,
            failureCode: nil,
            stateVersion: stateVersion
        )
    }

    private func binding(
        sessionID: String = "s",
        turnID: String = "t1",
        callID: String = "c1",
        operationID: String = "op-1",
        effectKind: String = "tg_send",
        target: String = "acc:100:42",
        digest: String = "args-digest"
    ) -> RayApprovalBinding {
        return RayApprovalBinding(
            accountID: self.account,
            accountGeneration: 1,
            sessionID: RaySessionID(sessionID),
            turnID: RayTurnID(turnID),
            toolCallID: RayToolCallID(callID),
            operationID: RayOperationID(operationID),
            effectClass: .messageSend,
            effectKind: effectKind,
            targetBinding: target,
            argumentsDigest: digest,
            turnStateVersion: 1
        )
    }

    private func approval(
        id: String,
        binding: RayApprovalBinding,
        state: RayApprovalState = .pending,
        version: Int = 1,
        withPreview: Bool = true
    ) -> RayApprovalRecord {
        let preview = withPreview ? RayToolPreview(
            accountID: self.account.rawValue,
            recipientName: "Саша",
            recipientDescription: "Supergroup",
            chatTitle: "Проект",
            threadTitle: "Тема 42",
            replyToDescription: "Сообщение 101",
            fullText: "Секретный текст ответа",
            consequences: "Будет отправлено сообщение",
            targetBinding: binding.targetBinding,
            sourceDescription: "selected",
            isEditable: true,
            isRepeatWarning: false
        ) : nil
        let arguments: RayJSONValue? = withPreview ? .object(["text": .string("Секретный текст ответа")]) : nil
        return RayApprovalRecord(
            id: RayApprovalID(id),
            binding: binding,
            subject: withPreview ? "Ответ в чат «Проект»" : "[redacted]",
            preview: preview,
            arguments: arguments,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            deadline: Date(timeIntervalSince1970: 1_700_000_600),
            state: state,
            decision: nil,
            decidedBy: nil,
            decidedAt: nil,
            version: version
        )
    }

    private func effectKey(operation: String, kind: String = "tg_send", target: String = "acc:100:42", digest: String = "digest") -> RayEffectKey {
        return RayEffectKey(
            operationID: RayOperationID(operation),
            effectKind: kind,
            targetBinding: target,
            argumentsDigest: digest
        )
    }

    private func journalEntry(
        callID: String,
        sessionID: String = "s",
        turnID: String = "t1",
        iteration: Int = 0,
        operation: String,
        effectClass: RayEffectClass = .messageSend,
        effectKey: RayEffectKey?,
        status: RayToolJournalStatus = .gated,
        receipt: RayEffectReceipt? = nil,
        name: String = "tg_send"
    ) -> RayToolJournalEntry {
        return RayToolJournalEntry(
            callID: RayToolCallID(callID),
            sessionID: RaySessionID(sessionID),
            turnID: RayTurnID(turnID),
            iteration: iteration,
            name: name,
            operationID: RayOperationID(operation),
            argumentsDigest: "digest",
            effectClass: effectClass,
            effectKey: effectKey,
            status: status,
            receipt: receipt,
            approvalID: nil,
            startedAt: Date(timeIntervalSince1970: 1_700_000_000),
            finishedAt: nil
        )
    }

    private func compaction(
        sessionID: String = "s",
        expectedActiveCount: Int,
        archive: [RayMessage],
        compactedThrough: Int64,
        summarySequence: Int64,
        summary: String = "Summary: Friday agreement — договорённость о пятнице"
    ) -> RayCompactionCommit {
        let summaryMessage = RayMessage.assistant(
            text: "[conversation summary]\n\(summary)",
            toolCalls: [],
            reasoning: nil,
            sequence: RayMessageSequence(summarySequence),
            at: Date(timeIntervalSince1970: 1_700_001_000)
        )
        return RayCompactionCommit(
            sessionID: RaySessionID(sessionID),
            expectedActiveCount: expectedActiveCount,
            compactedThrough: RayMessageSequence(compactedThrough),
            archiveMessages: archive,
            summaryMessage: summaryMessage,
            summaryText: summary
        )
    }


    private func checkTrue(_ value: Bool, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(value, message, file: file, line: line)
    }

    private func checkFalse(_ value: Bool, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(value, message, file: file, line: line)
    }

    private func checkNil<T>(_ value: T?, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(value, message, file: file, line: line)
    }

    private func checkNotNil<T>(_ value: T?, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNotNil(value, message, file: file, line: line)
    }

    // MARK: - Migration

    func testV3ToV4MigrationPreservesHistorySequencesJournalAndReopens() async throws {
        let url = RayStorage.databaseURL(accountID: self.account, basePath: self.directory.path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let db = try RayDatabase(path: url.path, hexKey: self.key(1).map { String(format: "%02x", $0) }.joined())
        try db.execute("CREATE TABLE sessions (id TEXT PRIMARY KEY, title TEXT NOT NULL, retention TEXT NOT NULL, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, profile_id TEXT, base_url TEXT)")
        try db.execute("CREATE TABLE messages (session_id TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE, seq INTEGER NOT NULL, role TEXT NOT NULL, blocks TEXT NOT NULL, created_at INTEGER NOT NULL, PRIMARY KEY (session_id, seq))")
        try db.execute("CREATE TABLE turns (id TEXT PRIMARY KEY, session_id TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE, status TEXT NOT NULL, started_at INTEGER NOT NULL, finished_at INTEGER, failure_code TEXT)")
        try db.execute("CREATE TABLE tool_calls (id TEXT NOT NULL, session_id TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE, turn_id TEXT NOT NULL REFERENCES turns(id) ON DELETE CASCADE, iteration INTEGER NOT NULL, name TEXT NOT NULL, arguments_digest TEXT NOT NULL, status TEXT NOT NULL, started_at INTEGER NOT NULL, finished_at INTEGER, PRIMARY KEY (turn_id, iteration, id))")
        try db.execute("INSERT INTO sessions (id, title, retention, created_at, updated_at, profile_id, base_url) VALUES ('s', 'Legacy', 'persistent', 1000, 2000, 'p1', 'https://a.example/v1')")
        try db.execute("INSERT INTO turns (id, session_id, status, started_at, finished_at, failure_code) VALUES ('t1', 's', 'done', 1000, 2000, NULL)")
        let firstBlocks = try self.blocksJSON([.text("legacy first")])
        let secondBlocks = try self.blocksJSON([.text("legacy second")])
        try db.execute("INSERT INTO messages (session_id, seq, role, blocks, created_at) VALUES ('s', 0, 'user', ?, 1000)", [.text(firstBlocks)])
        try db.execute("INSERT INTO messages (session_id, seq, role, blocks, created_at) VALUES ('s', 1, 'assistant', ?, 2000)", [.text(secondBlocks)])
        try db.execute("INSERT INTO tool_calls (id, session_id, turn_id, iteration, name, arguments_digest, status, started_at, finished_at) VALUES ('c1', 's', 't1', 0, 'calculate', 'd1', 'ok', 1000, 2000)")
        try db.setUserVersion(3)
        db.close()

        let storage = try self.open()
        let full = try await storage.messages(in: RaySessionID("s"))
        XCTAssertEqual(full.map(\.sequence.value), [0, 1])
        XCTAssertEqual(full.map(\.text), ["legacy first", "legacy second"])
        let active = try await storage.contextMessages(in: RaySessionID("s"))
        XCTAssertEqual(active.map(\.sequence.value), [0, 1])
        let calls = try await storage.toolCalls(in: RayTurnID("t1"))
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls.first?.argumentsDigest, "d1")
        try await storage.appendMessage(self.message("new", sequence: 2), to: RaySessionID("s"))
        storage.close()

        let reopened = try self.open()
        let afterReopen = try await reopened.messages(in: RaySessionID("s"))
        XCTAssertEqual(afterReopen.map(\.sequence.value), [0, 1,2])
        XCTAssertEqual(afterReopen.map(\.text), ["legacy first", "legacy second", "new"])
        reopened.close()
    }

    func testTurnStateVersionRoundTrips() async throws {
        let storage = try self.open()
        try await storage.createSession(self.session("s"))
        var t = self.turn("t1", stateVersion: 3)
        t.status = .running
        try await storage.createTurn(t)
        let openBefore = try await storage.openTurns()
        XCTAssertEqual(openBefore.count, 1)
        XCTAssertEqual(openBefore.first?.stateVersion, 3)
        var updated = t
        updated.status = .done
        updated.stateVersion = 5
        updated.finishedAt = Date(timeIntervalSince1970: 1_700_000_100)
        try await storage.updateTurn(updated)
        let openAfter = try await storage.openTurns()
        XCTAssertTrue(openAfter.isEmpty)
        try await storage.deleteSession(id: RaySessionID("s"))
        let deletedSession = try await storage.session(id: RaySessionID("s"))
        XCTAssertNil(deletedSession)
        storage.close()
        let reopened = try self.open()
        // Reopen verifies migration/recovery remain idempotent with v4 schema.
        let sessionsAfterReopen = try await reopened.listSessions()
        XCTAssertTrue(sessionsAfterReopen.isEmpty)
        reopened.close()
    }

    // MARK: - Compaction and archive

    func testCompactionArchivesPreservesFullHistoryOrderAndSearchAfterReopen() async throws {
        let storage = try self.open()
        let sessionID = RaySessionID("s")
        try await storage.createSession(self.session("s"))
        let texts = [
            "message zero",
            "message one",
            "message two",
            "договорённость на пятницу",
            "Friday agreement details",
            "message five",
            "message six",
            "message seven",
            "message eight",
            "message nine"
        ]
        for (index, text) in texts.enumerated() {
            let role: RayRole = index % 2 == 0 ? .user : .assistant
            try await storage.appendMessage(self.message(text, sequence: Int64(index), role: role), to: sessionID)
        }
        let original = try await storage.messages(in: sessionID)
        XCTAssertEqual(original.count, 10)

        let archive = [original[3], original[4], original[5]]
        let commit = self.compaction(
            expectedActiveCount: 10,
            archive: archive,
            compactedThrough: 5,
            summarySequence: 10
        )
        let committed = try await storage.applyCompaction(commit)
        XCTAssertTrue(committed)

        let active = try await storage.contextMessages(in: sessionID)
        XCTAssertEqual(active.map(\.sequence.value), [0, 1, 2,10,6, 7, 8, 9], "summary must sit at the compaction boundary between head and tail")
        XCTAssertEqual(active[0].text, "message zero")
        XCTAssertEqual(active[1].text, "message one")
        XCTAssertEqual(active[2].text, "message two")
        XCTAssertEqual(active[3].sequence.value, 10)
        XCTAssertTrue(active[3].text.contains("договорённость о пятнице"))
        XCTAssertEqual(active[4].text, "message six")

        let full = try await storage.messages(in: sessionID)
        XCTAssertEqual(full.count, 11, "archived rows and the summary stay in full history")
        XCTAssertEqual(full.filter { $0.sequence.value < 10 }.map(\.sequence.value), Array(0 ..< 10))
        XCTAssertEqual(full.first(where: { $0.sequence.value == 4 })?.text, "Friday agreement details")
        XCTAssertEqual(full.first(where: { $0.sequence.value == 5 })?.text, "message five")
        XCTAssertEqual(full.last?.sequence.value, 10)

        let fridayHits = try await storage.searchArchive(sessionID: sessionID, query: "friday", limit: 10)
        XCTAssertTrue(fridayHits.contains(where: { $0.sequence.value == 4 }))
        XCTAssertTrue(fridayHits.contains(where: { $0.sequence.value == 10 }))
        XCTAssertTrue(fridayHits.allSatisfy { $0.sessionID == sessionID })
        let cyrillicHits = try await storage.searchArchive(sessionID: sessionID, query: "ДОГОВОРЁННОСТЬ", limit: 10)
        XCTAssertTrue(cyrillicHits.contains(where: { $0.sequence.value == 3 }))
        let limited = try await storage.searchArchive(sessionID: sessionID, query: "message", limit: 1)
        XCTAssertEqual(limited.count, 1)
        let empty = try await storage.searchArchive(sessionID: sessionID, query: "   ", limit: 10)
        XCTAssertTrue(empty.isEmpty)
        storage.close()

        let reopened = try self.open()
        let activeAfterRestart = try await reopened.contextMessages(in: sessionID)
        XCTAssertEqual(activeAfterRestart.map(\.sequence.value), [0, 1, 2,10,6, 7, 8, 9])
        let hitsAfterRestart = try await reopened.searchArchive(sessionID: sessionID, query: "agreement", limit: 10)
        XCTAssertTrue(hitsAfterRestart.contains(where: { $0.sequence.value == 4 }))
        XCTAssertTrue(hitsAfterRestart.contains(where: { $0.sequence.value == 10 }))
        reopened.close()
    }

    func testCompactionCASValidationRejectsConflictsAndLeavesWindowUnchanged() async throws {
        let storage = try self.open()
        let sessionID = RaySessionID("s")
        try await storage.createSession(self.session("s"))
        for index in 0 ..< 8 {
            try await storage.appendMessage(self.message("msg \(index)", sequence: Int64(index)), to: sessionID)
        }
        let original = try await storage.messages(in: sessionID)
        let archive = [original[3], original[4], original[5]]

        // Wrong active count.
        let wrongCount = self.compaction(expectedActiveCount: 7, archive: archive, compactedThrough: 5, summarySequence: 8)
        let countResult = try await storage.applyCompaction(wrongCount)
        XCTAssertFalse(countResult)
        // Wrong range (does not end at compactedThrough).
        let wrongBoundary = self.compaction(expectedActiveCount: 8, archive: archive, compactedThrough: 4, summarySequence: 8)
        let rangeResult = try await storage.applyCompaction(wrongBoundary)
        XCTAssertFalse(rangeResult)
        // Non-contiguous archive range.
        let nonContiguous = self.compaction(expectedActiveCount: 8, archive: [original[2], original[4]], compactedThrough: 4, summarySequence: 8)
        let contiguousResult = try await storage.applyCompaction(nonContiguous)
        XCTAssertFalse(contiguousResult)
        // Summary sequence collides with the full history.
        let collision = self.compaction(expectedActiveCount: 8, archive: archive, compactedThrough: 5, summarySequence: 2)
        let collisionResult = try await storage.applyCompaction(collision)
        XCTAssertFalse(collisionResult)
        // Supplied archive content must match the stored active rows.
        let forged = self.message("forged content", sequence: 5)
        let forgedCommit = self.compaction(expectedActiveCount: 8, archive: [original[3], original[4], forged], compactedThrough: 5, summarySequence: 8)
        let forgedResult = try await storage.applyCompaction(forgedCommit)
        XCTAssertFalse(forgedResult)

        let activeAfterFailures = try await storage.contextMessages(in: sessionID)
        XCTAssertEqual(activeAfterFailures, original, "a failed CAS/range check must not change the active window")
        let fullAfterFailures = try await storage.messages(in: sessionID)
        XCTAssertEqual(fullAfterFailures, original)
        let hits = try await storage.searchArchive(sessionID: sessionID, query: "msg", limit: 10)
        XCTAssertTrue(hits.isEmpty)

        let good = self.compaction(expectedActiveCount: 8, archive: archive, compactedThrough: 5, summarySequence: 8)
        self.checkTrue(try await storage.applyCompaction(good))
        // Retrying the same commit is now stale.
        self.checkFalse(try await storage.applyCompaction(good))
        let active = try await storage.contextMessages(in: sessionID)
        XCTAssertEqual(active.map(\.sequence.value), [0, 1, 2,8,6, 7])
        storage.close()
    }

    func testSecondCompactionHandlesNonMonotonicSummarySequence() async throws {
        let storage = try self.open()
        let sessionID = RaySessionID("s")
        try await storage.createSession(self.session("s"))
        for index in 0 ..< 10 {
            try await storage.appendMessage(self.message("msg \(index)", sequence: Int64(index)), to: sessionID)
        }
        let firstOriginal = try await storage.messages(in: sessionID)
        self.checkTrue(try await storage.applyCompaction(self.compaction(
            expectedActiveCount: 10,
            archive: [firstOriginal[3], firstOriginal[4], firstOriginal[5]],
            compactedThrough: 5,
            summarySequence: 10
        )))
        let activeAfterFirst = try await storage.contextMessages(in: sessionID)
        XCTAssertEqual(activeAfterFirst.map(\.sequence.value), [0, 1, 2,10,6, 7, 8, 9])

        // Logical active order is [0,1,2,10,6,7,8,9]. Archive [2,10,6] (non-monotonic sequence values).
        let archive = [activeAfterFirst[2], activeAfterFirst[3], activeAfterFirst[4]]
        let second = self.compaction(
            expectedActiveCount: 8,
            archive: archive,
            compactedThrough: 6,
            summarySequence: 11,
            summary: "Summary two"
        )
        let committed = try await storage.applyCompaction(second)
        XCTAssertTrue(committed)
        let activeAfterSecond = try await storage.contextMessages(in: sessionID)
        XCTAssertEqual(activeAfterSecond.map(\.sequence.value), [0, 1,11,7, 8, 9])
        // Full history retains every original message and both summaries with unique sequences.
        let full = try await storage.messages(in: sessionID)
        let originalSeqs = full.filter { $0.sequence.value < 10 }.map(\.sequence.value)
        XCTAssertEqual(originalSeqs, Array(0 ..< 10))
        XCTAssertTrue(full.contains(where: { $0.sequence.value == 10 }))
        XCTAssertTrue(full.contains(where: { $0.sequence.value == 11 }))
        let archivedHits = try await storage.searchArchive(sessionID: sessionID, query: "Summary two", limit: 10)
        XCTAssertTrue(archivedHits.contains(where: { $0.sequence.value == 11 }))
        storage.close()
    }

    // MARK: - Journal

    func testReserveEffectAtomicUniqueClaimAndOrdinaryWritesCannotTransferClaim() async throws {
        let storage = try self.open()
        let key = self.effectKey(operation: "op-1")
        let first = self.journalEntry(callID: "call-1", operation: "op-1", effectKey: key, status: .started)
        self.checkTrue(try await storage.reserveEffect(first))
        self.checkFalse(try await storage.reserveEffect(first), "repeated reserve must return false")
        let secondCall = self.journalEntry(callID: "call-2", turnID: "t2", iteration: 1, operation: "op-1", effectKey: key, status: .started)
        self.checkFalse(try await storage.reserveEffect(secondCall), "a claim is unique per effect key across calls")
        let found = try await storage.effectJournalEntry(for: key)
        XCTAssertEqual(found?.callID, RayToolCallID("call-1"))

        // reserveEffect records a started entry even if the caller passes a gated/approved record.
        let approvedKey = self.effectKey(operation: "op-approved")
        let approvedEntry = self.journalEntry(callID: "call-approved", operation: "op-approved", effectKey: approvedKey, status: .approved)
        self.checkTrue(try await storage.reserveEffect(approvedEntry))
        let reserved = try await storage.effectJournalEntry(for: approvedKey)
        XCTAssertEqual(reserved?.status, .started)
        self.checkFalse(try await storage.reserveEffect(self.journalEntry(callID: "call-approved-2", turnID: "t2", iteration: 1, operation: "op-approved", effectKey: approvedKey, status: .started)))

        // A gated row saved before approval can still be atomically claimed and moved to started.
        let gatedKey = self.effectKey(operation: "op-gated-reserve")
        let gatedEntry = self.journalEntry(callID: "call-gated", operation: "op-gated-reserve", effectKey: gatedKey, status: .gated)
        try await storage.saveToolJournalEntry(gatedEntry)
        self.checkTrue(try await storage.reserveEffect(gatedEntry))
        let gatedReserved = try await storage.effectJournalEntry(for: gatedKey)
        XCTAssertEqual(gatedReserved?.status, .started)
        self.checkFalse(try await storage.reserveEffect(gatedEntry), "repeated reserve of a gated row must fail")

        // Ordinary journal writes never create, release, or transfer a claim.
        var gated = first
        gated.status = .approved
        gated.receipt = .notStarted
        try await storage.saveToolJournalEntry(gated)
        self.checkFalse(try await storage.reserveEffect(secondCall))
        let afterSave = try await storage.effectJournalEntry(for: key)
        XCTAssertEqual(afterSave?.status, .approved)
        XCTAssertEqual(afterSave?.receipt, .notStarted)

        // Saving the same call with a different effect key is rejected.
        let differentKey = self.effectKey(operation: "op-1", digest: "other")
        var changedKey = first
        changedKey = RayToolJournalEntry(
            callID: changedKey.callID,
            sessionID: changedKey.sessionID,
            turnID: changedKey.turnID,
            iteration: changedKey.iteration,
            name: changedKey.name,
            operationID: changedKey.operationID,
            argumentsDigest: changedKey.argumentsDigest,
            effectClass: changedKey.effectClass,
            effectKey: differentKey,
            status: .ok,
            receipt: .mutationCommitted,
            approvalID: nil,
            startedAt: changedKey.startedAt,
            finishedAt: Date(timeIntervalSince1970: 1_700_000_100)
        )
        do {
            try await storage.saveToolJournalEntry(changedKey)
            XCTFail("changing the key of a claimed call must be rejected")
        } catch let error as RayStorageError {
            XCTAssertEqual(error, .invalidRecord("effectKey"))
        } catch {
            XCTFail("unexpected error: \(error)")
        }
        // Saving a claimed call into another session is rejected as well.
        let movedSession = self.journalEntry(callID: "call-1", sessionID: "other-session", operation: "op-1", effectKey: key, status: .ok)
        do {
            try await storage.saveToolJournalEntry(movedSession)
            XCTFail("changing the session of a claimed call must be rejected")
        } catch let error as RayStorageError {
            XCTAssertEqual(error, .invalidRecord("sessionID"))
        } catch {
            XCTFail("unexpected error: \(error)")
        }

        // Ordinary write for another call with the same key does not steal it.
        let ordinarySecond = journalEntry(callID: "call-2", turnID: "t2", iteration: 1, operation: "op-1", effectKey: key, status: .gated)
        try await storage.saveToolJournalEntry(ordinarySecond)
        let stillFirst = try await storage.effectJournalEntry(for: key)
        XCTAssertEqual(stillFirst?.callID, RayToolCallID("call-1"))

        // Same call ID in another turn/iteration is a distinct journal row, but reserve still uses key uniqueness.
        let sameCallOtherTurn = self.journalEntry(callID: "call-1", turnID: "t2", iteration: 1, operation: "op-2", effectKey: self.effectKey(operation: "op-2"), status: .started)
        self.checkTrue(try await storage.reserveEffect(sameCallOtherTurn))
        self.checkNotNil(try await storage.toolJournalEntry(callID: RayToolCallID("call-1"), turnID: RayTurnID("t2"), iteration: 1))

        // nil key is rejected.
        let nilKey = self.journalEntry(callID: "call-nil", operation: "op-3", effectKey: nil)
        do {
            _ = try await storage.reserveEffect(nilKey)
            XCTFail("reserve requires a non-nil key")
        } catch let error as RayStorageError {
            XCTAssertEqual(error, .invalidRecord("effectKey"))
        } catch {
            XCTFail("unexpected error: \(error)")
        }
        let entries = try await storage.journalEntries(in: RaySessionID("s"))
        XCTAssertTrue(entries.contains(where: { $0.callID == RayToolCallID("call-1") }))
        storage.close()
    }

    func testConcurrentReserveAndApprovalCASRaces() async throws {
        let storage = try self.open()
        try await storage.createSession(self.session("s"))
        let key = self.effectKey(operation: "op-race")
        let entries = (0 ..< 8).map { index in
            self.journalEntry(callID: "call-\(index)", operation: "op-race", effectKey: key, status: .started)
        }
        let results = try await withThrowingTaskGroup(of: Bool.self) { group in
            for entry in entries {
                group.addTask {
                    return try await storage.reserveEffect(entry)
                }
            }
            var values: [Bool] = []
            for try await result in group {
                values.append(result)
            }
            return values
        }
        XCTAssertEqual(results.filter { $0 }.count, 1, "only one concurrent claim may succeed")
        XCTAssertEqual(results.filter { !$0 }.count, entries.count - 1)

        let record = self.approval(id: "a1", binding: self.binding())
        self.checkTrue(try await storage.saveApproval(record, expectedVersion: nil))
        // An update must advance the version; otherwise a second writer with the same CAS token would succeed.
        self.checkFalse(try await storage.saveApproval(record, expectedVersion: 1), "updates must increment version")
        var edited = record
        edited.version = 2
        edited.decision = .approve
        edited.state = .granted
        let casResults = try await withThrowingTaskGroup(of: Bool.self) { group in
            for _ in 0 ..< 6 {
                group.addTask {
                    return try await storage.saveApproval(edited, expectedVersion: 1)
                }
            }
            var values: [Bool] = []
            for try await result in group {
                values.append(result)
            }
            return values
        }
        XCTAssertEqual(casResults.filter { $0 }.count, 1, "CAS must allow exactly one writer for a version")
        let stored = try await storage.approval(id: RayApprovalID("a1"))
        XCTAssertEqual(stored?.version, 2)
        XCTAssertEqual(stored?.state, .granted)
        self.checkFalse(try await storage.saveApproval(record, expectedVersion: 1))
        self.checkFalse(try await storage.saveApproval(record, expectedVersion: nil), "insert with nil expectedVersion fails when row exists")
        storage.close()
    }

    func testStartedMutationRecoveryBecomesUncertainWithoutReAdmission() async throws {
        let storage = try self.open()
        let key = self.effectKey(operation: "op-recover")
        let mutation = self.journalEntry(callID: "call-mut", operation: "op-recover", effectClass: .messageSend, effectKey: key, status: .started)
        self.checkTrue(try await storage.reserveEffect(mutation))
        let readKey = self.effectKey(operation: "op-read", kind: "tg_search")
        let readEntry = self.journalEntry(callID: "call-read", operation: "op-read", effectClass: .localRead, effectKey: readKey, status: .started, name: "tg_search")
        try await storage.saveToolJournalEntry(readEntry)
        // A mutation row written through an ordinary save without a claim must still block retry after recovery.
        let unclaimedKey = self.effectKey(operation: "op-unclaimed")
        let unclaimed = self.journalEntry(callID: "call-unclaimed", operation: "op-unclaimed", effectKey: unclaimedKey, status: .started)
        try await storage.saveToolJournalEntry(unclaimed)

        try await storage.markInterruptedJournalEntries()

        let recoveredMutation = try await storage.effectJournalEntry(for: key)
        XCTAssertEqual(recoveredMutation?.status, .interrupted)
        XCTAssertEqual(recoveredMutation?.receipt, .uncertain)
        XCTAssertNotNil(recoveredMutation?.finishedAt)
        let recoveredRead = try await storage.toolJournalEntry(callID: RayToolCallID("call-read"), turnID: RayTurnID("t1"), iteration: 0)
        XCTAssertEqual(recoveredRead?.status, .interrupted)
        XCTAssertNil(recoveredRead?.receipt)

        // The claim survives, so a retry with a fresh call ID is not admitted.
        let retry = self.journalEntry(callID: "call-retry", turnID: "t2", iteration: 1, operation: "op-recover", effectKey: key, status: .started)
        self.checkFalse(try await storage.reserveEffect(retry))
        let afterRetry = try await storage.effectJournalEntry(for: key)
        XCTAssertEqual(afterRetry?.receipt, .uncertain)

        let recoveredUnclaimed = try await storage.effectJournalEntry(for: unclaimedKey)
        XCTAssertEqual(recoveredUnclaimed?.status, .interrupted)
        XCTAssertEqual(recoveredUnclaimed?.receipt, .uncertain)
        let unclaimedRetry = self.journalEntry(callID: "call-unclaimed-2", turnID: "t2", iteration: 1, operation: "op-unclaimed", effectKey: unclaimedKey, status: .started)
        self.checkFalse(try await storage.reserveEffect(unclaimedRetry))
        storage.close()
    }

    func testInterruptedMutationRecoveryAlsoHappensOnReopen() async throws {
        let storage = try self.open()
        let key = self.effectKey(operation: "op-open-recover")
        let mutation = self.journalEntry(callID: "call-mut", operation: "op-open-recover", effectKey: key, status: .started)
        self.checkTrue(try await storage.reserveEffect(mutation))
        storage.close()

        let reopened = try self.open()
        let entry = try await reopened.effectJournalEntry(for: key)
        XCTAssertEqual(entry?.status, .interrupted)
        XCTAssertEqual(entry?.receipt, .uncertain)
        let retry = self.journalEntry(callID: "call-retry", turnID: "t2", iteration: 1, operation: "op-open-recover", effectKey: key, status: .started)
        self.checkFalse(try await reopened.reserveEffect(retry))
        reopened.close()
    }

    // MARK: - Approvals, ephemeral metadata, cleanup

    func testRecoveryWithdrawsAllCardsAndRetainsOnlyPermittedPreviews() async throws {
        let storage = try self.open()
        try await storage.createSession(self.session("persistent", retention: .persistent))

        let persistentBinding = self.binding(sessionID: "persistent", callID: "c-persistent")
        let persistentRecord = self.approval(id: "a-persistent", binding: persistentBinding, withPreview: true)
        self.checkTrue(try await storage.saveApproval(persistentRecord, expectedVersion: nil))

        // An ephemeral session has no row on disk; FK must not reject the metadata row.
        let ephemeralBinding = self.binding(sessionID: "ephemeral-missing", callID: "c-ephemeral")
        let ephemeralRecord = self.approval(id: "a-ephemeral", binding: ephemeralBinding, withPreview: true)
        self.checkTrue(try await storage.saveApproval(ephemeralRecord, expectedVersion: nil))
        let storedEphemeral = try await storage.approval(id: RayApprovalID("a-ephemeral"))
        XCTAssertEqual(storedEphemeral?.subject, "[redacted]")
        XCTAssertNil(storedEphemeral?.preview)
        XCTAssertNil(storedEphemeral?.arguments)
        XCTAssertEqual(storedEphemeral?.state, .pending)

        try await storage.createTurn(self.turn("waiting", sessionID: "persistent", status: .waitingApproval))
        let open = try await storage.openTurns()
        XCTAssertEqual(open.first?.status, .waitingApproval)
        // The waiting producer is gone on restart, even if a preview was retained.
        try await storage.markInterruptedJournalEntries()
        let pending = try await storage.pendingApprovals()
        XCTAssertTrue(pending.isEmpty)
        let openAfterRecovery = try await storage.openTurns()
        XCTAssertTrue(openAfterRecovery.isEmpty)
        let withdrawn = try await storage.approval(id: RayApprovalID("a-ephemeral"))
        XCTAssertEqual(withdrawn?.state, .withdrawn)
        XCTAssertEqual(withdrawn?.decision, .withdraw)
        XCTAssertEqual(withdrawn?.version, 2)
        XCTAssertNotNil(withdrawn?.decidedAt)
        let persistentAfter = try await storage.approval(id: RayApprovalID("a-persistent"))
        XCTAssertEqual(persistentAfter?.state, .withdrawn)
        XCTAssertEqual(persistentAfter?.preview?.fullText, "Секретный текст ответа")

        try await storage.deleteApprovals(in: RaySessionID("persistent"))
        self.checkNil(try await storage.approval(id: RayApprovalID("a-persistent")))
        storage.close()

        let reopened = try self.open()
        let pendingAfterRestart = try await reopened.pendingApprovals()
        XCTAssertTrue(pendingAfterRestart.isEmpty)
        reopened.close()
    }

    func testEphemeralJournalWorksWithoutSessionForeignKeyAndSurvivesRecovery() async throws {
        let storage = try self.open()
        let key = self.effectKey(operation: "op-ephemeral", target: "acc:ephemeral:1")
        let entry = self.journalEntry(callID: "call-e", sessionID: "no-such-session", operation: "op-ephemeral", effectKey: key, status: .started)
        self.checkTrue(try await storage.reserveEffect(entry))
        let stored = try await storage.toolJournalEntry(callID: RayToolCallID("call-e"), turnID: RayTurnID("t1"), iteration: 0)
        XCTAssertEqual(stored?.effectKey, key)
        try await storage.markInterruptedJournalEntries()
        let recovered = try await storage.effectJournalEntry(for: key)
        XCTAssertEqual(recovered?.receipt, .uncertain)
        XCTAssertEqual(recovered?.status, .interrupted)
        self.checkFalse(try await storage.reserveEffect(self.journalEntry(callID: "call-e2", sessionID: "no-such-session", operation: "op-ephemeral", effectKey: key, status: .started)))
        let entries = try await storage.journalEntries(in: RaySessionID("no-such-session"))
        XCTAssertEqual(entries.count, 1)
        storage.close()
    }

    func testDeleteSessionAndDeleteAllSessionsCleanupEverything() async throws {
        let storage = try self.open()
        let sessionA = RaySessionID("s-a")
        let sessionB = RaySessionID("s-b")
        try await storage.createSession(self.session("s-a"))
        try await storage.createSession(self.session("s-b"))
        for sessionID in [sessionA, sessionB] {
            for index in 0 ..< 6 {
                try await storage.appendMessage(self.message("\(sessionID.rawValue) msg \(index)", sequence: Int64(index)), to: sessionID)
            }
            let messages = try await storage.messages(in: sessionID)
            self.checkTrue(try await storage.applyCompaction(self.compaction(
                sessionID: sessionID.rawValue,
                expectedActiveCount: 6,
                archive: [messages[2], messages[3]],
                compactedThrough: 3,
                summarySequence: 6,
                summary: "Summary \(sessionID.rawValue)"
            )))
            let key = self.effectKey(operation: "op-\(sessionID.rawValue)", target: sessionID.rawValue)
            let entry = self.journalEntry(callID: "call-\(sessionID.rawValue)", sessionID: sessionID.rawValue, operation: "op-\(sessionID.rawValue)", effectKey: key, status: .started)
            self.checkTrue(try await storage.reserveEffect(entry))
            let record = self.approval(
                id: "approval-\(sessionID.rawValue)",
                binding: self.binding(sessionID: sessionID.rawValue, callID: "call-\(sessionID.rawValue)")
            )
            self.checkTrue(try await storage.saveApproval(record, expectedVersion: nil))
        }
        // Isolation check before deletion.
        self.checkTrue(try await storage.searchArchive(sessionID: sessionA, query: "s-a", limit: 10).count > 0)
        self.checkTrue(try await storage.searchArchive(sessionID: sessionB, query: "s-a", limit: 10).isEmpty)

        try await storage.deleteSession(id: sessionA)
        self.checkTrue(try await storage.searchArchive(sessionID: sessionA, query: "s-a", limit: 10).isEmpty)
        self.checkTrue(try await storage.journalEntries(in: sessionA).isEmpty)
        self.checkTrue(try await storage.approvals(in: sessionA).isEmpty)
        self.checkTrue(try await storage.contextMessages(in: sessionA).isEmpty)
        self.checkTrue(try await storage.searchArchive(sessionID: sessionB, query: "s-b", limit: 10).count > 0)

        try await storage.deleteAllSessions()
        self.checkTrue(try await storage.listSessions().isEmpty)
        self.checkTrue(try await storage.searchArchive(sessionID: sessionB, query: "s-b", limit: 10).isEmpty)
        self.checkTrue(try await storage.journalEntries(in: sessionB).isEmpty)
        self.checkTrue(try await storage.pendingApprovals().isEmpty)
        // A deleted session's effect key can be claimed again after cleanup.
        let key = self.effectKey(operation: "op-s-b", target: "s-b")
        self.checkTrue(try await storage.reserveEffect(self.journalEntry(callID: "call-again", sessionID: "s-b", operation: "op-s-b", effectKey: key, status: .started)))
        storage.close()
    }
}
