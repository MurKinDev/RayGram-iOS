import Foundation
import RayContracts
import RayTools

struct RayApprovedAction: Sendable {
    let cardID: RayApprovalID
    let arguments: RayJSONValue
    let argumentsDigest: String
    let preview: RayToolPreview
    let targetBinding: String
    let binding: RayApprovalBinding
}

enum RayApprovalWaitOutcome: Sendable {
    case approved(RayApprovedAction)
    case denied(String)
    case expired(String)
    case withdrawn(String)
    case cancelled(String)
    case error(String)
}

private struct RayToolBatchItem {
    let call: RayToolCall
    var failure: RayToolResult?
    var preflight: RayToolPreflight?
    var approved: RayApprovedAction?
    var duplicateOf: Int?
}

/// Reference only complete results still visible in the model's current request.
/// No Telegram content is cached or replayed across permissions, turns or writes.
enum RayVisibleReads {
    static let names: Set<String> = [
        "tg_search", "tg_history", "tg_unread", "tg_message_context", "tg_read_messages",
        "tg_my_messages", "tg_list_chats", "tg_search_chats", "tg_chat_info", "tg_members"
    ]

    static func signatures(_ messages: [RayMessage], userSequence: RayMessageSequence) -> Set<String> {
        guard let start = messages.lastIndex(where: { $0.role == .user && $0.sequence == userSequence }) else { return [] }
        var calls: [RayToolCallID: RayToolCall] = [:]
        var visible = Set<String>()
        for message in messages.suffix(from: start) {
            for call in message.toolCalls {
                guard names.contains(call.name) else {
                    visible.removeAll()
                    calls.removeAll()
                    continue
                }
                calls[call.id] = call
            }
            for result in message.toolResults {
                guard let call = calls.removeValue(forKey: result.callID), call.name == result.name,
                      result.status == .ok, RayJSONValue.object(fromJSONString: result.output)?["ok"] == .bool(true) else { continue }
                visible.insert(RayDigest.toolSignature(name: call.name, arguments: call.arguments))
            }
        }
        return visible
    }

    static func reference(_ call: RayToolCall) -> RayToolResult {
        RayToolResult(callID: call.id, name: call.name, status: .ok,
            output: #"{"duplicate":true,"instruction":"Use the earlier result for these exact arguments. Answer now or use a new cursor or filter."}"#,
            durationMilliseconds: 0)
    }
}

/// The local agent loop of the slice. One model request at a time, explicit iterations,
/// bounded history, cancellation, one empty-response retry, no-progress guard, a per-turn tool
/// output budget and tool calls that stay paired with their results.
///
/// With `services == nil` the Alpha 0.1 behavior is preserved and Telegram/mutations stay off.
/// With services the runner prepares every prompt through `RayContextPreparing`, gates mutations
/// through durable approval cards and reserves effects in the durable journal before dispatch.
public final class RayAgentRunner: RayApprovalResponding, @unchecked Sendable {
    public struct Configuration: Sendable {
        public var media: RayMediaInput?
        public var branchUsage = RayUsage.zero
        public var maxIterations: Int
        public var historyCharacterBudget: Int
        public var emptyResponseRetries: Int
        public var toolOutputLimit: Int
        public var turnToolOutputBudget: Int
        public var approvalTimeout: TimeInterval
        public var maxToolArgumentCharacters: Int

        public init(maxIterations: Int = 20, historyCharacterBudget: Int = 60_000, emptyResponseRetries: Int = 1, toolOutputLimit: Int = 8_000, turnToolOutputBudget: Int = 80_000, approvalTimeout: TimeInterval = 600, maxToolArgumentCharacters: Int = 32_000) {
            self.maxIterations = maxIterations
            self.historyCharacterBudget = historyCharacterBudget
            self.emptyResponseRetries = emptyResponseRetries
            self.toolOutputLimit = toolOutputLimit
            self.turnToolOutputBudget = turnToolOutputBudget
            self.approvalTimeout = approvalTimeout
            self.maxToolArgumentCharacters = maxToolArgumentCharacters
        }

        public static let `default` = Configuration()
    }

    let requiredScope: RaySessionScope?
    let profile: RayProfile
    let provider: RayModelProvider
    let registry: RayToolRegistry
    let store: RayConversationStore
    let trusted: RayTrustedContext
    let configuration: Configuration
    let clock: RayClock
    let ids: RayIDGenerator
    let services: RayRunServices?
    let limits: RayToolLimits
    let approvalSerializer = RayApprovalSerializer()
    let approvalState = RayApprovalStateBox()

    public init(profile: RayProfile, provider: RayModelProvider, registry: RayToolRegistry, store: RayConversationStore, trusted: RayTrustedContext, configuration: Configuration = .default, clock: RayClock = RaySystemClock(), ids: RayIDGenerator = RayUUIDGenerator(), requiredScope: RaySessionScope? = nil, services: RayRunServices? = nil) {
        self.requiredScope = requiredScope
        self.profile = profile
        self.provider = provider
        self.registry = registry
        self.store = store
        self.trusted = trusted
        self.configuration = configuration
        self.clock = clock
        self.ids = ids
        self.services = services
        self.limits = RayToolLimits(
            maxArgumentCharacters: configuration.maxToolArgumentCharacters,
            defaultTimeoutMilliseconds: 10_000,
            maxTimeoutMilliseconds: 120_000
        )
    }

    deinit {
        self.approvalState.clear()
    }

    /// Starts a turn. The stream finishes with exactly one `.finished` event; cancellation finishes
    /// the stream without it and marks the turn cancelled.
    public func run(sessionID: RaySessionID, userText: String, operationID: RayOperationID) -> AsyncThrowingStream<RayRunEvent, Error> {
        return self.startRun(sessionID: sessionID, userText: userText, operationID: operationID).events
    }

    /// The caller can await the producer to finish persisting a cancelled turn before closing storage.
    public func startRun(sessionID: RaySessionID, userText: String, operationID: RayOperationID) -> (events: AsyncThrowingStream<RayRunEvent, Error>, producer: Task<Void, Never>) {
        let (events, continuation) = AsyncThrowingStream<RayRunEvent, Error>.makeStream()
        let runID = UUID()
        self.approvalState.beginRun(id: runID, continuation: continuation)
        let producer = Task {
            do {
                let result = try await self.perform(runID: runID, sessionID: sessionID, userText: userText, operationID: operationID, continuation: continuation)
                continuation.yield(.finished(result))
                continuation.finish()
            } catch is CancellationError {
                continuation.finish()
            } catch let failure as RayFailure {
                continuation.finish(throwing: failure)
            } catch {
                continuation.finish(throwing: RayFailure(reason: .invalidResponse, message: "the turn failed"))
            }
            self.approvalState.endRun(id: runID)
        }
        continuation.onTermination = { _ in producer.cancel() }
        return (events, producer)
    }

    // MARK: - Context helpers

    func makeToolContext(operationID: RayOperationID, sessionID: RaySessionID, turnID: RayTurnID, model: String, messageCount: Int, iteration: Int, approvedEffect: RayEffectKey?) -> RayToolExecutionContext {
        return RayToolExecutionContext(
            accountID: self.trusted.accountID,
            sessionID: sessionID,
            turnID: turnID,
            operationID: operationID,
            model: model,
            messageCount: messageCount,
            iteration: iteration,
            authorization: self.trusted.authorization,
            accessPolicy: self.trusted.accessPolicy,
            clientContext: self.services?.snapshot,
            approvedEffect: approvedEffect,
            now: self.clock.now,
            timeZone: TimeZone.current,
            locale: Locale.current
        )
    }

    func offeredTools() -> [RayToolDefinition] {
        let definitions = self.registry.definitions(for: self.trusted.authorization, toolsMode: self.profile.toolsMode)
        return RayToolPolicy.offeredDefinitions(
            definitions,
            authorization: self.trusted.authorization,
            accessPolicy: self.trusted.accessPolicy,
            servicesAvailable: self.services != nil
        )
    }

    func requireValid(_ services: RayRunServices) async throws {
        try Task.checkCancellation()
        let valid = await services.isValid()
        try Task.checkCancellation()
        guard valid else {
            throw RayFailure(reason: .cancelled, message: "the Ray context is no longer valid")
        }
    }

    // MARK: - Turn

    private func perform(runID: UUID, sessionID: RaySessionID, userText: String, operationID: RayOperationID, continuation: AsyncThrowingStream<RayRunEvent, Error>.Continuation) async throws -> RayTurnResult {
        try Task.checkCancellation()
        if let services = self.services {
            try await self.requireValid(services)
        }
        if let scope = self.requiredScope {
            guard let session = try await self.store.session(id: sessionID),
                  session.scope == scope, session.retention == self.trusted.retention else {
                throw RayFailure(reason: .configuration, message: "session does not belong to this profile")
            }
        }
        try Task.checkCancellation()
        if let services = self.services {
            try await self.requireValid(services)
        }
        let startedAt = self.clock.now
        let turnID = self.ids.turnID()
        var turn = RayTurn(id: turnID, sessionID: sessionID, status: .running, startedAt: startedAt, finishedAt: nil, failureCode: nil)
        try await self.store.createTurn(turn)

        var history: [RayMessage]
        var nextSequence: Int64
        if self.services != nil {
            let allMessages = try await self.store.messages(in: sessionID)
            nextSequence = (allMessages.map(\.sequence.value).max() ?? -1) + 1
            history = try await self.store.contextMessages(in: sessionID)
        } else {
            let existing = try await self.store.messages(in: sessionID)
            history = existing
            nextSequence = (existing.last?.sequence.value ?? -1) + 1
        }
        let userMessage = RayMessage.user(userText, sequence: RayMessageSequence(nextSequence), at: self.clock.now)
        nextSequence += 1
        try await self.store.appendMessage(userMessage, to: sessionID)
        history.append(userMessage)

        var usage = self.configuration.branchUsage
        var iterations = 0
        var emptyRetries = 0
        let emptyNudge = "[empty-response] Your previous reply was empty. Answer the user's request now."
        let guardTracker = RayLoopGuard()
        var toolOutputUsed = 0
        var partialText = ""
        var currentBatchCalls: [RayToolCall] = []
        var persistedToolResultIDs = Set<RayToolCallID>()
        var assistantRowPersisted = false

        do {
            while iterations < max(1, min(self.configuration.maxIterations, self.profile.maxIterations)) {
                try Task.checkCancellation()
                if let services = self.services {
                    try await self.requireValid(services)
                }
                continuation.yield(.iteration(iterations))
                partialText = ""
                assistantRowPersisted = false
                currentBatchCalls = []
                persistedToolResultIDs.removeAll()

                let offeredTools = self.offeredTools()
                let allowedToolNames = Set(offeredTools.map(\.name))

                var includedFacts: [RayMemoryItem] = []
                let requestMessages: [RayMessage]
                if let services = self.services {
                    let transferAllowed = self.trusted.accessPolicy.allowContextTransfer
                    let preparedHistory = transferAllowed ? history : RayToolHistorySanitizer.removingTelegramArtifacts(from: history)
                    let prepared = try await services.context.prepare(
                        history: preparedHistory,
                        tools: offeredTools,
                        profile: self.profile,
                        trusted: self.trusted,
                        snapshot: transferAllowed ? services.snapshot : nil,
                        sessionID: sessionID,
                        store: self.store,
                        provider: self.provider,
                        now: self.clock.now,
                        timeZone: TimeZone.current,
                        locale: Locale.current,
                        isValid: services.isValid
                    )
                    try Task.checkCancellation()
                    try await self.requireValid(services)
                    if let compaction = prepared.compaction {
                        continuation.yield(.compaction(compaction))
                        // The compaction transaction may have replaced old rows with a summary row:
                        // refresh the local history and the next sequence for following iterations.
                        let allMessages = try await self.store.messages(in: sessionID)
                        if let maxSequence = allMessages.map(\.sequence.value).max() {
                            nextSequence = max(nextSequence, maxSequence + 1)
                        }
                        history = try await self.store.contextMessages(in: sessionID)
                    }
                    includedFacts = prepared.includedFacts
                    var messages = prepared.messages
                    if !self.trusted.accessPolicy.allowContextTransfer {
                        messages = RayToolHistorySanitizer.removingTelegramArtifacts(from: messages)
                    }
                    if emptyRetries > 0, let index = messages.lastIndex(where: { $0.role == .user }) {
                        let original = messages[index]
                        let nudged = RayMessage(sequence: original.sequence, role: .user, blocks: [.text(original.text + "\n\n" + emptyNudge)], createdAt: original.createdAt)
                        messages[index] = nudged
                    }
                    if !messages.contains(where: { $0.role == .system }) {
                        let systemMessage = RayMessage(sequence: RayMessageSequence(-1), role: .system, blocks: [.text(self.profile.systemPrompt)], createdAt: startedAt)
                        messages.insert(systemMessage, at: 0)
                    }
                    requestMessages = messages
                } else {
                    let window = RayContextWindow.fit(history, characterBudget: self.configuration.historyCharacterBudget)
                    if window.messages.isEmpty && !history.isEmpty {
                        throw RayFailure(reason: .contextOverflow, message: "the request does not fit the context window")
                    }
                    var messages: [RayMessage] = []
                    messages.append(RayMessage(sequence: RayMessageSequence(-1), role: .system, blocks: [.text(self.profile.systemPrompt)], createdAt: startedAt))
                    if emptyRetries > 0, let lastUser = window.messages.last(where: { $0.role == .user }) {
                        for message in window.messages {
                            if message.sequence == lastUser.sequence {
                                messages.append(RayMessage(sequence: message.sequence, role: .user, blocks: [.text(message.text + "\n\n" + emptyNudge)], createdAt: message.createdAt))
                            } else {
                                messages.append(message)
                            }
                        }
                    } else {
                        messages.append(contentsOf: window.messages)
                    }
                    requestMessages = messages
                }

                var request = RayModelRequest(
                    messages: requestMessages,
                    tools: offeredTools,
                    temperature: self.profile.temperature,
                    maxOutputTokens: self.profile.maxOutputTokens,
                    stream: self.profile.streaming
                )

                var assistantText = ""
                var assistantReasoning = ""
                var toolCalls: [RayToolCall] = []
                var requestUsage: RayUsage?

                if let services = self.services {
                    request.validity = services.isValid
                    request.media = self.configuration.media
                    if let notify = services.memorySent, !includedFacts.isEmpty {
                        request.onHTTPResponse = { @Sendable [includedFacts] in notify(includedFacts) }
                        request.onTransportFailure = services.memoryUnconfirmed
                    }
                    try await self.requireValid(services)
                    try Task.checkCancellation()
                }
                let stream = self.provider.stream(request)
                for try await event in stream {
                    try Task.checkCancellation()
                    // A provider event confirms the request left preparation. Never record
                    // merely retrieved candidates, or a request that failed before any event.
                    if !includedFacts.isEmpty {
                        self.services?.memorySent?(includedFacts)
                        includedFacts.removeAll()
                    }
                    switch event {
                    case let .textDelta(delta):
                        assistantText += delta
                        partialText = assistantText
                        continuation.yield(.textDelta(delta))
                    case let .reasoningDelta(delta):
                        assistantReasoning += delta
                        continuation.yield(.reasoningDelta(delta))
                    case let .toolCalls(calls):
                        toolCalls.append(contentsOf: calls)
                    case let .usage(value):
                        requestUsage = value
                    case .finished:
                        break
                    }
                }
                // A cancel while the stream was finishing must not produce a successful turn.
                try Task.checkCancellation()
                if let services = self.services {
                    try await self.requireValid(services)
                }

                if let requestUsage {
                    usage.add(requestUsage)
                    continuation.yield(.usage(usage))
                }

                guard Set(toolCalls.map(\.id)).count == toolCalls.count else {
                    throw RayFailure(reason: .invalidResponse, message: "duplicate tool call id in batch")
                }
                if toolCalls.isEmpty {
                    let trimmed = assistantText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.isEmpty && emptyRetries < self.configuration.emptyResponseRetries {
                        // The empty retry does not consume an iteration: with maxIterations = 1 the
                        // model still gets its one nudge, as in v3.
                        emptyRetries += 1
                        continue
                    }
                    if trimmed.isEmpty {
                        throw RayFailure(reason: .invalidResponse, message: "the model returned an empty response")
                    }
                    if let services = self.services {
                        try await self.requireValid(services)
                    }
                    try Task.checkCancellation()
                    let assistant = RayMessage.assistant(text: trimmed, toolCalls: [], reasoning: assistantReasoning.isEmpty ? nil : assistantReasoning, sequence: RayMessageSequence(nextSequence), at: self.clock.now)
                    nextSequence += 1
                    try await self.store.appendMessage(assistant, to: sessionID)
                    history.append(assistant)
                    turn.status = .done
                    turn.finishedAt = self.clock.now
                    turn.stateVersion += 1
                    try await self.store.updateTurn(turn)
                    return RayTurnResult(turnID: turnID, sessionID: sessionID, text: trimmed, outcome: .done, iterations: iterations + 1, usage: usage, model: self.profile.model, startedAt: startedAt, finishedAt: self.clock.now)
                }

                // The assistant row with its calls is persisted before any handler runs.
                let assistant = RayMessage.assistant(text: assistantText, toolCalls: toolCalls, reasoning: assistantReasoning.isEmpty ? nil : assistantReasoning, sequence: RayMessageSequence(nextSequence), at: self.clock.now)
                nextSequence += 1
                try await self.store.appendMessage(assistant, to: sessionID)
                history.append(assistant)
                assistantRowPersisted = true
                currentBatchCalls = toolCalls

                if let services = self.services {
                    let outcome = try await self.runServiceBatch(
                        runID: runID,
                        visibleReads: RayVisibleReads.signatures(requestMessages, userSequence: userMessage.sequence),
                        sessionID: sessionID,
                        turnID: turnID,
                        operationID: operationID,
                        iteration: iterations,
                        toolCalls: toolCalls,
                        allowedToolNames: allowedToolNames,
                        services: services,
                        continuation: continuation,
                        turn: &turn,
                        history: &history,
                        nextSequence: &nextSequence,
                        toolOutputUsed: &toolOutputUsed,
                        guardTracker: guardTracker,
                        persistedToolResultIDs: &persistedToolResultIDs,
                        assistantText: assistantText,
                        usage: usage
                    )
                    if let failedResult = outcome {
                        return failedResult
                    }
                } else {
                    let failedResult = try await self.runLegacyBatch(
                        sessionID: sessionID,
                        turnID: turnID,
                        operationID: operationID,
                        iteration: iterations,
                        toolCalls: toolCalls,
                        allowedToolNames: allowedToolNames,
                        continuation: continuation,
                        turn: &turn,
                        history: &history,
                        nextSequence: &nextSequence,
                        toolOutputUsed: &toolOutputUsed,
                        guardTracker: guardTracker,
                        persistedToolResultIDs: &persistedToolResultIDs,
                        assistantText: assistantText,
                        usage: usage
                    )
                    if let failedResult = failedResult {
                        return failedResult
                    }
                }

                iterations += 1
                if toolOutputUsed >= self.configuration.turnToolOutputBudget {
                    throw RayFailure(reason: .budgetExhausted, message: "tool output budget exhausted")
                }
            }

            turn.status = .failed
            turn.failureCode = RayFailureReason.budgetExhausted.rawValue
            turn.finishedAt = self.clock.now
            turn.stateVersion += 1
            try await self.store.updateTurn(turn)
            return RayTurnResult(turnID: turnID, sessionID: sessionID, text: "", outcome: .failed(RayFailure(reason: .budgetExhausted, message: "the iteration budget is exhausted")), iterations: iterations, usage: usage, model: self.profile.model, startedAt: startedAt, finishedAt: self.clock.now)
        } catch is CancellationError {
            await self.closeOpenBatch(sessionID: sessionID, turnID: turnID, iteration: iterations, calls: currentBatchCalls, persistedIDs: persistedToolResultIDs, startingSequence: nextSequence, emitFinished: false, continuation: continuation)
            // The partial assistant text is saved once, and only when it is not already part of the
            // assistant row that carried the tool calls.
            if !partialText.isEmpty && !assistantRowPersisted {
                let assistant = RayMessage.assistant(text: partialText, toolCalls: [], reasoning: nil, sequence: RayMessageSequence(nextSequence), at: self.clock.now)
                try? await self.store.appendMessage(assistant, to: sessionID)
            }
            turn.status = .cancelled
            turn.finishedAt = self.clock.now
            turn.stateVersion += 1
            try? await self.store.updateTurn(turn)
            throw CancellationError()
        } catch let failure as RayFailure {
            await self.closeOpenBatch(sessionID: sessionID, turnID: turnID, iteration: iterations, calls: currentBatchCalls, persistedIDs: persistedToolResultIDs, startingSequence: nextSequence, emitFinished: false, continuation: continuation)
            if failure.reason == .cancelled {
                turn.status = .cancelled
            } else {
                turn.status = .failed
            }
            turn.failureCode = failure.reason.rawValue
            turn.finishedAt = self.clock.now
            turn.stateVersion += 1
            try? await self.store.updateTurn(turn)
            throw failure
        } catch let providerFailure as RayProviderFailure {
            await self.closeOpenBatch(sessionID: sessionID, turnID: turnID, iteration: iterations, calls: currentBatchCalls, persistedIDs: persistedToolResultIDs, startingSequence: nextSequence, emitFinished: false, continuation: continuation)
            turn.status = .failed
            turn.failureCode = RayFailureReason.provider.rawValue
            turn.finishedAt = self.clock.now
            turn.stateVersion += 1
            try? await self.store.updateTurn(turn)
            throw RayFailure(reason: self.map(providerFailure), message: providerFailure.localizedDescription)
        } catch {
            await self.closeOpenBatch(sessionID: sessionID, turnID: turnID, iteration: iterations, calls: currentBatchCalls, persistedIDs: persistedToolResultIDs, startingSequence: nextSequence, emitFinished: false, continuation: continuation)
            turn.status = .failed
            turn.failureCode = RayFailureReason.invalidResponse.rawValue
            turn.finishedAt = self.clock.now
            turn.stateVersion += 1
            try? await self.store.updateTurn(turn)
            throw RayFailure(reason: .invalidResponse, message: "the turn failed")
        }
    }

    // MARK: - Legacy (Alpha 0.1, services == nil)

    private func runLegacyBatch(
        sessionID: RaySessionID,
        turnID: RayTurnID,
        operationID: RayOperationID,
        iteration: Int,
        toolCalls: [RayToolCall],
        allowedToolNames: Set<String>,
        continuation: AsyncThrowingStream<RayRunEvent, Error>.Continuation,
        turn: inout RayTurn,
        history: inout [RayMessage],
        nextSequence: inout Int64,
        toolOutputUsed: inout Int,
        guardTracker: RayLoopGuard,
        persistedToolResultIDs: inout Set<RayToolCallID>,
        assistantText: String,
        usage: RayUsage
    ) async throws -> RayTurnResult? {
        for (index, call) in toolCalls.enumerated() {
            try Task.checkCancellation()
            continuation.yield(.toolStarted(call))

            var record = RayToolCallRecord(
                callID: call.id,
                sessionID: sessionID,
                turnID: turnID,
                iteration: iteration,
                name: call.name,
                argumentsDigest: RayDigest.sha256(call.arguments.encodedString()),
                status: .started,
                startedAt: self.clock.now,
                finishedAt: nil
            )
            // Accounting is not best-effort: a turn whose effects cannot be journaled stops.
            try await self.store.recordToolCall(record)

            var result: RayToolResult
            let remainingBudget = max(0, self.configuration.turnToolOutputBudget - toolOutputUsed)
            if self.registry.tool(named: call.name) == nil {
                result = RayToolResult(callID: call.id, name: call.name, status: .unavailable, output: "unknown tool", durationMilliseconds: 0)
            } else if !allowedToolNames.contains(call.name) {
                result = RayToolResult(callID: call.id, name: call.name, status: .denied, output: "tool is not allowed in this mode", durationMilliseconds: 0)
            } else if remainingBudget == 0 {
                result = RayToolResult(callID: call.id, name: call.name, status: .denied, output: "the turn tool-output budget is exhausted", durationMilliseconds: 0)
            } else {
                let context = self.makeToolContext(operationID: operationID, sessionID: sessionID, turnID: turnID, model: self.profile.model, messageCount: history.count, iteration: iteration, approvedEffect: nil)
                let limit = min(self.configuration.toolOutputLimit, remainingBudget)
                result = await self.registry.execute(call: call, context: context, outputLimit: limit)
            }
            let limit = max(0, min(self.configuration.toolOutputLimit, remainingBudget))
            result = self.truncate(result: result, limit: limit)
            toolOutputUsed += result.output.count

            record.status = result.status
            record.finishedAt = self.clock.now
            try await self.store.updateToolCall(record)

            let toolMessage = RayMessage.tool(result, sequence: RayMessageSequence(nextSequence), at: self.clock.now)
            nextSequence += 1
            try await self.store.appendMessage(toolMessage, to: sessionID)
            history.append(toolMessage)
            persistedToolResultIDs.insert(call.id)
            continuation.yield(.toolFinished(result))

            let signature = RayDigest.toolSignature(name: call.name, arguments: call.arguments)
            if guardTracker.observe(signature: signature, result: result.output, failed: result.isError) {
                let remainingCalls = Array(toolCalls.dropFirst(index + 1))
                let remainingIDs = Set(remainingCalls.map(\.id)).intersection(persistedToolResultIDs)
                await self.closeOpenBatch(sessionID: sessionID, turnID: turnID, iteration: iteration, calls: remainingCalls, persistedIDs: remainingIDs, startingSequence: nextSequence, emitFinished: false, continuation: continuation)
                turn.status = .failed
                turn.failureCode = RayFailureReason.loopGuard.rawValue
                turn.finishedAt = self.clock.now
                turn.stateVersion += 1
                try await self.store.updateTurn(turn)
                return RayTurnResult(turnID: turnID, sessionID: sessionID, text: assistantText, outcome: .failed(RayFailure(reason: .loopGuard, message: "the turn stopped because the same call produced no progress")), iterations: iteration + 1, usage: usage, model: self.profile.model, startedAt: turn.startedAt, finishedAt: self.clock.now)
            }

            try Task.checkCancellation()
        }
        return nil
    }

    // MARK: - Services batch (approval, journal, transfer rules)

    private func runServiceBatch(
        runID: UUID,
        visibleReads: Set<String>,
        sessionID: RaySessionID,
        turnID: RayTurnID,
        operationID: RayOperationID,
        iteration: Int,
        toolCalls: [RayToolCall],
        allowedToolNames: Set<String>,
        services: RayRunServices,
        continuation: AsyncThrowingStream<RayRunEvent, Error>.Continuation,
        turn: inout RayTurn,
        history: inout [RayMessage],
        nextSequence: inout Int64,
        toolOutputUsed: inout Int,
        guardTracker: RayLoopGuard,
        persistedToolResultIDs: inout Set<RayToolCallID>,
        assistantText: String,
        usage: RayUsage
    ) async throws -> RayTurnResult? {
        var items: [RayToolBatchItem] = []
        var signatureToIndex: [String: Int] = [:]

        // Phase 1: validate the whole batch and compute previews. No handler runs here.
        for call in toolCalls {
            continuation.yield(.toolStarted(call))
            var item = RayToolBatchItem(call: call, failure: nil, preflight: nil, approved: nil, duplicateOf: nil)
            if let tool = self.registry.tool(named: call.name) {
                if !allowedToolNames.contains(call.name) {
                    item.failure = RayToolResult(callID: call.id, name: call.name, status: .denied, output: "tool is not allowed in this mode", durationMilliseconds: 0)
                } else {
                    let context = self.makeToolContext(operationID: operationID, sessionID: sessionID, turnID: turnID, model: self.profile.model, messageCount: history.count, iteration: iteration, approvedEffect: nil)
                    let preflight = await RayToolValidator.preflight(
                        call: call,
                        tool: tool,
                        context: context,
                        accessPolicy: self.trusted.accessPolicy,
                        servicesAvailable: true,
                        limits: self.limits
                    )
                    try Task.checkCancellation()
                    try await self.requireValid(services)
                    if let failure = preflight.failure {
                        item.failure = RayToolResult(callID: call.id, name: call.name, status: failure.status, output: failure.message, durationMilliseconds: 0)
                    } else {
                        let signature = RayDigest.toolSignature(name: call.name, arguments: call.arguments)
                        if let primary = signatureToIndex[signature] {
                            item.duplicateOf = primary
                        } else {
                            signatureToIndex[signature] = items.count
                            if preflight.requiresApproval {
                                let key = RayToolJournalSupport.effectKey(
                                    operationID: operationID,
                                    definition: preflight.definition,
                                    targetBinding: preflight.targetBinding ?? "",
                                    argumentsDigest: preflight.argumentsDigest
                                )
                                do {
                                    if let existing = try await services.journal.effectJournalEntry(for: key) {
                                        item.failure = RayToolResult(
                                            callID: call.id,
                                            name: call.name,
                                            status: .denied,
                                            output: "this action was already attempted for the current operation (\(existing.status.rawValue))",
                                            durationMilliseconds: 0
                                        )
                                    } else {
                                        item.preflight = preflight
                                    }
                                } catch {
                                    item.failure = RayToolResult(
                                        callID: call.id,
                                        name: call.name,
                                        status: .error,
                                        output: "the effect journal is unavailable; the action was not started",
                                        durationMilliseconds: 0
                                    )
                                }
                            } else {
                                item.preflight = preflight
                            }
                        }
                    }
                }
            } else {
                item.failure = RayToolResult(callID: call.id, name: call.name, status: .unavailable, output: "unknown tool", durationMilliseconds: 0)
            }
            items.append(item)
        }

        // Phase 2: collect all approval decisions before any effect. A refusal blocks every
        // mutation of this batch.
        var waitingEntered = false
        // A rejected preflight must also veto sibling mutations before any card is shown.
        var batchDenied = items.contains { $0.failure != nil }
        do {
            for index in items.indices {
                guard items[index].failure == nil, items[index].duplicateOf == nil else { continue }
                guard let preflight = items[index].preflight, preflight.requiresApproval else { continue }
                if batchDenied {
                    items[index].failure = RayToolResult(callID: items[index].call.id, name: items[index].call.name, status: .denied, output: "the action was not executed because another action in this batch was denied", durationMilliseconds: 0)
                    continue
                }
                guard let tool = self.registry.tool(named: items[index].call.name) else {
                    items[index].failure = RayToolResult(callID: items[index].call.id, name: items[index].call.name, status: .unavailable, output: "unknown tool", durationMilliseconds: 0)
                    continue
                }
                if !waitingEntered {
                    turn.status = .waitingApproval
                    turn.stateVersion += 1
                    try await self.store.updateTurn(turn)
                    waitingEntered = true
                    continuation.yield(.activity(.waitingApproval))
                }
                let baseContext = self.makeToolContext(operationID: operationID, sessionID: sessionID, turnID: turnID, model: self.profile.model, messageCount: history.count, iteration: iteration, approvedEffect: nil)
                let outcome = try await self.beginAndWaitApproval(
                    runID: runID,
                    call: items[index].call,
                    preflight: preflight,
                    tool: tool,
                    baseContext: baseContext,
                    turn: turn,
                    sessionID: sessionID,
                    turnID: turnID,
                    operationID: operationID,
                    services: services,
                    trusted: self.trusted,
                    continuation: continuation
                )
                switch outcome {
                case let .approved(approved):
                    items[index].approved = approved
                case let .denied(message):
                    batchDenied = true
                    items[index].failure = RayToolResult(callID: items[index].call.id, name: items[index].call.name, status: .denied, output: message, durationMilliseconds: 0)
                case let .expired(message):
                    batchDenied = true
                    items[index].failure = RayToolResult(callID: items[index].call.id, name: items[index].call.name, status: .denied, output: message, durationMilliseconds: 0)
                case let .withdrawn(message):
                    batchDenied = true
                    items[index].failure = RayToolResult(callID: items[index].call.id, name: items[index].call.name, status: .denied, output: message, durationMilliseconds: 0)
                case let .cancelled(message):
                    batchDenied = true
                    items[index].failure = RayToolResult(callID: items[index].call.id, name: items[index].call.name, status: .denied, output: message, durationMilliseconds: 0)
                case let .error(message):
                    batchDenied = true
                    items[index].failure = RayToolResult(callID: items[index].call.id, name: items[index].call.name, status: .error, output: message, durationMilliseconds: 0)
                }
                if batchDenied {
                    for prior in items.indices where prior < index {
                        if items[prior].approved != nil {
                            items[prior].approved = nil
                            if items[prior].failure == nil {
                                items[prior].failure = RayToolResult(callID: items[prior].call.id, name: items[prior].call.name, status: .denied, output: "the action was not executed because another action in this batch was denied", durationMilliseconds: 0)
                            }
                        }
                    }
                }
            }
        } catch {
            if waitingEntered, turn.status == .waitingApproval {
                turn.status = .running
                turn.stateVersion += 1
                try? await self.store.updateTurn(turn)
            }
            throw error
        }
        if waitingEntered {
            turn.status = .running
            turn.stateVersion += 1
            try await self.store.updateTurn(turn)
        }
        if items.contains(where: { $0.approved != nil }) {
            continuation.yield(.activity(.executingAction))
        }

        // Phase 3: execute sequentially. Every call receives exactly one result with its original id.
        var batchResults: [RayToolResult?] = Array(repeating: nil, count: items.count)
        var journalFinalizeFailed = false
        var reusable = visibleReads

        for index in items.indices {
            let item = items[index]
            let call = item.call
            if !RayVisibleReads.names.contains(call.name) { reusable.removeAll() }
            try Task.checkCancellation()
            try await self.requireValid(services)

            let remainingBudget = max(0, self.configuration.turnToolOutputBudget - toolOutputUsed)
            let limit = max(0, min(self.configuration.toolOutputLimit, remainingBudget))
            var result: RayToolResult
            var effectiveCall = call
            var didFailJournal = false

            if let primaryIndex = item.duplicateOf, primaryIndex < index, let primary = batchResults[primaryIndex],
               primary.status == .ok, RayVisibleReads.names.contains(call.name) {
                result = RayVisibleReads.reference(call)
            } else if let primaryIndex = item.duplicateOf, primaryIndex < index, let primary = batchResults[primaryIndex] {
                result = RayToolResult(
                    callID: call.id,
                    name: call.name,
                    status: primary.status,
                    output: primary.output + "\n[duplicate batch call]",
                    durationMilliseconds: 0
                )
            } else if let failure = item.failure {
                result = failure
            } else if let preflight = item.preflight {
                if remainingBudget == 0 {
                    result = RayToolResult(callID: call.id, name: call.name, status: .denied, output: "the turn tool-output budget is exhausted", durationMilliseconds: 0)
                } else if !preflight.requiresApproval, preflight.definition.effectClass == .localRead,
                          reusable.contains(RayDigest.toolSignature(name: call.name, arguments: call.arguments)) {
                    result = RayVisibleReads.reference(call)
                } else if preflight.requiresApproval {
                    if let approved = item.approved {
                        effectiveCall = RayToolCall(id: call.id, name: call.name, arguments: approved.arguments)
                        let outcome = await self.executeApprovedMutation(
                            call: call,
                            preflight: preflight,
                            approved: approved,
                            operationID: operationID,
                            sessionID: sessionID,
                            turnID: turnID,
                            iteration: iteration,
                            historyCount: history.count,
                            limit: limit,
                            services: services
                        )
                        result = outcome.result
                        didFailJournal = outcome.journalFailed
                    } else {
                        result = RayToolResult(callID: call.id, name: call.name, status: .denied, output: "the action is not approved", durationMilliseconds: 0)
                    }
                } else {
                    let outcome = try await self.executeReadTool(
                        call: call,
                        preflight: preflight,
                        operationID: operationID,
                        sessionID: sessionID,
                        turnID: turnID,
                        iteration: iteration,
                        historyCount: history.count,
                        limit: limit,
                        services: services
                    )
                    result = outcome.result
                    didFailJournal = outcome.journalFailed
                }
            } else {
                result = RayToolResult(callID: call.id, name: call.name, status: .denied, output: "the tool call could not be prepared", durationMilliseconds: 0)
            }

            if didFailJournal {
                journalFinalizeFailed = true
            }

            result = self.truncate(result: result, limit: limit)
            toolOutputUsed += result.output.count
            batchResults[index] = result

            try await self.persistBatchResult(
                result: result,
                call: effectiveCall,
                sessionID: sessionID,
                turnID: turnID,
                iteration: iteration,
                history: &history,
                nextSequence: &nextSequence,
                persistedToolResultIDs: &persistedToolResultIDs,
                continuation: continuation
            )

            let signature = RayDigest.toolSignature(name: call.name, arguments: call.arguments)
            if guardTracker.observe(signature: signature, result: result.output, failed: result.isError) {
                let remainingCalls = Array(toolCalls.dropFirst(index + 1))
                let remainingIDs = Set(remainingCalls.map(\.id)).intersection(persistedToolResultIDs)
                await self.closeOpenBatch(sessionID: sessionID, turnID: turnID, iteration: iteration, calls: remainingCalls, persistedIDs: remainingIDs, startingSequence: nextSequence, emitFinished: false, continuation: continuation)
                turn.status = .failed
                turn.failureCode = RayFailureReason.loopGuard.rawValue
                turn.finishedAt = self.clock.now
                turn.stateVersion += 1
                try await self.store.updateTurn(turn)
                return RayTurnResult(turnID: turnID, sessionID: sessionID, text: assistantText, outcome: .failed(RayFailure(reason: .loopGuard, message: "the turn stopped because the same call produced no progress")), iterations: iteration + 1, usage: usage, model: self.profile.model, startedAt: turn.startedAt, finishedAt: self.clock.now)
            }

            if journalFinalizeFailed {
                throw RayFailure(reason: .storage, message: "the effect journal could not be updated")
            }
            try Task.checkCancellation()
        }
        return nil
    }

    private func executeApprovedMutation(
        call: RayToolCall,
        preflight: RayToolPreflight,
        approved: RayApprovedAction,
        operationID: RayOperationID,
        sessionID: RaySessionID,
        turnID: RayTurnID,
        iteration: Int,
        historyCount: Int,
        limit: Int,
        services: RayRunServices
    ) async -> (result: RayToolResult, journalFinalized: Bool, journalFailed: Bool) {
        let digest = (try? RayArgumentDigest.make(approved.arguments)) ?? ""
        guard !digest.isEmpty, digest == approved.argumentsDigest, digest == approved.binding.argumentsDigest, approved.targetBinding == approved.binding.targetBinding else {
            return (RayToolResult(callID: call.id, name: call.name, status: .denied, output: "the approved arguments no longer match the card", durationMilliseconds: 0), false, false)
        }
        let executionCall = RayToolCall(id: call.id, name: call.name, arguments: approved.arguments)
        let effectKey = RayToolJournalSupport.effectKey(
            operationID: operationID,
            definition: preflight.definition,
            targetBinding: approved.targetBinding,
            argumentsDigest: approved.argumentsDigest
        )
        let baseContext = self.makeToolContext(
            operationID: operationID,
            sessionID: sessionID,
            turnID: turnID,
            model: self.profile.model,
            messageCount: historyCount,
            iteration: iteration,
            approvedEffect: nil
        )
        if let validationFailure = self.registry.validateBaseCall(call: executionCall, context: baseContext) {
            return (validationFailure, false, false)
        }
        if Task.isCancelled {
            return (RayToolResult(callID: call.id, name: call.name, status: .denied, output: "the action was not executed because the turn was cancelled", durationMilliseconds: 0), false, false)
        }
        let validBeforeReserve = await services.isValid()
        if !validBeforeReserve || Task.isCancelled {
            return (RayToolResult(callID: call.id, name: call.name, status: .denied, output: "the action was not executed because the context is no longer valid", durationMilliseconds: 0), false, false)
        }
        var entry = RayToolJournalSupport.makeJournalEntry(
            callID: call.id,
            sessionID: sessionID,
            turnID: turnID,
            iteration: iteration,
            definition: preflight.definition,
            operationID: operationID,
            argumentsDigest: approved.argumentsDigest,
            effectKey: effectKey,
            status: .approved,
            receipt: nil,
            approvalID: approved.cardID,
            startedAt: self.clock.now,
            finishedAt: nil
        )
        var reserved = false
        do {
            reserved = try await services.journal.reserveEffect(entry)
        } catch {
            return (RayToolResult(callID: call.id, name: call.name, status: .error, output: "the effect journal is unavailable; the action was not executed", durationMilliseconds: 0), false, false)
        }
        if !reserved {
            return (RayToolResult(callID: call.id, name: call.name, status: .denied, output: "the action was not executed: this effect was already claimed", durationMilliseconds: 0), false, false)
        }
        if Task.isCancelled {
            entry.status = .blocked
            entry.receipt = .failedNoEffect
            entry.finishedAt = self.clock.now
            try? await services.journal.saveToolJournalEntry(entry)
            return (RayToolResult(callID: call.id, name: call.name, status: .denied, output: "the action was not executed because the turn was cancelled", durationMilliseconds: 0), true, false)
        }
        let validAfterReserve = await services.isValid()
        if !validAfterReserve || Task.isCancelled {
            entry.status = .blocked
            entry.receipt = .failedNoEffect
            entry.finishedAt = self.clock.now
            try? await services.journal.saveToolJournalEntry(entry)
            return (RayToolResult(callID: call.id, name: call.name, status: .denied, output: "the action was not executed because the context is no longer valid", durationMilliseconds: 0), true, false)
        }
        // The approved context is created only after the journal claim exists, so no handler can
        // observe the approved key before the effect has been reserved.
        let executionContext = self.makeToolContext(
            operationID: operationID,
            sessionID: sessionID,
            turnID: turnID,
            model: self.profile.model,
            messageCount: historyCount,
            iteration: iteration,
            approvedEffect: effectKey
        )
        let outcome = await self.registry.execute(call: executionCall, context: executionContext, outputLimit: limit)
        entry.status = RayToolJournalSupport.journalStatus(for: outcome.status)
        entry.receipt = RayToolJournalSupport.receipt(for: outcome.status, effectClass: preflight.definition.effectClass, executed: true, output: outcome.output) ?? .uncertain
        entry.finishedAt = self.clock.now
        do {
            try await services.journal.saveToolJournalEntry(entry)
            return (outcome, true, false)
        } catch {
            return (outcome, true, true)
        }
    }

    private func executeReadTool(
        call: RayToolCall,
        preflight: RayToolPreflight,
        operationID: RayOperationID,
        sessionID: RaySessionID,
        turnID: RayTurnID,
        iteration: Int,
        historyCount: Int,
        limit: Int,
        services: RayRunServices
    ) async throws -> (result: RayToolResult, journalFinalized: Bool, journalFailed: Bool) {
        let context = self.makeToolContext(
            operationID: operationID,
            sessionID: sessionID,
            turnID: turnID,
            model: self.profile.model,
            messageCount: historyCount,
            iteration: iteration,
            approvedEffect: nil
        )
        let startedAt = self.clock.now
        let startEntry = RayToolJournalSupport.makeJournalEntry(
            callID: call.id,
            sessionID: sessionID,
            turnID: turnID,
            iteration: iteration,
            definition: preflight.definition,
            operationID: operationID,
            argumentsDigest: preflight.argumentsDigest,
            effectKey: nil,
            status: .started,
            receipt: nil,
            approvalID: nil,
            startedAt: startedAt,
            finishedAt: nil
        )
        do {
            try await services.journal.saveToolJournalEntry(startEntry)
        } catch {
            return (RayToolResult(callID: call.id, name: call.name, status: .error, output: "the effect journal is unavailable; the tool was not executed", durationMilliseconds: 0), false, false)
        }
        do {
            try Task.checkCancellation()
            try await self.requireValid(services)
        } catch {
            var interrupted = startEntry
            interrupted.status = .interrupted
            interrupted.receipt = .failedNoEffect
            interrupted.finishedAt = self.clock.now
            try? await services.journal.saveToolJournalEntry(interrupted)
            throw error
        }
        let outcome = await self.registry.execute(call: call, context: context, outputLimit: limit)
        var entry = startEntry
        entry.status = RayToolJournalSupport.journalStatus(for: outcome.status)
        entry.receipt = RayToolJournalSupport.receipt(for: outcome.status, effectClass: preflight.definition.effectClass, executed: true, output: outcome.output)
        entry.finishedAt = self.clock.now
        do {
            try await services.journal.saveToolJournalEntry(entry)
            return (outcome, true, false)
        } catch {
            return (outcome, true, true)
        }
    }

    private func persistBatchResult(
        result: RayToolResult,
        call: RayToolCall,
        sessionID: RaySessionID,
        turnID: RayTurnID,
        iteration: Int,
        history: inout [RayMessage],
        nextSequence: inout Int64,
        persistedToolResultIDs: inout Set<RayToolCallID>,
        continuation: AsyncThrowingStream<RayRunEvent, Error>.Continuation
    ) async throws {
        let record = RayToolCallRecord(
            callID: call.id,
            sessionID: sessionID,
            turnID: turnID,
            iteration: iteration,
            name: call.name,
            argumentsDigest: RayDigest.sha256(call.arguments.encodedString()),
            status: result.status,
            startedAt: self.clock.now,
            finishedAt: self.clock.now
        )
        try await self.store.recordToolCall(record)
        try await self.store.updateToolCall(record)
        let toolMessage = RayMessage.tool(result, sequence: RayMessageSequence(nextSequence), at: self.clock.now)
        nextSequence += 1
        try await self.store.appendMessage(toolMessage, to: sessionID)
        history.append(toolMessage)
        persistedToolResultIDs.insert(call.id)
        continuation.yield(.toolFinished(result))
    }

    private func truncate(result: RayToolResult, limit: Int) -> RayToolResult {
        if result.output.count > limit {
            return RayToolResult(callID: result.callID, name: result.name, status: result.status, output: String(result.output.prefix(limit)), durationMilliseconds: result.durationMilliseconds)
        }
        return result
    }

    private func closeOpenBatch(
        sessionID: RaySessionID,
        turnID: RayTurnID,
        iteration: Int,
        calls: [RayToolCall],
        persistedIDs: Set<RayToolCallID>,
        startingSequence: Int64,
        emitFinished: Bool,
        continuation: AsyncThrowingStream<RayRunEvent, Error>.Continuation
    ) async {
        var sequence = startingSequence
        for call in calls where !persistedIDs.contains(call.id) {
            let result = RayToolResult(callID: call.id, name: call.name, status: .interrupted, output: "[cancelled]", durationMilliseconds: 0)
            let record = RayToolCallRecord(
                callID: call.id,
                sessionID: sessionID,
                turnID: turnID,
                iteration: iteration,
                name: call.name,
                argumentsDigest: RayDigest.sha256(call.arguments.encodedString()),
                status: .interrupted,
                startedAt: self.clock.now,
                finishedAt: self.clock.now
            )
            try? await self.store.recordToolCall(record)
            let toolMessage = RayMessage.tool(result, sequence: RayMessageSequence(sequence), at: self.clock.now)
            sequence += 1
            try? await self.store.appendMessage(toolMessage, to: sessionID)
            if emitFinished {
                continuation.yield(.toolFinished(result))
            }
        }
    }

    private func map(_ failure: RayProviderFailure) -> RayFailureReason {
        switch failure.kind {
        case .unauthorized, .forbidden: return .unauthorized
        case .rateLimited: return .rateLimited
        case .modelUnavailable: return .modelUnavailable
        case .timeout: return .timeout
        case .invalidResponse, .incompleteToolArguments: return .invalidResponse
        case .proxyRequired, .transport: return .provider
        case .cancelled: return .cancelled
        case .unsupported: return .configuration
        case .server: return .provider
        }
    }
}
