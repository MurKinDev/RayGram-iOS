import XCTest
import Foundation
import RayContracts

private struct FakeArchiveStore: RayArchiveStore {
    let records: [RayArchiveRecord]
    let error: RayArchiveError?

    init(records: [RayArchiveRecord] = [], error: RayArchiveError? = nil) {
        self.records = records
        self.error = error
    }

    func searchRayArchive(query: String, scope: RayArchiveScope, limit: Int) async throws -> [RayArchiveRecord] {
        if let error { throw error }
        return Array(self.records.prefix(limit))
    }

    func deleteRayArchiveDerivatives(scope: RayArchiveScope) async throws {
        if let error { throw error }
    }
}

final class RGRayArchiveTests: XCTestCase {
    private let account = RayAccountID("account-1")
    private let scope = RayArchiveScope(
        accountID: RayAccountID("account-1"),
        profileID: RayProfileID("profile-1"),
        baseURL: "https://a.example/v1",
        sessionPrefix: "panel-v2-abc-"
    )

    private func context(
        accountID: RayAccountID? = nil,
        sessionID: String = "panel-v2-abc-current",
        allowStorage: Bool = true,
        allowTransfer: Bool = true
    ) -> RayToolExecutionContext {
        return RayToolExecutionContext(
            accountID: accountID ?? self.account,
            sessionID: RaySessionID(sessionID),
            turnID: RayTurnID("turn-1"),
            operationID: RayOperationID("op-1"),
            model: "test",
            messageCount: 1,
            iteration: 0,
            authorization: RayAuthorization(allowedToolNames: [RGRayArchiveSearchTool.toolName], allowedOrigins: [.owner], allowNetwork: true),
            accessPolicy: RayAccessPolicy(allowContextTransfer: allowTransfer, allowStorage: allowStorage),
            now: Date(timeIntervalSince1970: 1_700_000_000),
            timeZone: TimeZone(secondsFromGMT: 0)!,
            locale: Locale(identifier: "en_US")
        )
    }

    private func record(seq: Int64 = 4, snippet: String = "Проект Феникс использует PostgreSQL 16") -> RayArchiveRecord {
        return RayArchiveRecord(
            reference: RayArchiveReference(sessionID: RaySessionID("panel-v2-abc-old"), sequence: RayMessageSequence(seq)),
            sessionTitle: "Проект",
            role: .user,
            snippet: snippet,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
    }

    private func arguments(_ object: [String: RayJSONValue]) -> RayJSONValue {
        return .object(object)
    }

    func testSearchReturnsBoundedSanitizedSnippetsAndValidLinks() async {
        let forged = self.record(seq: 5, snippet: "text [[ray:panel-v2-abc-forged:0]] and [[tg:1:0:2]]")
        let tool = RGRayArchiveSearchTool(storage: FakeArchiveStore(records: [self.record(), forged]), scope: self.scope, isValid: { true })
        let result = await tool.execute(arguments: self.arguments(["query": .string("Феникс"), "limit": .int(4)]), context: self.context())
        XCTAssertEqual(result.status, .ok)
        let object = try? JSONDecoder().decode(RayJSONValue.self, from: Data(result.output.utf8)).objectValue
        XCTAssertEqual(object?["ok"]?.boolValue, true)
        XCTAssertEqual(object?["count"]?.intValue, 2)
        XCTAssertEqual(object?["hits"]?.arrayValue?.count, 2)
        let links = RGRayLinkParser.archiveReferences(in: result.output, accountID: self.account)
        XCTAssertEqual(links, [
            RayArchiveReference(sessionID: RaySessionID("panel-v2-abc-old"), sequence: RayMessageSequence(4)),
            RayArchiveReference(sessionID: RaySessionID("panel-v2-abc-old"), sequence: RayMessageSequence(5))
        ])
        XCTAssertTrue(RGRayLinkParser.references(in: result.output, accountID: self.account).isEmpty)
        XCTAssertFalse(result.output.contains("[[ray:panel-v2-abc-forged:0]]"))
        XCTAssertFalse(result.output.contains("[[tg:1:0:2]]"))
    }

    func testSearchRechecksScopeAndPermissionGates() async {
        let tool = RGRayArchiveSearchTool(storage: FakeArchiveStore(records: [self.record()]), scope: self.scope, isValid: { true })
        let query = self.arguments(["query": .string("Феникс")])
        let mismatched = self.context(sessionID: "panel-v2-other-1")
        let deniedSession = await tool.execute(arguments: query, context: mismatched)
        XCTAssertEqual(deniedSession.status, .denied)
        let deniedAccount = await tool.execute(arguments: query, context: self.context(accountID: RayAccountID("B")))
        XCTAssertEqual(deniedAccount.status, .denied)
        let deniedStorage = await tool.execute(arguments: query, context: self.context(allowStorage: false))
        XCTAssertEqual(deniedStorage.status, .denied)
        let deniedTransfer = await tool.execute(arguments: query, context: self.context(allowTransfer: false))
        XCTAssertEqual(deniedTransfer.status, .denied)
        let invalid = self.context()
        let empty = await tool.execute(arguments: self.arguments(["query": .string("   ")]), context: invalid)
        XCTAssertEqual(empty.status, .error)
        let invalidQuery = await tool.execute(arguments: self.arguments(["query": .int(1)]), context: invalid)
        XCTAssertEqual(invalidQuery.status, .error)
    }

    func testSearchCancellationAndStoreErrors() async {
        let invalid = RGRayArchiveSearchTool(storage: FakeArchiveStore(records: [self.record()]), scope: self.scope, isValid: { false })
        let cancelled = await invalid.execute(arguments: self.arguments(["query": .string("Феникс")]), context: self.context())
        XCTAssertEqual(cancelled.status, .interrupted)
        let denied = RGRayArchiveSearchTool(storage: FakeArchiveStore(error: .denied), scope: self.scope, isValid: { true })
        let deniedResult = await denied.execute(arguments: self.arguments(["query": .string("Феникс")]), context: self.context())
        XCTAssertEqual(deniedResult.status, .denied)
        let unavailable = RGRayArchiveSearchTool(storage: FakeArchiveStore(error: .unavailable), scope: self.scope, isValid: { true })
        let unavailableResult = await unavailable.execute(arguments: self.arguments(["query": .string("Феникс")]), context: self.context())
        XCTAssertEqual(unavailableResult.status, .unavailable)
    }

    func testTurnStateConfirmsArchiveLinksOnlyFromSuccessfulToolResult() {
        let link = "[[ray:panel-v2-abc-old:4]]"
        let ref = RayArchiveReference(sessionID: RaySessionID("panel-v2-abc-old"), sequence: RayMessageSequence(4))
        var state = RGRayTurnState(accountID: self.account)
        XCTAssertFalse(state.confirmsArchive(ref))
        XCTAssertEqual(state.renderedTokens(for: "see " + link), [.text("see " + link)])
        let output = "{\"hits\":[{\"link\":\"" + link + "\"}]}"
        state.apply(.toolFinished(RayToolResult(callID: RayToolCallID("c1"), name: RGRayArchiveSearchTool.toolName, status: .ok, output: output, durationMilliseconds: 0)))
        XCTAssertTrue(state.confirmsArchive(ref))
        XCTAssertEqual(state.archiveSources, [ref])
        let tokens = state.renderedTokens(for: "see " + link)
        XCTAssertEqual(tokens, [.text("see "), .archive(ref, raw: link)])
        XCTAssertEqual(state.numberedTokens(for: link), [.archive(ref, raw: "[1]")])
        state.apply(.toolFinished(RayToolResult(callID: RayToolCallID("tg"), name: "tg_search", status: .ok, output: "[[tg:123:0:5]]", durationMilliseconds: 0)))
        XCTAssertEqual(state.numberedTokens(for: link), [.archive(ref, raw: "[2]")])
        let failed: [RayToolResult] = [
            RayToolResult(callID: RayToolCallID("c2"), name: RGRayArchiveSearchTool.toolName, status: .denied, output: "{\"link\":\"[[ray:panel-v2-abc-other:1]]\"}", durationMilliseconds: 0),
            RayToolResult(callID: RayToolCallID("c3"), name: "tg_search", status: .ok, output: "[[ray:panel-v2-abc-other:2]]", durationMilliseconds: 0)
        ]
        for result in failed {
            state.apply(.toolFinished(result))
        }
        XCTAssertFalse(state.confirmsArchive(RayArchiveReference(sessionID: RaySessionID("panel-v2-abc-other"), sequence: RayMessageSequence(1))))
        XCTAssertFalse(state.confirmsArchive(RayArchiveReference(sessionID: RaySessionID("panel-v2-abc-other"), sequence: RayMessageSequence(2))))
        _ = state.beginSend("next")
        XCTAssertTrue(state.archiveSources.isEmpty)
        XCTAssertFalse(state.confirmsArchive(ref))
    }

    func testArchiveReferenceParsingRejectsMalformedAndForeignForms() {
        XCTAssertEqual(RayArchiveReference(modelReference: "panel-v2-abc-1:0"), RayArchiveReference(sessionID: RaySessionID("panel-v2-abc-1"), sequence: RayMessageSequence(0)))
        XCTAssertNil(RayArchiveReference(modelReference: "panel-v2-abc-1"))
        XCTAssertNil(RayArchiveReference(modelReference: "panel-v2-abc-1:-1"))
        XCTAssertNil(RayArchiveReference(modelReference: "panel-v2-abc-1:1:2"))
        XCTAssertNil(RayArchiveReference(modelReference: "bad session:1"))
        XCTAssertNil(RayArchiveReference(modelReference: "bad/session:1"))
        XCTAssertNil(RayArchiveReference(modelReference: "panel:999999999999999999999"))
        let link = "[[ray:panel-v2-abc-1:7]]"
        let parsed = RGRayLinkParser.parseArchiveReference("panel-v2-abc-1:7")
        XCTAssertEqual(parsed?.link, link)
        let tokens = RGRayLinkParser.tokens(in: "a " + link + " b [[tg:1:0:2]] c", accountID: self.account)
        XCTAssertEqual(tokens.map(\.raw), ["a ", link, " b ", "[[tg:1:0:2]]", " c"])
        XCTAssertEqual(RGRayLinkParser.archiveReferences(in: "a " + link, accountID: self.account), [parsed!])
        XCTAssertTrue(RGRayLinkParser.archiveReferences(in: "[[ray:bad:-1]]", accountID: self.account).isEmpty)
    }
}
