import Foundation
import RayContracts

/// Parses the non-streaming Chat Completions response and the optional model list. Kept separate so
/// the parsing rules are testable without a network stub.
public enum RayOpenAIResponseParser {
    public struct Completion: Equatable, Sendable {
        public let text: String
        public let reasoning: String?
        public let toolCalls: [RayToolCall]
        public let usage: RayUsage?
    }

    static func validateFinishReason(_ reason: String?) throws {
        switch reason {
        case nil, "stop", "tool_calls":
            return
        default:
            throw RayProviderFailure(kind: .invalidResponse, detail: "model response did not finish normally")
        }
    }

    public static func parseCompletion(_ data: Data) throws -> Completion {
        guard data.count <= 4_194_304 else {
            throw RayProviderFailure(kind: .invalidResponse, detail: "response too large")
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw RayProviderFailure(kind: .invalidResponse, detail: "body is not json")
        }
        if let errorObject = object["error"] as? [String: Any] {
            let code = (errorObject["code"] as? String) ?? ""
            throw RayProviderFailure(kind: .invalidResponse, detail: code.isEmpty ? "provider error" : code)
        }
        guard let choices = object["choices"] as? [[String: Any]], let choice = choices.first else {
            throw RayProviderFailure(kind: .invalidResponse, detail: "no choices")
        }
        try self.validateFinishReason(choice["finish_reason"] as? String)
        guard let message = choice["message"] as? [String: Any] else {
            throw RayProviderFailure(kind: .invalidResponse, detail: "no message")
        }
        let text = (message["content"] as? String) ?? ""
        let reasoning = (message["reasoning_content"] as? String) ?? (message["reasoning"] as? String)
        var toolCalls: [RayToolCall] = []
        if let calls = message["tool_calls"] as? [[String: Any]] {
            for call in calls {
                guard
                    let callID = call["id"] as? String,
                    let function = call["function"] as? [String: Any],
                    let name = function["name"] as? String
                else {
                    throw RayProviderFailure(kind: .invalidResponse, detail: "bad tool call")
                }
                guard !callID.isEmpty, !name.isEmpty,
                      let argumentsText = function["arguments"] as? String,
                      let arguments = RayJSONValue.object(fromJSONString: argumentsText) else {
                    throw RayProviderFailure(kind: .incompleteToolArguments)
                }
                toolCalls.append(RayToolCall(id: RayToolCallID(callID), name: name, arguments: .object(arguments)))
            }
        }
        let usage = (object["usage"] as? [String: Any]).map { parseUsage($0) }
        return Completion(text: text, reasoning: reasoning, toolCalls: toolCalls, usage: usage)
    }

    public static func parseModels(_ data: Data) throws -> [RayModelInfo] {
        guard data.count <= 2_097_152 else {
            throw RayProviderFailure(kind: .invalidResponse, detail: "response too large")
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw RayProviderFailure(kind: .invalidResponse, detail: "body is not json")
        }
        let entries: [[String: Any]]
        if let dataEntries = object["data"] as? [[String: Any]] {
            entries = dataEntries
        } else if let models = object["models"] as? [[String: Any]] {
            entries = models
        } else {
            throw RayProviderFailure(kind: .invalidResponse, detail: "no data array")
        }
        return entries.compactMap { entry in
            guard let id = entry["id"] as? String else { return nil }
            return RayModelInfo(id: id, ownedBy: entry["owned_by"] as? String)
        }
    }

    public static func parseUsage(_ object: [String: Any]) -> RayUsage {
        let input = (object["prompt_tokens"] as? NSNumber)?.intValue ?? 0
        let output = (object["completion_tokens"] as? NSNumber)?.intValue ?? 0
        let total = (object["total_tokens"] as? NSNumber)?.intValue ?? (input + output)
        return RayUsage(inputTokens: input, outputTokens: output, totalTokens: total)
    }
}
