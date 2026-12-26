import Foundation
import RayContracts

/// Builds the provider-ready context window for one request.
///
/// The static L0/L1 prefix stays byte-stable while profile, permissions, tools and memory digest
/// do not change. L2 (client state), L3 (time) and L4 (relevant data and request) are attached only
/// to the wire copy of the current user message; the stored transcript remains raw.
public struct RayContextEngine: RayContextPreparing {
    private let memory: RayTurnMemory?
    private let skillsIndex: String?
    private let sources: String?

    public init(memory: RayTurnMemory? = nil, skillsIndex: String? = nil, sources: String? = nil) {
        self.memory = memory
        self.skillsIndex = memory == nil ? skillsIndex : nil
        self.sources = memory == nil ? sources : nil
    }

    public func prepare(
        history: [RayMessage],
        tools: [RayToolDefinition],
        profile: RayProfile,
        trusted: RayTrustedContext,
        snapshot: RayClientContextSnapshot?,
        sessionID: RaySessionID,
        store: RayConversationStore,
        provider: RayModelProvider,
        now: Date,
        timeZone: TimeZone,
        locale: Locale,
        isValid: @escaping RayValidityCheck
    ) async throws -> RayPreparedContext {
        try await Self.requireValidity(isValid)

        let configuration = RayPromptConfiguration(persona: profile.systemPrompt)
        let transferAllowed = trusted.accessPolicy.allowContextTransfer
        let toolsAllowedByProvider: Bool
        switch profile.toolsMode {
        case .disabled:
            toolsAllowedByProvider = false
        case .enabled:
            toolsAllowedByProvider = true
        case .auto:
            toolsAllowedByProvider = provider.supportsTools
        }
        let eligibleTools = toolsAllowedByProvider ? Self.eligibleTools(tools, trusted: trusted) : []
        let prefix = RayPromptBuilder.buildStaticPrefix(
            profile: profile,
            tools: eligibleTools,
            memoryDigest: "",
            audience: trusted.audience,
            configuration: configuration
        )
        let systemMessage = prefix.systemMessage
        let estimator = RayTokenEstimator()
        let fixedTokens = estimator.estimate(message: systemMessage)
            + estimator.estimate(tools: eligibleTools)
            + max(0, configuration.responseReserveTokens)
        let contextWindow = Self.contextWindow(
            provider: provider,
            configuration: configuration,
            accessPolicy: trusted.accessPolicy
        )
        guard contextWindow > 0, fixedTokens < contextWindow else {
            throw RayFailure(
                reason: .contextOverflow,
                message: "The instructions and tools do not fit into the model context window.",
                detail: "fixed=\(fixedTokens) limit=\(contextWindow)"
            )
        }

        var fullActiveWindow = history
        var rawWindow = Self.sanitizeHistory(history, transferAllowed: transferAllowed)
        guard let pendingUser = rawWindow.last(where: { $0.role == .user }) else {
            throw RayFailure(reason: .configuration, message: "The context history has no pending user message.")
        }
        let skillBlock = trusted.retention == .persistent && trusted.audience == .ownerPrivate &&
            trusted.origin == .owner && trusted.accessPolicy.allowStorage && transferAllowed ? self.skillsIndex : nil
        let excerpts = trusted.audience == .ownerPrivate && trusted.origin == .owner && transferAllowed ? self.sources : nil
        var wireWindow = Self.buildWireWindow(
            rawWindow,
            trusted: trusted,
            snapshot: snapshot,
            now: now,
            timeZone: timeZone,
            locale: locale, skillsIndex: skillBlock, sources: excerpts
        )

        // Fit history first. Optional facts must never cause a prune or enter the
        // summarizer, the archive, or the stored user message. This also covers CAS retries.
        func finish(_ window: [RayMessage], _ info: RayCompactionInfo?) -> RayPreparedContext {
            let plain = RayPreparedContext(messages: [systemMessage] + window, compaction: info)
            guard let memory = self.memory, memory.sessionID == sessionID, snapshot == nil,
                  RayTurnMemory.allowed(memory.access, sessionID, profile, trusted),
                  !eligibleTools.contains(where: { $0.name.hasPrefix("tg_") }),
                  let index = window.lastIndex(where: { $0.role == .user }),
                  window[index].sequence == pendingUser.sequence else { return plain }
            var items = memory.items
            while !items.isEmpty {
                let block = RayPromptBuilder.buildL4Relevant(memories: items, audience: trusted.audience, skillsIndex: nil, policy: .default)
                if !block.isEmpty {
                    var candidate = window
                    candidate[index] = Self.buildWireWindow(
                        [pendingUser], trusted: trusted, snapshot: nil, now: now,
                        timeZone: timeZone, locale: locale, memories: items
                    )[0]
                    if fixedTokens + estimator.estimate(messages: candidate) <= contextWindow {
                        return RayPreparedContext(messages: [systemMessage] + candidate, compaction: info, includedFacts: items)
                    }
                }
                items.removeLast()
            }
            return plain
        }

        let compressionConfig = RayCompressionConfig.default
        let maxAttempts = 3
        var attempt = 0

        while true {
            attempt += 1
            try await Self.requireValidity(isValid)

            let plan = RayCompressionEngine.plan(
                messages: wireWindow,
                fixedTokens: fixedTokens,
                contextWindow: contextWindow,
                estimator: estimator,
                config: compressionConfig
            )

            switch plan {
            case .none:
                let totalTokens = fixedTokens + estimator.estimate(messages: wireWindow)
                guard totalTokens <= contextWindow else {
                    throw RayFailure(
                        reason: .contextOverflow,
                        message: "The request does not fit into the model context window.",
                        detail: "estimated=\(totalTokens) limit=\(contextWindow)"
                    )
                }
                return finish(wireWindow, nil)

            case let .pruned(messages, prunedCount, tokensBefore, tokensAfter):
                try await Self.requireValidity(isValid)
                guard tokensAfter <= contextWindow else {
                    throw RayFailure(
                        reason: .contextOverflow,
                        message: "The required messages do not fit into the model context window.",
                        detail: "estimated=\(tokensAfter) limit=\(contextWindow)"
                    )
                }
                let info = RayCompactionInfo(
                    tokensBefore: tokensBefore,
                    tokensAfter: tokensAfter,
                    prunedCount: prunedCount,
                    compactedCount: 0,
                    usedFallback: false
                )
                return finish(messages, info)

            case let .compress(head, middle, tail, prunedMessages, prunedCount, tokensBefore):
                try await Self.requireValidity(isValid)

                let rawMiddle = Self.rawMessages(for: middle, rawWindow: rawWindow)
                let prunedHead = Self.prunedMessages(for: head, pruned: prunedMessages)
                let prunedTail = Self.prunedMessages(for: tail, pruned: prunedMessages)

                let summaryResult = try await Self.summarize(
                    middle: rawMiddle,
                    provider: provider,
                    profile: profile,
                    configuration: configuration,
                    config: compressionConfig,
                    isValid: isValid
                )
                try await Self.requireValidity(isValid)

                let fullActiveNext = Self.nextSequence(after: fullActiveWindow).value
                let rawNext = Self.nextSequence(after: rawWindow).value
                let summarySequence = RayMessageSequence(max(fullActiveNext, rawNext))
                let summaryMessage = RayCompressionEngine.makeSummaryMessage(
                    summary: summaryResult.text,
                    middle: rawMiddle,
                    sequence: summarySequence,
                    createdAt: now,
                    config: compressionConfig
                )
                var compactedWindow: [RayMessage] = []
                compactedWindow.append(contentsOf: prunedHead)
                compactedWindow.append(summaryMessage)
                compactedWindow.append(contentsOf: prunedTail)

                let tokensAfter = fixedTokens + estimator.estimate(messages: compactedWindow)
                guard tokensAfter <= contextWindow else {
                    throw RayFailure(
                        reason: .contextOverflow,
                        message: "The conversation still does not fit into the model context window after compression.",
                        detail: "estimated=\(tokensAfter) limit=\(contextWindow)"
                    )
                }

                let canPersist = trusted.accessPolicy.allowStorage && trusted.retention != .ephemeral
                if !canPersist {
                    let info = RayCompactionInfo(
                        tokensBefore: tokensBefore,
                        tokensAfter: tokensAfter,
                        prunedCount: prunedCount,
                        compactedCount: rawMiddle.count,
                        usedFallback: summaryResult.usedFallback
                    )
                    return finish(compactedWindow, info)
                }

                let canonicalArchive = Self.archiveSlice(
                    rawMiddle: rawMiddle,
                    fullActiveWindow: fullActiveWindow
                )
                let archiveMessages = canonicalArchive ?? rawMiddle
                guard let compactedThrough = archiveMessages.last?.sequence else {
                    throw RayFailure(reason: .contextOverflow, message: "The compression boundary is empty.")
                }
                let expectedActiveCount = canonicalArchive == nil ? rawWindow.count : fullActiveWindow.count
                let commit = RayCompactionCommit(
                    sessionID: sessionID,
                    expectedActiveCount: expectedActiveCount,
                    compactedThrough: compactedThrough,
                    archiveMessages: archiveMessages,
                    summaryMessage: summaryMessage,
                    summaryText: summaryResult.text
                )
                try await Self.requireValidity(isValid)
                let committed: Bool
                do {
                    committed = try await store.applyCompaction(commit)
                } catch {
                    throw Self.storageFailure(from: error, message: "The compacted context could not be saved.")
                }
                try await Self.requireValidity(isValid)

                if committed {
                    let info = RayCompactionInfo(
                        tokensBefore: tokensBefore,
                        tokensAfter: tokensAfter,
                        prunedCount: prunedCount,
                        compactedCount: rawMiddle.count,
                        usedFallback: summaryResult.usedFallback
                    )
                    return finish(compactedWindow, info)
                }

                guard attempt < maxAttempts else {
                    throw RayFailure(reason: .storage, message: "The context window kept changing while compaction was being saved.")
                }
                try await Self.requireValidity(isValid)
                let refreshed: [RayMessage]
                do {
                    refreshed = try await store.contextMessages(in: sessionID)
                } catch {
                    throw Self.storageFailure(from: error, message: "The context window could not be read after a compaction conflict.")
                }
                try await Self.requireValidity(isValid)
                fullActiveWindow = refreshed
                let merged = Self.mergePendingUser(into: refreshed, pending: pendingUser)
                rawWindow = Self.sanitizeHistory(merged, transferAllowed: transferAllowed)
                guard rawWindow.contains(where: { $0.role == .user }) else {
                    throw RayFailure(reason: .configuration, message: "The refreshed context history has no pending user message.")
                }
                wireWindow = Self.buildWireWindow(
                    rawWindow,
                    trusted: trusted,
                    snapshot: snapshot,
                    now: now,
                    timeZone: timeZone,
                    locale: locale, skillsIndex: skillBlock, sources: excerpts
                )
            }
        }
    }

    // MARK: - Policy and validation

    private static func requireValidity(_ isValid: @escaping RayValidityCheck) async throws {
        if Task.isCancelled {
            throw RayFailure(reason: .cancelled, message: "The Ray request was cancelled.")
        }
        let valid = await isValid()
        if Task.isCancelled {
            throw RayFailure(reason: .cancelled, message: "The Ray request was cancelled.")
        }
        guard valid else {
            throw RayFailure(reason: .cancelled, message: "The Ray context is no longer valid.")
        }
    }

    private static func eligibleTools(_ tools: [RayToolDefinition], trusted: RayTrustedContext) -> [RayToolDefinition] {
        let transferAllowed = trusted.accessPolicy.allowContextTransfer
        return tools.filter { tool in
            guard trusted.authorization.allows(tool: tool.name) else { return false }
            guard trusted.accessPolicy.allowsTool(tool.name) else { return false }
            if !trusted.accessPolicy.allowMutatingActions && tool.effectClass.isMutating {
                return false
            }
            if !transferAllowed && tool.name.hasPrefix("tg_") {
                return false
            }
            return true
        }.sorted { $0.name < $1.name }
    }

    private static func contextWindow(
        provider: RayModelProvider,
        configuration: RayPromptConfiguration,
        accessPolicy: RayAccessPolicy
    ) -> Int {
        var window: Int
        if let providerLength = provider.contextLength, providerLength > 0 {
            window = providerLength
        } else {
            window = max(1, configuration.defaultContextWindow)
        }
        if let policyCap = accessPolicy.maxContextWindow, policyCap > 0 {
            window = min(window, policyCap)
        }
        return window
    }

    // MARK: - History and snapshot

    private static func sanitizeHistory(_ history: [RayMessage], transferAllowed: Bool) -> [RayMessage] {
        var result: [RayMessage] = []
        result.reserveCapacity(history.count)

        for message in history {
            if message.role == .system {
                // System instructions are fixed by the prompt builder, never taken from history.
                continue
            }
            if !transferAllowed {
                if RayCompressionEngine.isSummaryMessage(message) {
                    // A summary may paraphrase Telegram data; do not send it while transfer is off.
                    continue
                }
                if message.role == .tool {
                    let filteredBlocks = message.blocks.filter { block in
                        switch block {
                        case let .toolResult(toolResult):
                            return !toolResult.name.hasPrefix("tg_")
                        case .text, .reasoning, .toolCall:
                            return true
                        }
                    }
                    if filteredBlocks.isEmpty {
                        continue
                    }
                    if filteredBlocks.count != message.blocks.count {
                        result.append(RayMessage(
                            sequence: message.sequence,
                            role: message.role,
                            blocks: filteredBlocks,
                            createdAt: message.createdAt
                        ))
                        continue
                    }
                }
                if message.role == .assistant {
                    let filteredBlocks = message.blocks.filter { block in
                        switch block {
                        case let .toolCall(call):
                            return !call.name.hasPrefix("tg_")
                        case let .toolResult(toolResult):
                            return !toolResult.name.hasPrefix("tg_")
                        case .text, .reasoning:
                            return true
                        }
                    }
                    if filteredBlocks.isEmpty {
                        continue
                    }
                    if filteredBlocks.count != message.blocks.count {
                        result.append(RayMessage(
                            sequence: message.sequence,
                            role: message.role,
                            blocks: filteredBlocks,
                            createdAt: message.createdAt
                        ))
                        continue
                    }
                }
            }
            result.append(message)
        }
        return result
    }

    private static func sanitizedSnapshot(
        _ snapshot: RayClientContextSnapshot?,
        trusted: RayTrustedContext
    ) -> RayClientContextSnapshot? {
        guard let snapshot else { return nil }
        guard trusted.accessPolicy.allowContextTransfer else { return nil }
        guard snapshot.accountID == trusted.accountID else { return nil }
        guard snapshot.capabilityGeneration == trusted.capabilityGeneration else { return nil }
        guard let chat = snapshot.currentChat else { return nil }
        guard chat.type != .unknown, chat.type != .secretChat else { return nil }
        guard !chat.protection.isRestrictedForRay else { return nil }
        guard trusted.accessPolicy.allowsChat(peerID: chat.peerID, isCurrent: true) else { return nil }

        // Metadata of other chats has unknown protection in this snapshot; deny it by default.
        let selected = snapshot.selectedMessages.filter { ref in
            return ref.accountID == trusted.accountID && ref.peerID == chat.peerID
        }
        return RayClientContextSnapshot(
            accountID: snapshot.accountID,
            capabilityGeneration: snapshot.capabilityGeneration,
            currentChat: chat,
            currentThreadID: snapshot.currentThreadID,
            selectedMessages: selected,
            draftDigest: snapshot.draftDigest,
            capturedAt: snapshot.capturedAt,
            accessRevision: snapshot.accessRevision
        )
    }

    private static func buildWireWindow(
        _ rawWindow: [RayMessage],
        trusted: RayTrustedContext,
        snapshot: RayClientContextSnapshot?,
        now: Date,
        timeZone: TimeZone,
        locale: Locale,
        memories: [RayMemoryItem] = [],
        skillsIndex: String? = nil,
        sources: String? = nil
    ) -> [RayMessage] {
        guard let pendingIndex = rawWindow.lastIndex(where: { $0.role == .user }) else {
            return rawWindow
        }
        let pending = rawWindow[pendingIndex]
        let validSnapshot = Self.sanitizedSnapshot(snapshot, trusted: trusted)
        let wireText = RayPromptBuilder.buildOpeningUserText(
            rawRequest: pending.text,
            snapshot: validSnapshot,
            audience: trusted.audience,
            retention: trusted.retention,
            accessPolicy: trusted.accessPolicy,
            memories: memories,
            skillsIndex: skillsIndex,
            now: now,
            timeZone: timeZone,
            locale: locale
        )
        var blocks: [RayContentBlock] = [.text((sources.map { $0 + "\n\n" } ?? "") + wireText)]
        for block in pending.blocks {
            if case .text = block {
                continue
            }
            blocks.append(block)
        }
        let wirePending = RayMessage(
            sequence: pending.sequence,
            role: pending.role,
            blocks: blocks,
            createdAt: pending.createdAt
        )
        var result = rawWindow
        result[pendingIndex] = wirePending
        return result
    }

    private static func mergePendingUser(into window: [RayMessage], pending: RayMessage) -> [RayMessage] {
        if window.contains(where: { $0.sequence == pending.sequence }) {
            return window
        }
        if let lastUser = window.last(where: { $0.role == .user }), lastUser.text == pending.text {
            return window
        }
        var result = window
        result.append(pending)
        return result
    }

    private static func rawMessages(for wireMessages: [RayMessage], rawWindow: [RayMessage]) -> [RayMessage] {
        var rawBySequence: [Int64: RayMessage] = [:]
        for message in rawWindow {
            rawBySequence[message.sequence.value] = message
        }
        return wireMessages.map { message in
            return rawBySequence[message.sequence.value] ?? message
        }
    }

    private static func prunedMessages(for base: [RayMessage], pruned: [RayMessage]) -> [RayMessage] {
        var prunedBySequence: [Int64: RayMessage] = [:]
        for message in pruned {
            prunedBySequence[message.sequence.value] = message
        }
        return base.map { message in
            return prunedBySequence[message.sequence.value] ?? message
        }
    }

    private static func nextSequence(after messages: [RayMessage]) -> RayMessageSequence {
        let maximum = messages.map { $0.sequence.value }.max() ?? -1
        return RayMessageSequence(maximum + 1)
    }

    /// Expands the sanitized middle range to the contiguous active store window so the storage CAS
    /// range and archived content match the canonical rows, including rows filtered from the model
    /// request (system, Telegram data with transfer disabled, or summaries).
    private static func archiveSlice(
        rawMiddle: [RayMessage],
        fullActiveWindow: [RayMessage]
    ) -> [RayMessage]? {
        guard let firstSequence = rawMiddle.first?.sequence,
              let lastSequence = rawMiddle.last?.sequence,
              let start = fullActiveWindow.firstIndex(where: { $0.sequence == firstSequence }),
              let end = fullActiveWindow.firstIndex(where: { $0.sequence == lastSequence }),
              start <= end else {
            return nil
        }
        return Array(fullActiveWindow[start ... end])
    }

    private static func storageFailure(from error: Error, message: String) -> RayFailure {
        if Task.isCancelled {
            return RayFailure(reason: .cancelled, message: "The Ray request was cancelled.")
        }
        if error is CancellationError {
            return RayFailure(reason: .cancelled, message: "The Ray request was cancelled.")
        }
        if let failure = error as? RayFailure, failure.reason == .cancelled {
            return failure
        }
        return RayFailure(reason: .storage, message: message)
    }

    // MARK: - Summarization

    private struct SummaryResult: Sendable {
        let text: String
        let usedFallback: Bool
    }

    private static func summarize(
        middle: [RayMessage],
        provider: RayModelProvider,
        profile: RayProfile,
        configuration: RayPromptConfiguration,
        config: RayCompressionConfig,
        isValid: @escaping RayValidityCheck
    ) async throws -> SummaryResult {
        let sanitizedPersona = RayPromptConfiguration.sanitizedPersona(profile.systemPrompt)
        let summarySystemPrompt = sanitizedPersona.isEmpty ? configuration.identity : sanitizedPersona
        var request = RayCompressionEngine.summaryRequest(
            middle: middle,
            config: config,
            systemPrompt: summarySystemPrompt
        )
        try await Self.requireValidity(isValid)

        request.validity = isValid
        var collected = ""
        let maxSummaryChars = max(256, config.maxSummaryOutputTokens * 4)
        do {
            let stream = provider.stream(request)
            for try await event in stream {
                try await Self.requireValidity(isValid)
                switch event {
                case let .textDelta(delta):
                    if collected.count < maxSummaryChars {
                        collected += delta
                        if collected.count > maxSummaryChars {
                            collected = String(collected.prefix(maxSummaryChars))
                        }
                    }
                case .reasoningDelta, .toolCalls, .usage, .finished:
                    break
                }
            }
        } catch is CancellationError {
            throw RayFailure(reason: .cancelled, message: "The Ray request was cancelled.")
        } catch {
            if Task.isCancelled {
                throw RayFailure(reason: .cancelled, message: "The Ray request was cancelled.")
            }
            if let providerFailure = error as? RayProviderFailure, providerFailure.kind == .cancelled {
                throw RayFailure(reason: .cancelled, message: "The Ray request was cancelled.")
            }
            if let failure = error as? RayFailure, failure.reason == .cancelled {
                throw failure
            }
            if Task.isCancelled {
                throw RayFailure(reason: .cancelled, message: "The Ray request was cancelled.")
            }
            let stillValid = await isValid()
            if Task.isCancelled {
                throw RayFailure(reason: .cancelled, message: "The Ray request was cancelled.")
            }
            guard stillValid else {
                throw RayFailure(reason: .cancelled, message: "The Ray context is no longer valid.")
            }
            let fallback = RayCompressionEngine.deterministicSummary(middle: middle, config: config)
            return SummaryResult(text: Self.cappedSummary(fallback, limit: maxSummaryChars), usedFallback: true)
        }

        try await Self.requireValidity(isValid)
        let trimmed = collected.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return SummaryResult(text: Self.cappedSummary(trimmed, limit: maxSummaryChars), usedFallback: false)
        }
        let fallback = RayCompressionEngine.deterministicSummary(middle: middle, config: config)
        return SummaryResult(text: Self.cappedSummary(fallback, limit: maxSummaryChars), usedFallback: true)
    }

    private static func cappedSummary(_ summary: String, limit: Int) -> String {
        let trimmed = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > limit else { return trimmed }
        return String(trimmed.prefix(limit)) + "\n[summary truncated]"
    }
}
