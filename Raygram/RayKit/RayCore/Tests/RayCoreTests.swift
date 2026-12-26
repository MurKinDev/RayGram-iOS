import XCTest
import RayContracts
import RayTestSupport

final class RayCoreTests: XCTestCase {
    // MARK: - Calculator

    func testCalculatorPrecedenceAndParentheses() {
        XCTAssertEqual(try? RayCalculator.evaluate("2 + 3 * 4").get(), 14)
        XCTAssertEqual(try? RayCalculator.evaluate("(2 + 3) * 4").get(), 20)
        XCTAssertEqual(try? RayCalculator.evaluate("-5 + 2").get(), -3)
        XCTAssertEqual(try? RayCalculator.evaluate("7 / 2").get(), 3.5)
    }

    func testCalculatorRejectsDivisionByZeroAndInvalidInput() {
        XCTAssertThrowsError(try RayCalculator.evaluate("1 / 0").get()) { error in
            XCTAssertEqual(error as? RayCalculatorError, .divisionByZero)
        }
        XCTAssertThrowsError(try RayCalculator.evaluate("2 +").get())
        XCTAssertThrowsError(try RayCalculator.evaluate("abc").get())
        XCTAssertThrowsError(try RayCalculator.evaluate("").get())
    }

    // MARK: - Guard

    func testVisibleReadsRequireCurrentTurnCompleteResultAndNoInterveningWrite() {
        let user = RayMessage.user("digest", sequence: RayMessageSequence(1), at: Date())
        let call = RayToolCall(id: RayToolCallID("read"), name: "tg_unread", arguments: .object([:]))
        let assistant = RayMessage.assistant(text: "", toolCalls: [call], reasoning: nil, sequence: RayMessageSequence(2), at: Date())
        func result(_ output: String) -> RayMessage {
            RayMessage.tool(RayToolResult(callID: call.id, name: call.name, status: .ok, output: output, durationMilliseconds: 1),
                            sequence: RayMessageSequence(3), at: Date())
        }
        let messages = [user, assistant, result(#"{"ok":true,"messages":[]}"#)]
        let reads = RayVisibleReads.signatures(messages, userSequence: user.sequence)
        XCTAssertTrue(reads.contains(RayDigest.toolSignature(name: call.name, arguments: call.arguments)))
        XCTAssertFalse(reads.contains(RayDigest.toolSignature(name: call.name, arguments: .object(["chat_offset": .int(1)]))))
        XCTAssertTrue(RayVisibleReads.signatures(messages, userSequence: RayMessageSequence(4)).isEmpty)
        XCTAssertTrue(RayVisibleReads.signatures([user, assistant, result("[omitted]")], userSequence: user.sequence).isEmpty)
        let write = RayToolCall(id: RayToolCallID("send"), name: "tg_send", arguments: .object([:]))
        let mutation = RayMessage.assistant(text: "", toolCalls: [write], reasoning: nil, sequence: RayMessageSequence(4), at: Date())
        XCTAssertTrue(RayVisibleReads.signatures(messages + [mutation], userSequence: user.sequence).isEmpty)
    }

    func testGuardStopsAfterThreeIdenticalObservations() {
        let guardTracker = RayLoopGuard()
        XCTAssertFalse(guardTracker.observe(signature: "s", result: "r", failed: false))
        XCTAssertFalse(guardTracker.observe(signature: "s", result: "r", failed: false))
        XCTAssertTrue(guardTracker.observe(signature: "s", result: "r", failed: false))
    }

    func testGuardTreatsChangedResultAsProgress() {
        let guardTracker = RayLoopGuard()
        XCTAssertFalse(guardTracker.observe(signature: "s", result: "one", failed: false))
        XCTAssertFalse(guardTracker.observe(signature: "s", result: "two", failed: false))
        XCTAssertFalse(guardTracker.observe(signature: "s", result: "three", failed: false))
    }

    // MARK: - Context window

    func testContextWindowNeverLeavesAnOrphanToolResult() {
        let user = RayMessage.user("question", sequence: RayMessageSequence(0), at: Date())
        let call = RayToolCall(id: RayToolCallID("c1"), name: "calculate", arguments: .object(["expression": .string("1+1")]))
        let assistant = RayMessage.assistant(text: "", toolCalls: [call], reasoning: nil, sequence: RayMessageSequence(1), at: Date())
        let result = RayToolResult(callID: call.id, name: call.name, status: .ok, output: "2", durationMilliseconds: 1)
        let tool = RayMessage.tool(result, sequence: RayMessageSequence(2), at: Date())

        let fitted = RayContextWindow.fit([user, assistant, tool], characterBudget: 1_000)
        XCTAssertEqual(fitted.messages.count, 3)

        // A budget that fits only the newest tool result drops it: its assistant call was cut.
        let tiny = RayContextWindow.fit([user, assistant, tool], characterBudget: 20)
        XCTAssertTrue(tiny.messages.isEmpty)
        for message in tiny.messages where message.role == .tool {
            XCTAssertNotNil(message.toolCallID)
            XCTFail("an orphan tool result survived")
        }
    }

    // MARK: - Runner

    func testRunnerExecutesTwoToolsAndFinishes() async throws {
        let provider = RayFakeProvider(turns: [
            .init(toolCalls: [RayToolCall(id: RayToolCallID("call-1"), name: "get_current_time", arguments: .object([:]))]),
            .init(toolCalls: [RayToolCall(id: RayToolCallID("call-2"), name: "calculate", arguments: .object(["expression": .string("95 + 5")]))]),
            .init(text: "Готово: 100 минут.")
        ])
        let store = RayMemoryConversationStore()
        let sessionID = RaySessionID("s-1")
        try await store.createSession(RaySession(id: sessionID, title: "t", createdAt: Date(), updatedAt: Date(), retention: .ephemeral, messageCount: 0))
        let runner = self.makeRunner(provider: provider, store: store)

        var started: [String] = []
        var finished: [RayToolResult] = []
        var final: RayTurnResult?
        for try await event in runner.run(sessionID: sessionID, userText: "time + 95", operationID: RayOperationID("op-1")) {
            switch event {
            case let .toolStarted(call): started.append(call.name)
            case let .toolFinished(result): finished.append(result)
            case let .finished(result): final = result
            default: break
            }
        }
        XCTAssertEqual(started, ["get_current_time", "calculate"])
        XCTAssertEqual(finished.map(\.status), [.ok, .ok])
        XCTAssertEqual(final?.outcome, .done)
        XCTAssertEqual(provider.requests.count, 3)
        let messages = try await store.messages(in: sessionID)
        XCTAssertEqual(messages.filter { $0.role == .tool }.count, 2)
        XCTAssertEqual(messages.filter { $0.role == .assistant }.count, 3)
        // Pairing: every tool result has its call.
        let callIDs = Set(messages.flatMap { $0.toolCalls.map(\.id) })
        for message in messages where message.role == .tool {
            XCTAssertTrue(callIDs.contains(message.toolCallID!))
        }
    }

    func testRunnerRejectsUnknownToolAndStillFinishes() async throws {
        let provider = RayFakeProvider(turns: [
            .init(toolCalls: [RayToolCall(id: RayToolCallID("call-x"), name: "drop_database", arguments: .object([:]))]),
            .init(text: "ok")
        ])
        let store = RayMemoryConversationStore()
        let sessionID = RaySessionID("s-2")
        try await store.createSession(RaySession(id: sessionID, title: "t", createdAt: Date(), updatedAt: Date(), retention: .ephemeral, messageCount: 0))
        let runner = self.makeRunner(provider: provider, store: store)

        var denied: RayToolResult?
        var final: RayTurnResult?
        for try await event in runner.run(sessionID: sessionID, userText: "drop", operationID: RayOperationID("op-2")) {
            switch event {
            case let .toolFinished(result): denied = result
            case let .finished(result): final = result
            default: break
            }
        }
        XCTAssertEqual(denied?.status, .unavailable)
        XCTAssertEqual(final?.outcome, .done)
    }

    func testRunnerStopsALoopAfterThreeIdenticalResults() async throws {
        let call = RayToolCall(id: RayToolCallID("same"), name: "calculate", arguments: .object(["expression": .string("1+1")]))
        let provider = RayFakeProvider(turns: [.init(toolCalls: [call])])
        let store = RayMemoryConversationStore()
        let sessionID = RaySessionID("s-3")
        try await store.createSession(RaySession(id: sessionID, title: "t", createdAt: Date(), updatedAt: Date(), retention: .ephemeral, messageCount: 0))
        let runner = self.makeRunner(provider: provider, store: store)

        var startedCount = 0
        var final: RayTurnResult?
        for try await event in runner.run(sessionID: sessionID, userText: "loop", operationID: RayOperationID("op-3")) {
            switch event {
            case .toolStarted: startedCount += 1
            case let .finished(result): final = result
            default: break
            }
        }
        XCTAssertEqual(startedCount, 3)
        XCTAssertEqual(provider.requests.count, 3)
        guard case let .failed(failure) = final?.outcome else {
            return XCTFail("expected a failed outcome")
        }
        XCTAssertEqual(failure.reason, .loopGuard)
    }

    func testRunnerRetriesAnEmptyResponseOnce() async throws {
        let provider = RayFakeProvider(turns: [.init(text: ""), .init(text: "finally")])
        let store = RayMemoryConversationStore()
        let sessionID = RaySessionID("s-4")
        try await store.createSession(RaySession(id: sessionID, title: "t", createdAt: Date(), updatedAt: Date(), retention: .ephemeral, messageCount: 0))
        let runner = self.makeRunner(provider: provider, store: store)

        var final: RayTurnResult?
        for try await event in runner.run(sessionID: sessionID, userText: "answer", operationID: RayOperationID("op-4")) {
            if case let .finished(result) = event { final = result }
        }
        XCTAssertEqual(final?.text, "finally")
        XCTAssertEqual(provider.requests.count, 2)
        let lastUser = provider.requests[1].messages.last(where: { $0.role == .user })
        XCTAssertTrue(lastUser?.text.contains("[empty-response]") ?? false)
    }

    func testSecondRunSeesThePersistedHistory() async throws {
        let provider = RayFakeProvider(turns: [.init(text: "first"), .init(text: "second")])
        let store = RayMemoryConversationStore()
        let sessionID = RaySessionID("s-5")
        try await store.createSession(RaySession(id: sessionID, title: "t", createdAt: Date(), updatedAt: Date(), retention: .persistent, messageCount: 0))
        let runner = self.makeRunner(provider: provider, store: store)

        for try await _ in runner.run(sessionID: sessionID, userText: "one", operationID: RayOperationID("op-5a")) {}
        for try await _ in runner.run(sessionID: sessionID, userText: "two", operationID: RayOperationID("op-5b")) {}
        XCTAssertEqual(provider.requests.count, 2)
        let second = provider.requests[1].messages
        XCTAssertTrue(second.contains(where: { $0.role == .assistant && $0.text == "first" }))
    }

    func testCancellationMarksTheTurnCancelled() async throws {
        let provider = RayHangingProvider()
        let store = RayRecordingConversationStore()
        let sessionID = RaySessionID("s-6")
        try await store.createSession(RaySession(id: sessionID, title: "t", createdAt: Date(), updatedAt: Date(), retention: .ephemeral, messageCount: 0))
        let runner = self.makeRunner(provider: provider, store: store)

        let task = Task { () -> Void in
            do {
                for try await _ in runner.run(sessionID: sessionID, userText: "hang", operationID: RayOperationID("op-6")) {}
            } catch {
            }
        }
        try await Task.sleep(nanoseconds: 80_000_000)
        task.cancel()
        _ = await task.result
        try await Task.sleep(nanoseconds: 80_000_000)
        let turns = await store.turns
        XCTAssertEqual(turns.last?.status, .cancelled)
    }

    func testSearchThenReadSyntheticScenario() async throws {
        let search = RaySyntheticSearchTool()
        let read = RaySyntheticReadTool()
        let provider = RayFakeProvider(turns: [
            .init(toolCalls: [RayToolCall(id: RayToolCallID("search-1"), name: "search_messages", arguments: .object(["query": .string("макет")]))]),
            .init(toolCalls: [RayToolCall(id: RayToolCallID("read-1"), name: "read_messages", arguments: .object(["ids": .array([.int(100), .int(101)])]))]),
            .init(text: "Договорённость: макет в пятницу (сообщение 100).")
        ])
        let store = RayMemoryConversationStore()
        let sessionID = RaySessionID("s-search")
        try await store.createSession(RaySession(id: sessionID, title: "t", createdAt: Date(), updatedAt: Date(), retention: .ephemeral, messageCount: 0))

        let profile = RayProfile(id: RayProfileID("p"), name: "p", baseURL: "https://host.example/v1", model: "model", streaming: true, toolsMode: .enabled, temperature: nil, maxOutputTokens: nil, systemPrompt: "system", maxIterations: 6)
        let registry = RayToolRegistry(tools: [search, read])
        let trusted = RayTrustedContext(accountID: RayAccountID("a"), audience: .ownerPrivate, retention: .ephemeral, origin: .owner, authorization: RayAuthorization(allowedToolNames: ["search_messages", "read_messages"], allowedOrigins: [.owner, .tool, .system], allowNetwork: false), baseURL: profile.baseURL, capabilityGeneration: 1)
        let runner = RayAgentRunner(profile: profile, provider: provider, registry: registry, store: store, trusted: trusted, configuration: RayAgentRunner.Configuration(maxIterations: 6))

        var toolNames: [String] = []
        var final: RayTurnResult?
        for try await event in runner.run(sessionID: sessionID, userText: "Что мы решили по макету?", operationID: RayOperationID("op-search")) {
            switch event {
            case let .toolStarted(call): toolNames.append(call.name)
            case let .finished(result): final = result
            default: break
            }
        }
        XCTAssertEqual(toolNames, ["search_messages", "read_messages"])
        XCTAssertEqual(provider.requests.count, 3)
        XCTAssertEqual(final?.outcome, .done)
        let messages = try await store.messages(in: sessionID)
        XCTAssertEqual(messages.filter { $0.role == .tool }.count, 2)
    }

    func testTurnAfterCancellationCanRunAgain() async throws {
        let store = RayMemoryConversationStore()
        let sessionID = RaySessionID("s-after-cancel")
        try await store.createSession(RaySession(id: sessionID, title: "t", createdAt: Date(), updatedAt: Date(), retention: .ephemeral, messageCount: 0))

        let hanging = RayHangingProvider()
        let first = self.makeRunner(provider: hanging, store: store)
        let task = Task { () -> Void in
            do {
                for try await _ in first.run(sessionID: sessionID, userText: "first", operationID: RayOperationID("op-a")) {}
            } catch {
            }
        }
        try await Task.sleep(nanoseconds: 60_000_000)
        task.cancel()
        _ = await task.result
        try await Task.sleep(nanoseconds: 60_000_000)

        let second = self.makeRunner(provider: RayFakeProvider(turns: [.init(text: "second works")]), store: store)
        var final: RayTurnResult?
        for try await event in second.run(sessionID: sessionID, userText: "second", operationID: RayOperationID("op-b")) {
            if case let .finished(result) = event { final = result }
        }
        XCTAssertEqual(final?.text, "second works")
        XCTAssertEqual(final?.outcome, .done)
    }

    func testWrongScopeStopsBeforeAppendingOrCallingProvider() async throws {
        let store = RayMemoryConversationStore()
        let provider = RayFakeProvider(turns: [.init(text: "unexpected")])
        let profile = self.makeProfile()
        let expected = RaySessionScope(profileID: profile.id, baseURL: profile.baseURL)
        let runner = RayAgentRunner(profile: profile, provider: provider, registry: RayToolRegistry(tools: []), store: store, trusted: self.makeTrusted(), requiredScope: expected)
        let cases: [(RayProfileID?, String?, RayRetention)] = [
            (profile.id, "https://other.example/v1", .ephemeral),
            (RayProfileID("other"), profile.baseURL, .ephemeral),
            (nil, nil, .ephemeral),
            (profile.id, profile.baseURL, .persistent)
        ]
        for (index, item) in cases.enumerated() {
            let id = RaySessionID(String(index))
            try await store.createSession(RaySession(id: id, title: "s", createdAt: Date(), updatedAt: Date(), retention: item.2, messageCount: 0, profileID: item.0, baseURL: item.1))
            try await store.appendMessage(.user("private", sequence: RayMessageSequence(0), at: Date()), to: id)
            do {
                for try await _ in runner.run(sessionID: id, userText: "next", operationID: RayOperationID("scope")) {}
                XCTFail("incompatible session accepted")
            } catch let error as RayFailure {
                XCTAssertEqual(error.reason, .configuration)
            }
            let count = try await store.messageCount(in: id)
            XCTAssertEqual(count, 1)
        }
        XCTAssertTrue(provider.requests.isEmpty)
    }

    func testEmptyResponseRetryDoesNotConsumeTheOnlyIteration() async throws {
        let provider = RayFakeProvider(turns: [.init(text: ""), .init(text: "after nudge")])
        let store = RayMemoryConversationStore()
        let sessionID = RaySessionID("s-empty-one")
        try await store.createSession(RaySession(id: sessionID, title: "t", createdAt: Date(), updatedAt: Date(), retention: .ephemeral, messageCount: 0))
        let profile = self.makeProfile(maxIterations: 1)
        let registry = RayToolRegistry(tools: RayBuiltinTools.all())
        let trusted = self.makeTrusted()
        let runner = RayAgentRunner(profile: profile, provider: provider, registry: registry, store: store, trusted: trusted, configuration: RayAgentRunner.Configuration(maxIterations: 1))
        var final: RayTurnResult?
        for try await event in runner.run(sessionID: sessionID, userText: "q", operationID: RayOperationID("op-empty")) {
            if case let .finished(result) = event { final = result }
        }
        XCTAssertEqual(final?.text, "after nudge")
        XCTAssertEqual(provider.requests.count, 2)
    }

    func testTextOnlyModeDeniesToolCallsWithoutRunningHandlers() async throws {
        let tool = RayCountingTool(name: "get_device_context")
        let call = RayToolCall(id: RayToolCallID("device"), name: "get_device_context", arguments: .object([:]))
        let provider = RayFakeProvider(turns: [.init(toolCalls: [call]), .init(text: "done")])
        let store = RayMemoryConversationStore()
        let sessionID = RaySessionID("s-text")
        try await store.createSession(RaySession(id: sessionID, title: "t", createdAt: Date(), updatedAt: Date(), retention: .ephemeral, messageCount: 0))
        let profile = self.makeProfile(toolsMode: .disabled)
        let registry = RayToolRegistry(tools: [tool])
        let trusted = self.makeTrusted()
        let runner = RayAgentRunner(profile: profile, provider: provider, registry: registry, store: store, trusted: trusted, configuration: RayAgentRunner.Configuration(maxIterations: 4))
        var denied: RayToolResult?
        for try await event in runner.run(sessionID: sessionID, userText: "device", operationID: RayOperationID("op-text")) {
            if case let .toolFinished(result) = event { denied = result }
        }
        XCTAssertEqual(denied?.status, .denied)
        XCTAssertEqual(tool.calls, 0)
        XCTAssertNil(provider.requests.first?.tools.first, "text-only mode must not offer tools")
    }

    func testPerResultOutputLimitIsApplied() async throws {
        let tool = RayCountingTool(name: "big", output: String(repeating: "x", count: 5_000))
        let call = RayToolCall(id: RayToolCallID("big-1"), name: "big", arguments: .object([:]))
        let provider = RayFakeProvider(turns: [.init(toolCalls: [call]), .init(text: "ok")])
        let store = RayMemoryConversationStore()
        let sessionID = RaySessionID("s-budget")
        try await store.createSession(RaySession(id: sessionID, title: "t", createdAt: Date(), updatedAt: Date(), retention: .ephemeral, messageCount: 0))
        let profile = self.makeProfile()
        let registry = RayToolRegistry(tools: [tool])
        let runner = RayAgentRunner(profile: profile, provider: provider, registry: registry, store: store, trusted: self.makeTrusted(extraTools: ["big"]), configuration: RayAgentRunner.Configuration(maxIterations: 4, toolOutputLimit: 100, turnToolOutputBudget: 1_000))
        var output = ""
        for try await event in runner.run(sessionID: sessionID, userText: "big", operationID: RayOperationID("op-budget")) {
            if case let .toolFinished(result) = event { output = result.output }
        }
        XCTAssertEqual(output.count, 100)
    }

    func testBatchCannotExceedCharacterBudgetOrStartAnotherRequest() async throws {
        let tool = RayCountingTool(name: "big", output: "абв")
        let calls = ["a", "b", "c"].map { RayToolCall(id: RayToolCallID($0), name: "big", arguments: .object([:])) }
        let provider = RayFakeProvider(turns: [.init(toolCalls: calls), .init(text: "unexpected")])
        let store = RayMemoryConversationStore()
        let id = RaySessionID("limited")
        try await store.createSession(RaySession(id: id, title: "s", createdAt: Date(), updatedAt: Date(), retention: .ephemeral, messageCount: 0))
        let runner = RayAgentRunner(profile: self.makeProfile(), provider: provider, registry: RayToolRegistry(tools: [tool]), store: store, trusted: self.makeTrusted(extraTools: ["big"]), configuration: RayAgentRunner.Configuration(turnToolOutputBudget: 5))
        var outputs: [String] = []
        do {
            for try await event in runner.run(sessionID: id, userText: "request", operationID: RayOperationID("budget")) {
                if case let .toolFinished(result) = event { outputs.append(result.output) }
            }
            XCTFail("budget should have stopped the turn")
        } catch let failure as RayFailure {
            XCTAssertEqual(failure.reason, .budgetExhausted)
        }
        XCTAssertEqual(outputs, ["абв", "аб", ""])
        XCTAssertEqual(tool.calls, 2)
        XCTAssertEqual(provider.requests.count, 1)
    }

    func testCancellationDuringToolBatchLeavesEveryCallPaired() async throws {
        let quick = RayToolCall(id: RayToolCallID("quick"), name: "calculate", arguments: .object(["expression": .string("1+1")]))
        let slow = RayToolCall(id: RayToolCallID("slow"), name: "slow_tool", arguments: .object([:]))
        let provider = RayFakeProvider(turns: [.init(toolCalls: [quick, slow])])
        let store = RayMemoryConversationStore()
        let sessionID = RaySessionID("s-cancel-batch")
        try await store.createSession(RaySession(id: sessionID, title: "t", createdAt: Date(), updatedAt: Date(), retention: .ephemeral, messageCount: 0))
        var tools: [RayTool] = RayBuiltinTools.all()
        tools.append(RaySlowTool())
        let registry = RayToolRegistry(tools: tools)
        let profile = self.makeProfile()
        let runner = RayAgentRunner(profile: profile, provider: provider, registry: registry, store: store, trusted: self.makeTrusted(extraTools: ["slow_tool"]), configuration: RayAgentRunner.Configuration(maxIterations: 4))
        let task = Task { () -> Void in
            do {
                for try await _ in runner.run(sessionID: sessionID, userText: "batch", operationID: RayOperationID("op-batch")) {}
            } catch {
            }
        }
        try await Task.sleep(nanoseconds: 80_000_000)
        task.cancel()
        _ = await task.result
        try await Task.sleep(nanoseconds: 80_000_000)

        let messages = try await store.messages(in: sessionID)
        let assistant = messages.last(where: { $0.role == .assistant && !$0.toolCalls.isEmpty })
        let callIDs = Set(assistant?.toolCalls.map(\.id) ?? [])
        let resultIDs = Set(messages.compactMap { $0.toolCallID })
        XCTAssertEqual(callIDs, resultIDs)
        XCTAssertFalse(callIDs.isEmpty)
    }

    // MARK: - Helpers

    private func makeProfile(maxIterations: Int = 6, toolsMode: RayToolsMode = .enabled) -> RayProfile {
        return RayProfile(
            id: RayProfileID("p"),
            name: "p",
            baseURL: "https://host.example/v1",
            model: "model",
            streaming: true,
            toolsMode: toolsMode,
            temperature: nil,
            maxOutputTokens: nil,
            systemPrompt: "system",
            maxIterations: maxIterations
        )
    }

    private func makeTrusted(extraTools: Set<String> = []) -> RayTrustedContext {
        return RayTrustedContext(
            accountID: RayAccountID("a"),
            audience: .ownerPrivate,
            retention: .ephemeral,
            origin: .owner,
            authorization: RayAuthorization(allowedToolNames: RayBuiltinTools.names.union(extraTools), allowedOrigins: [.owner, .tool, .system], allowNetwork: true),
            baseURL: "https://host.example/v1",
            capabilityGeneration: 1
        )
    }

    private func makeRunner(provider: RayModelProvider, store: RayConversationStore) -> RayAgentRunner {
        let profile = self.makeProfile()
        let registry = RayToolRegistry(tools: RayBuiltinTools.all())
        return RayAgentRunner(profile: profile, provider: provider, registry: registry, store: store, trusted: self.makeTrusted(), configuration: RayAgentRunner.Configuration(maxIterations: 6))
    }
}

private final class RayHangingProvider: RayModelProvider, @unchecked Sendable {
    let id = "hanging"
    let model = "hanging-model"
    let contextLength: Int? = nil
    let supportsTools = true

    func stream(_ request: RayModelRequest) -> AsyncThrowingStream<RayModelStreamEvent, Error> {
        return AsyncThrowingStream { continuation in
            let task = Task {
                continuation.yield(.textDelta("partial"))
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 5_000_000)
                }
                continuation.finish(throwing: CancellationError())
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}


private struct RaySyntheticSearchTool: RayTool {
    let definition = RayToolDefinition(
        name: "search_messages",
        description: "Search messages in the selected chat and topic.",
        parameters: RayToolSchema(parameters: [RayToolParameter(name: "query", type: .string, description: "query", required: true)]),
        access: .owner
    )

    func execute(arguments: RayJSONValue, context: RayToolExecutionContext) async -> RayToolResult {
        let output = RayJSONValue.object([
            "messages": .array([.int(100), .int(101)]),
            "complete": .bool(true)
        ]).encodedString()
        return RayToolResult(callID: RayToolCallID("search"), name: self.definition.name, status: .ok, output: output, durationMilliseconds: 1)
    }
}

private struct RaySyntheticReadTool: RayTool {
    let definition = RayToolDefinition(
        name: "read_messages",
        description: "Read messages by id from the selected chat.",
        parameters: RayToolSchema(parameters: [RayToolParameter(name: "ids", type: .array, description: "message ids", required: true)]),
        access: .owner
    )

    func execute(arguments: RayJSONValue, context: RayToolExecutionContext) async -> RayToolResult {
        let output = RayJSONValue.object([
            "messages": .array([
                .object(["id": .int(100), "author": .string("owner"), "text": .string("Сдаём макет в пятницу")]),
                .object(["id": .int(101), "author": .string("interlocutor"), "text": .string("Подтверждаю")])
            ])
        ]).encodedString()
        return RayToolResult(callID: RayToolCallID("read"), name: self.definition.name, status: .ok, output: output, durationMilliseconds: 1)
    }
}


final class RayCountingTool: RayTool, @unchecked Sendable {
    let definition: RayToolDefinition
    private let output: String
    private let lock = NSLock()
    private var _calls = 0

    var calls: Int {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self._calls
    }

    init(name: String, output: String = "ok") {
        self.definition = RayToolDefinition(name: name, description: name, parameters: RayToolSchema(parameters: []), access: .owner)
        self.output = output
    }

    private func recordCall() {
        self.lock.lock()
        self._calls += 1
        self.lock.unlock()
    }

    func execute(arguments: RayJSONValue, context: RayToolExecutionContext) async -> RayToolResult {
        self.recordCall()
        return RayToolResult(callID: RayToolCallID("counting"), name: self.definition.name, status: .ok, output: self.output, durationMilliseconds: 0)
    }
}

private struct RaySlowTool: RayTool {
    let definition = RayToolDefinition(name: "slow_tool", description: "slow", parameters: RayToolSchema(parameters: []), access: .owner)

    func execute(arguments: RayJSONValue, context: RayToolExecutionContext) async -> RayToolResult {
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return RayToolResult(callID: RayToolCallID("slow"), name: self.definition.name, status: .interrupted, output: "cancelled", durationMilliseconds: 0)
    }
}
