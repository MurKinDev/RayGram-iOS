import Foundation
import CryptoKit
import RayContracts

public struct RayCompressionConfig: Codable, Equatable, Sendable {
    /// Start pruning large tool results above this share of the context window.
    public var pruneRatio: Double
    /// Compress (summarize) above this share of the context window.
    public var thresholdRatio: Double
    public var protectFirst: Int
    public var protectLast: Int
    public var minPruneChars: Int
    public var maxSummaryInputChars: Int
    public var maxVerbatimUserChars: Int
    public var maxSummaryOutputTokens: Int
    public var tailBudgetRatio: Double

    public init(pruneRatio: Double = 0.55, thresholdRatio: Double = 0.75, protectFirst: Int = 3, protectLast: Int = 16, minPruneChars: Int = 200, maxSummaryInputChars: Int = 160_000, maxVerbatimUserChars: Int = 12_000, maxSummaryOutputTokens: Int = 1_024, tailBudgetRatio: Double = 0.8) {
        self.pruneRatio = pruneRatio
        self.thresholdRatio = thresholdRatio
        self.protectFirst = protectFirst
        self.protectLast = protectLast
        self.minPruneChars = minPruneChars
        self.maxSummaryInputChars = maxSummaryInputChars
        self.maxVerbatimUserChars = maxVerbatimUserChars
        self.maxSummaryOutputTokens = maxSummaryOutputTokens
        self.tailBudgetRatio = tailBudgetRatio
    }

    public static let `default` = RayCompressionConfig()
}

public enum RayCompressionPlan: Equatable, Sendable {
    case none
    /// Large results are shortened for the request; history itself is unchanged.
    case pruned(messages: [RayMessage], prunedCount: Int, tokensBefore: Int, tokensAfter: Int)
    /// Old middle part must be summarized and archived; the tail and head stay verbatim.
    case compress(head: [RayMessage], middle: [RayMessage], tail: [RayMessage], prunedMessages: [RayMessage], prunedCount: Int, tokensBefore: Int)
}

public struct RayPruneResult: Equatable, Sendable {
    public let messages: [RayMessage]
    public let prunedCount: Int
}

public enum RayCompressionEngine {
    public static let summaryPrefix = "[conversation summary — earlier turns, compressed]"
    public static let summaryEnd = "[end of summary]"
    public static let duplicateToolOutput = "[tool] duplicate output omitted"
    public static let recoveryFooter = "The earlier turns were compressed. The full archive of this session stays searchable locally; the active window continues with the messages below."

    // MARK: - Pruning

    /// Shortens large tool outputs outside the protected head/tail windows and drops repeated
    /// byte-identical tool outputs. Tool calls and results stay paired: messages are never removed,
    /// only their bulky content is replaced.
    public static func prune(_ messages: [RayMessage], config: RayCompressionConfig = .default) -> RayPruneResult {
        guard !messages.isEmpty else {
            return RayPruneResult(messages: [], prunedCount: 0)
        }
        let count = messages.count
        let protectBefore = min(max(0, config.protectFirst), count)
        let protectAfter = min(max(0, config.protectLast), count)

        var seenToolOutputs = Set<String>()
        var result: [RayMessage] = []
        result.reserveCapacity(count)
        var prunedCount = 0

        for index in 0 ..< count {
            let message = messages[index]
            let inProtectedWindow = index < protectBefore || index >= count - protectAfter
            guard message.role == .tool else {
                result.append(message)
                continue
            }
            var blocks: [RayContentBlock] = []
            for block in message.blocks {
                guard case let .toolResult(toolResult) = block else {
                    blocks.append(block)
                    continue
                }
                let output = toolResult.output
                let digest = RayCompressionDigest.sha256(output)
                if !output.isEmpty, seenToolOutputs.contains(digest) {
                    if !inProtectedWindow {
                        let replaced = RayToolResult(callID: toolResult.callID, name: toolResult.name, status: toolResult.status, output: duplicateToolOutput, durationMilliseconds: toolResult.durationMilliseconds)
                        blocks.append(.toolResult(replaced))
                        prunedCount += 1
                    } else {
                        blocks.append(block)
                    }
                    continue
                }
                seenToolOutputs.insert(digest)
                if !inProtectedWindow, output.count >= config.minPruneChars {
                    let placeholder = "[tool:\(toolResult.name)] output omitted (\(output.count) chars)"
                    let replaced = RayToolResult(callID: toolResult.callID, name: toolResult.name, status: toolResult.status, output: placeholder, durationMilliseconds: toolResult.durationMilliseconds)
                    blocks.append(.toolResult(replaced))
                    prunedCount += 1
                } else {
                    blocks.append(block)
                }
            }
            result.append(RayMessage(sequence: message.sequence, role: message.role, blocks: blocks, createdAt: message.createdAt))
        }
        return RayPruneResult(messages: result, prunedCount: prunedCount)
    }

    // MARK: - Plan

    /// Decides whether pruning and/or compression is needed. `fixedTokens` is the static prompt
    /// plus tool definitions plus the response reserve; `messages` is the active window.
    public static func plan(
        messages: [RayMessage],
        fixedTokens: Int,
        contextWindow: Int,
        estimator: RayTokenEstimator = RayTokenEstimator(),
        config: RayCompressionConfig = .default,
        force: Bool = false
    ) -> RayCompressionPlan {
        guard contextWindow > 0 else {
            return .none
        }
        let tokensBefore = fixedTokens + estimator.estimate(messages: messages)
        let pruneThreshold = Int(Double(contextWindow) * config.pruneRatio)
        let compressThreshold = Int(Double(contextWindow) * config.thresholdRatio)

        if !force {
            if tokensBefore <= pruneThreshold {
                return .none
            }
        }
        let pruned = self.prune(messages, config: config)
        let tokensAfterPrune = fixedTokens + estimator.estimate(messages: pruned.messages)
        if !force && tokensAfterPrune <= compressThreshold {
            if pruned.prunedCount > 0 {
                return .pruned(messages: pruned.messages, prunedCount: pruned.prunedCount, tokensBefore: tokensBefore, tokensAfter: tokensAfterPrune)
            }
            return .none
        }
        if !force {
            // Even with pruning the non-tool history fits the threshold: only the prune is needed,
            // but only when pruning actually changed something and the result fits the window.
            let nonToolTokens = fixedTokens + estimator.estimate(messages: messages.filter { $0.role != .tool })
            if nonToolTokens <= compressThreshold, pruned.prunedCount > 0, tokensAfterPrune <= contextWindow {
                return .pruned(messages: pruned.messages, prunedCount: pruned.prunedCount, tokensBefore: tokensBefore, tokensAfter: tokensAfterPrune)
            }
        }

        // Split into head / middle / tail. The tail budget leaves room for the answer.
        let tailCharactersBudget = max(0, Int(Double(contextWindow) * max(0.05, 1.0 - config.thresholdRatio) * config.tailBudgetRatio) * 3)
        var cutIndex = self.tailCutIndex(messages: messages, budgetCharacters: tailCharactersBudget, protectLast: config.protectLast, estimator: estimator)
        cutIndex = self.alignTailBoundary(messages: messages, cutIndex: cutIndex)
        var headCount = min(max(0, config.protectFirst), messages.count)
        headCount = self.alignHeadBoundary(messages: messages, headCount: headCount, endIndex: cutIndex)
        guard cutIndex > headCount, cutIndex - headCount >= 4 else {
            if pruned.prunedCount > 0 {
                return .pruned(messages: pruned.messages, prunedCount: pruned.prunedCount, tokensBefore: tokensBefore, tokensAfter: tokensAfterPrune)
            }
            return .none
        }
        let head = Array(messages[0 ..< headCount])
        let middle = Array(messages[headCount ..< cutIndex])
        let tail = Array(messages[cutIndex...])
        return .compress(head: head, middle: middle, tail: tail, prunedMessages: pruned.messages, prunedCount: pruned.prunedCount, tokensBefore: tokensBefore)
    }

    static func tailCutIndex(messages: [RayMessage], budgetCharacters: Int, protectLast: Int, estimator: RayTokenEstimator) -> Int {
        var index = messages.count
        var used = 0
        let protectedMinimum = min(messages.count, max(0, protectLast))
        while index > 0 {
            let candidate = messages[index - 1]
            let size = self.characterSize(of: candidate)
            let wouldKeep = messages.count - (index - 1)
            if wouldKeep > protectedMinimum && used + size > budgetCharacters && used > 0 {
                break
            }
            used += size
            index -= 1
        }
        return index
    }

    /// A tail must never start with a tool result whose assistant call was moved into the summary.
    static func alignTailBoundary(messages: [RayMessage], cutIndex: Int) -> Int {
        var cut = cutIndex
        // Walk back to include the assistant group that produced leading tool results.
        while cut > 0 && cut < messages.count && messages[cut].role == .tool {
            cut -= 1
        }
        if cut < 0 { return 0 }
        // If cut now points at an assistant with tool calls whose results continue beyond the cut,
        // keep the assistant group wholly in the tail (already true); if the assistant has no tool
        // calls it is a normal message.
        return cut
    }

    /// The head must not end with an assistant tool call whose results live in the middle.
    static func alignHeadBoundary(messages: [RayMessage], headCount: Int, endIndex: Int) -> Int {
        var head = min(headCount, max(0, endIndex))
        while head > 0 {
            let last = messages[head - 1]
            if last.role == .assistant && !last.toolCalls.isEmpty {
                head -= 1
                continue
            }
            if last.role == .tool {
                // Do not end the verbatim head on a bare tool result; drop back to the group start.
                head -= 1
                continue
            }
            break
        }
        // Also avoid leaving a tool result at the very start of the middle without its call: if the
        // message right after the head is a tool result, move the head back until it is not.
        while head < endIndex && head > 0 && messages[head].role == .tool {
            head -= 1
            while head > 0 && messages[head].role == .tool {
                head -= 1
            }
        }
        return max(0, head)
    }

    // MARK: - Summary

    public static func summaryRequest(
        middle: [RayMessage],
        config: RayCompressionConfig = .default,
        systemPrompt: String
    ) -> RayModelRequest {
        var lines: [String] = []
        for message in middle {
            switch message.role {
            case .user:
                lines.append("USER: \(message.text)")
            case .assistant:
                var text = message.text
                let calls = message.toolCalls
                if !calls.isEmpty {
                    let list = calls.map { "\($0.name)(\($0.arguments.encodedString()))" }.joined(separator: ", ")
                    text += text.isEmpty ? "[tools: \(list)]" : " [tools: \(list)]"
                }
                if !text.isEmpty {
                    lines.append("ASSISTANT: \(text)")
                }
            case .tool:
                for toolResult in message.toolResults {
                    lines.append("TOOL \(toolResult.name) [\(toolResult.status.rawValue)]: \(String(toolResult.output.prefix(400)))")
                }
            case .system:
                break
            }
        }
        var transcript = lines.joined(separator: "\n")
        if transcript.count > config.maxSummaryInputChars {
            transcript = String(transcript.suffix(config.maxSummaryInputChars))
        }
        let instruction = """
        Summarize the earlier part of this conversation for the assistant's future context.
        Keep: confirmed agreements, decisions, open questions, people and chats mentioned, message references, and unfinished actions.
        Do not invent facts. Do not include hidden reasoning, secrets or permissions. Reply with a concise structured summary only.
        """
        let requestMessages = [
            RayMessage(sequence: RayMessageSequence(-2), role: .system, blocks: [.text(instruction + "\n\n" + systemPrompt)], createdAt: Date(timeIntervalSince1970: 0)),
            RayMessage(sequence: RayMessageSequence(-1), role: .user, blocks: [.text("Conversation part to summarize:\n\n\(transcript)")], createdAt: Date())
        ]
        return RayModelRequest(messages: requestMessages, tools: [], temperature: 0, maxOutputTokens: config.maxSummaryOutputTokens, stream: false)
    }

    /// Deterministic fallback used when the summarizer is unavailable or fails. Keeps the
    /// conversation usable and preserves user intent and tool actions without a model.
    public static func deterministicSummary(middle: [RayMessage], config: RayCompressionConfig = .default) -> String {
        var userLines: [String] = []
        var assistantLines: [String] = []
        var toolCounts: [String: Int] = [:]
        for message in middle {
            switch message.role {
            case .user:
                let text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty && !self.isSyntheticUserText(text) {
                    let clipped = text.count > 160 ? String(text.prefix(160)) + "…" : text
                    if userLines.count < 5 {
                        userLines.append("- \(clipped)")
                    }
                }
            case .assistant:
                let text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    let clipped = text.count > 160 ? String(text.prefix(160)) + "…" : text
                    if assistantLines.count < 3 {
                        assistantLines.append("- \(clipped)")
                    }
                }
                for call in message.toolCalls {
                    toolCounts[call.name, default: 0] += 1
                }
            case .tool, .system:
                break
            }
        }
        var lines = ["## Deterministic summary (model unavailable)"]
        if !userLines.isEmpty {
            lines.append("\n### Earlier requests")
            lines.append(contentsOf: userLines)
        }
        if !assistantLines.isEmpty {
            lines.append("\n### Earlier answers")
            lines.append(contentsOf: assistantLines)
        }
        if !toolCounts.isEmpty {
            lines.append("\n### Tool actions")
            for name in toolCounts.keys.sorted() {
                lines.append("- \(name): \(toolCounts[name] ?? 0)")
            }
        }
        lines.append("\n### Status")
        lines.append("The earlier messages were archived locally; message content was not summarized by a model.")
        return lines.joined(separator: "\n")
    }

    private static func isSyntheticUserText(_ text: String) -> Bool {
        let prefixes = ["[guard]", "[memory]", "[empty-response]", "[verification]", "[budget]", "[conversation summary"]
        return prefixes.contains(where: { text.hasPrefix($0) })
    }

    /// Wraps the summary with verbatim owner requests and the recovery footer; returns the
    /// assistant row stored in the active window.
    public static func makeSummaryMessage(
        summary: String,
        middle: [RayMessage],
        sequence: RayMessageSequence,
        createdAt: Date,
        config: RayCompressionConfig = .default
    ) -> RayMessage {
        var parts: [String] = [summaryPrefix, summary.trimmingCharacters(in: .whitespacesAndNewlines)]
        let verbatim = self.verbatimUserSection(middle: middle, budget: config.maxVerbatimUserChars)
        if !verbatim.isEmpty {
            parts.append("\n## Verbatim owner requests")
            parts.append(verbatim)
        }
        parts.append(self.recoveryFooter)
        parts.append(summaryEnd)
        return RayMessage.assistant(text: parts.joined(separator: "\n"), toolCalls: [], reasoning: nil, sequence: sequence, at: createdAt)
    }

    public static func verbatimUserSection(middle: [RayMessage], budget: Int) -> String {
        var lines: [String] = []
        var used = 0
        for message in middle where message.role == .user {
            let text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, !self.isSyntheticUserText(text) else { continue }
            let clipped = text.count > 600 ? String(text.prefix(600)) + "…" : text
            let quoted = clipped.split(separator: "\n").map { "> \($0)" }.joined(separator: "\n")
            if used + quoted.count > budget {
                break
            }
            used += quoted.count
            lines.append(quoted)
        }
        return lines.joined(separator: "\n\n")
    }

    public static func isSummaryMessage(_ message: RayMessage) -> Bool {
        return message.role == .assistant && message.text.hasPrefix(self.summaryPrefix)
    }

    private static func characterSize(of message: RayMessage) -> Int {
        var total = 16
        for block in message.blocks {
            switch block {
            case let .text(value), let .reasoning(value):
                total += value.count
            case let .toolCall(call):
                total += call.name.count + call.arguments.encodedString().count + 8
            case let .toolResult(result):
                total += result.output.count + 16
            }
        }
        return total
    }
}

/// Local digest helpers for the context module (no direct dependency on RayTools).
public enum RayCompressionDigest {
    public static func sha256(_ string: String) -> String {
        let digest = SHA256.hash(data: Data(string.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
