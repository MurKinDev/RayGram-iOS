import Foundation
import RayContracts

/// Fits the transcript into a character budget without breaking an assistant-call/tool-result pair.
/// The system prompt is always kept and is not part of this budget.
public enum RayContextWindow {
    public struct Result: Sendable {
        public let messages: [RayMessage]
        public let trimmedCount: Int
    }

    /// Keeps the newest messages, then repairs the boundary: a tool result whose assistant call was
    /// cut is dropped; an assistant call whose results were cut is dropped with them.
    public static func fit(_ messages: [RayMessage], characterBudget: Int) -> Result {
        guard characterBudget > 0 else {
            return Result(messages: [], trimmedCount: messages.count)
        }
        var selected: [Int] = []
        var used = 0
        var remaining = messages.count
        while remaining > 0 {
            let index = remaining - 1
            let message = messages[index]
            let size = self.size(of: message)
            if used + size > characterBudget {
                // Never include a message larger than the whole budget: the runner reports a
                // context overflow instead of sending a truncated, meaningless request.
                break
            }
            selected.append(index)
            used += size
            remaining -= 1
        }
        selected.reverse()
        var kept = selected.map { messages[$0] }

        // Repair pairing at the boundary: an assistant call group survives only whole.
        var repaired: [RayMessage] = []
        var index = 0
        while index < kept.count {
            let message = kept[index]
            if message.role == .assistant, !message.toolCalls.isEmpty {
                let callIDs = Set(message.toolCalls.map(\.id))
                var answered = Set<RayToolCallID>()
                var cursor = index + 1
                while cursor < kept.count, kept[cursor].role == .tool {
                    if let callID = kept[cursor].toolCallID, callIDs.contains(callID) {
                        answered.insert(callID)
                    }
                    cursor += 1
                }
                if answered == callIDs, answered.count == message.toolCalls.count, cursor - index - 1 == answered.count {
                    repaired.append(contentsOf: kept[index ..< cursor])
                } else if !message.text.isEmpty {
                    repaired.append(RayMessage(sequence: message.sequence, role: .assistant, blocks: [.text(message.text)], createdAt: message.createdAt))
                }
                index = cursor
                continue
            }
            if message.role == .tool {
                index += 1
                continue
            }
            repaired.append(message)
            index += 1
        }
        kept = repaired
        return Result(messages: kept, trimmedCount: messages.count - kept.count)
    }

    private static func size(of message: RayMessage) -> Int {
        var total = 16
        for block in message.blocks {
            switch block {
            case let .text(value):
                total += value.utf8.count
            case let .reasoning(value):
                total += value.utf8.count
            case let .toolCall(call):
                total += call.name.utf8.count + call.arguments.encodedString().utf8.count + 8
            case let .toolResult(result):
                total += result.output.utf8.count + 16
            }
        }
        return total
    }
}
