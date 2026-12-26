import Foundation
import RayContracts

public enum RayToolHistorySanitizer {
    /// Removes Telegram tool calls/results when Telegram context transfer is forbidden.
    public static func removingTelegramArtifacts(from messages: [RayMessage]) -> [RayMessage] {
        var telegramCallIDs = Set<RayToolCallID>()
        for message in messages {
            for block in message.blocks {
                if case let .toolCall(call) = block, RayToolPolicy.isTelegramTool(call.name) {
                    telegramCallIDs.insert(call.id)
                }
            }
        }

        var sanitized: [RayMessage] = []
        sanitized.reserveCapacity(messages.count)
        for message in messages {
            var removedBlock = false
            var keptBlocks: [RayContentBlock] = []
            keptBlocks.reserveCapacity(message.blocks.count)
            for block in message.blocks {
                switch block {
                case let .text(value):
                    keptBlocks.append(.text(value))
                case let .reasoning(value):
                    keptBlocks.append(.reasoning(value))
                case let .toolCall(call):
                    if RayToolPolicy.isTelegramTool(call.name) {
                        removedBlock = true
                    } else {
                        keptBlocks.append(.toolCall(call))
                    }
                case let .toolResult(result):
                    if RayToolPolicy.isTelegramTool(result.name) || telegramCallIDs.contains(result.callID) {
                        removedBlock = true
                    } else {
                        keptBlocks.append(.toolResult(result))
                    }
                }
            }
            if !removedBlock {
                sanitized.append(message)
            } else if !keptBlocks.isEmpty {
                sanitized.append(RayMessage(
                    sequence: message.sequence,
                    role: message.role,
                    blocks: keptBlocks,
                    createdAt: message.createdAt
                ))
            }
        }
        return sanitized
    }
}
