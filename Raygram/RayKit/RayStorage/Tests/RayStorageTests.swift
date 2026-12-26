import XCTest
import Security
import RayContracts

final class RayStorageTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        self.directory = FileManager.default.temporaryDirectory.appendingPathComponent("ray-storage-" + UUID().uuidString, isDirectory: true)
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

    private func session(id: String, profile: String, baseURL: String) -> RaySession {
        return RaySession(id: RaySessionID(id), title: id, createdAt: Date(), updatedAt: Date(), retention: .persistent, messageCount: 0, profileID: RayProfileID(profile), baseURL: baseURL)
    }

    func testKeychainDecisionDistinguishesMissingUnavailableAndExisting() {
        XCTAssertEqual(RayKeychainLoadDecision.decide(readStatus: errSecItemNotFound, itemLength: nil, databaseExists: false), .create)
        XCTAssertEqual(RayKeychainLoadDecision.decide(readStatus: errSecItemNotFound, itemLength: nil, databaseExists: true), .failMissingForExisting)
        XCTAssertEqual(RayKeychainLoadDecision.decide(readStatus: errSecInteractionNotAllowed, itemLength: nil, databaseExists: false), .failUnavailable)
        XCTAssertEqual(RayKeychainLoadDecision.decide(readStatus: errSecSuccess, itemLength: 48, databaseExists: true), .useExisting)
        XCTAssertEqual(RayKeychainLoadDecision.decide(readStatus: errSecSuccess, itemLength: 16, databaseExists: true), .failUnavailable)
    }

    func testReopenReadsTheSameHistoryAndRejectsAnotherKey() async throws {
        let account = RayAccountID("1")
        let basePath = self.directory.path
        let storage = try RayStorage.open(accountID: account, basePath: basePath, key: self.key(1))
        let sessionID = RaySessionID("s1")
        try await storage.createSession(self.session(id: sessionID.rawValue, profile: "p1", baseURL: "https://a.example/v1"))
        try await storage.appendMessage(.user("hello", sequence: RayMessageSequence(0), at: Date()), to: sessionID)
        try await storage.appendMessage(.assistant(text: "hi", toolCalls: [], reasoning: nil, sequence: RayMessageSequence(1), at: Date()), to: sessionID)
        storage.close()

        let reopened = try RayStorage.open(accountID: account, basePath: basePath, key: self.key(1))
        let messages = try await reopened.messages(in: sessionID)
        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(messages.first?.text, "hello")
        reopened.close()

        XCTAssertThrowsError(try RayStorage.open(accountID: account, basePath: basePath, key: self.key(2)))
    }

    func testSessionsAreScopedToProfileAndAddress() async throws {
        let storage = try RayStorage.open(accountID: RayAccountID("1"), basePath: self.directory.path, key: self.key(1))
        try await storage.createSession(self.session(id: "a", profile: "p1", baseURL: "https://a.example/v1"))
        try await storage.createSession(self.session(id: "b", profile: "p2", baseURL: "https://b.example/v1"))
        try await storage.createSession(self.session(id: "legacy", profile: "", baseURL: ""))

        let first = try await storage.listSessions(profileID: RayProfileID("p1"), baseURL: "https://a.example/v1")
        XCTAssertEqual(first.map(\.id.rawValue), ["a"])
        let second = try await storage.listSessions(profileID: RayProfileID("p2"), baseURL: "https://b.example/v1")
        XCTAssertEqual(second.map(\.id.rawValue), ["b"])
        // The legacy row stays in the database but is not bound to either scope.
        let all = try await storage.listSessions()
        XCTAssertEqual(all.count, 3)
        storage.close()
    }

    func testToolCallJournalKeepsEqualCallIDsFromDifferentTurnsAndCascades() async throws {
        let storage = try RayStorage.open(accountID: RayAccountID("1"), basePath: self.directory.path, key: self.key(1))
        let sessionID = RaySessionID("s")
        try await storage.createSession(self.session(id: sessionID.rawValue, profile: "p", baseURL: "https://a.example/v1"))
        let first = RayTurn(id: RayTurnID("t1"), sessionID: sessionID, status: .running, startedAt: Date(), finishedAt: nil, failureCode: nil)
        let second = RayTurn(id: RayTurnID("t2"), sessionID: sessionID, status: .running, startedAt: Date(), finishedAt: nil, failureCode: nil)
        try await storage.createTurn(first)
        try await storage.createTurn(second)

        let callID = RayToolCallID("same-call")
        try await storage.recordToolCall(RayToolCallRecord(callID: callID, sessionID: sessionID, turnID: first.id, name: "calculate", argumentsDigest: "d1", status: .started, startedAt: Date(), finishedAt: nil))
        try await storage.recordToolCall(RayToolCallRecord(callID: callID, sessionID: sessionID, turnID: second.id, name: "calculate", argumentsDigest: "d2", status: .started, startedAt: Date(), finishedAt: nil))

        let firstCalls = try await storage.toolCalls(in: first.id)
        let secondCalls = try await storage.toolCalls(in: second.id)
        XCTAssertEqual(firstCalls.count, 1)
        XCTAssertEqual(secondCalls.count, 1)
        XCTAssertEqual(firstCalls.first?.argumentsDigest, "d1")

        // A normal turn completion must not delete the journal rows (no INSERT OR REPLACE on turns).
        var finished = first
        finished.status = .done
        finished.finishedAt = Date()
        try await storage.updateTurn(finished)
        let afterUpdate = try await storage.toolCalls(in: first.id)
        XCTAssertEqual(afterUpdate.count, 1)

        try await storage.recordToolCall(RayToolCallRecord(callID: callID, sessionID: sessionID, turnID: first.id, iteration: 1, name: "calculate", argumentsDigest: "repeat", status: .ok, startedAt: Date(), finishedAt: Date()))
        let repeated = try await storage.toolCalls(in: first.id)
        XCTAssertEqual(repeated.map { $0.argumentsDigest }, ["d1", "repeat"])
        try await storage.deleteSession(id: sessionID)
        let afterDelete = try await storage.toolCallCount(in: sessionID)
        XCTAssertEqual(afterDelete, 0)
        storage.close()
    }

    func testUpgradePreservesUnboundHistoryAndExistingJournal() async throws {
        for version in [1, 2] {
            let account = RayAccountID(String(version))
            let basePath = self.directory.path
            let key = self.key(3)
            let url = RayStorage.databaseURL(accountID: account, basePath: basePath)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let db = try RayDatabase(path: url.path, hexKey: key.map { String(format: "%02x", $0) }.joined())
            let scopeColumns = version == 2 ? ", profile_id TEXT, base_url TEXT" : ""
            let sessionColumn = version == 2 ? ", session_id TEXT" : ""
            try db.execute("CREATE TABLE sessions (id TEXT PRIMARY KEY, title TEXT, retention TEXT, created_at INTEGER, updated_at INTEGER\(scopeColumns))")
            try db.execute("CREATE TABLE turns (id TEXT PRIMARY KEY, session_id TEXT, status TEXT, finished_at INTEGER)")
            try db.execute("CREATE TABLE tool_calls (id TEXT, turn_id TEXT, name TEXT, arguments_digest TEXT, status TEXT, started_at INTEGER, finished_at INTEGER\(sessionColumn))")
            try db.execute("INSERT INTO sessions (id, title, retention) VALUES ('s', 'legacy', 'persistent')")
            try db.execute("INSERT INTO turns (id, session_id, status) VALUES ('t', 's', 'done')")
            try db.execute("INSERT INTO tool_calls (id, turn_id, name, arguments_digest, status, started_at) VALUES ('c', 't', 'calculate', 'original', 'ok', 0)")
            try db.setUserVersion(version)
            db.close()
            let upgraded = try RayStorage.open(accountID: account, basePath: basePath, key: key)
            let legacy = try await upgraded.session(id: RaySessionID("s"))
            XCTAssertEqual(legacy?.title, "legacy")
            XCTAssertNil(legacy?.scope)
            let calls = try await upgraded.toolCalls(in: RayTurnID("t"))
            XCTAssertEqual(calls.first?.argumentsDigest, "original")
            upgraded.close()
        }
    }

    func testAccountIDsAreExactStrings() {
        let max = RayAccountID(String(Int64.max))
        let negative = RayAccountID("-1")
        XCTAssertEqual(max.rawValue, "9223372036854775807")
        XCTAssertEqual(negative.rawValue, "-1")
        XCTAssertNotEqual(RayStorage.databaseURL(accountID: max, basePath: "/tmp"), RayStorage.databaseURL(accountID: negative, basePath: "/tmp"))
    }

    func testTwoAccountsDoNotShareRows() async throws {
        let first = try RayStorage.open(accountID: RayAccountID("1"), basePath: self.directory.path, key: self.key(1))
        let second = try RayStorage.open(accountID: RayAccountID("2"), basePath: self.directory.path, key: self.key(2))
        try await first.createSession(self.session(id: "a", profile: "p", baseURL: "https://a.example/v1"))
        try await second.createSession(self.session(id: "b", profile: "p", baseURL: "https://a.example/v1"))
        let firstSessions = try await first.listSessions()
        let secondSessions = try await second.listSessions()
        XCTAssertEqual(firstSessions.map(\.id.rawValue), ["a"])
        XCTAssertEqual(secondSessions.map(\.id.rawValue), ["b"])
        first.close()
        second.close()
    }
}
