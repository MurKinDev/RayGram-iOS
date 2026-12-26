import Foundation
import RayContracts

/// Deterministic, conservative token estimation. It is not a tokenizer: it is used only for
/// budget thresholds, pruning and compression decisions, and it must be stable for the same text.
public struct RayTokenEstimator: Sendable {
    public init() {}

    public func estimate(_ text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        var ascii = 0
        var nonASCII = 0
        for scalar in text.unicodeScalars {
            if scalar.value < 0x80 {
                ascii += 1
            } else {
                nonASCII += 1
            }
        }
        // Latin text is about 4 chars per token; Cyrillic and other scripts about 2.
        return max(1, (ascii + 3) / 4 + (nonASCII + 1) / 2)
    }

    public func estimate(block: RayContentBlock) -> Int {
        switch block {
        case let .text(value):
            return self.estimate(value) + 4
        case let .reasoning(value):
            return self.estimate(value) + 4
        case let .toolCall(call):
            return self.estimate(call.name) + self.estimate(call.arguments.encodedString()) + 8
        case let .toolResult(result):
            return self.estimate(result.output) + 8
        }
    }

    public func estimate(message: RayMessage) -> Int {
        var total = 4
        for block in message.blocks {
            total += self.estimate(block: block)
        }
        return total
    }

    public func estimate(messages: [RayMessage]) -> Int {
        return messages.reduce(0) { $0 + self.estimate(message: $1) } + 3
    }

    public func estimate(tool: RayToolDefinition) -> Int {
        let schema = tool.jsonSchema.encodedString()
        return self.estimate(tool.name) + self.estimate(tool.description) + self.estimate(schema) + 12
    }

    public func estimate(tools: [RayToolDefinition]) -> Int {
        return tools.reduce(0) { $0 + self.estimate(tool: $1) } + 8
    }

    public func estimate(systemMessages: [RayMessage], history: [RayMessage], tools: [RayToolDefinition]) -> Int {
        return self.estimate(messages: systemMessages) + self.estimate(messages: history) + self.estimate(tools: tools)
    }
}
