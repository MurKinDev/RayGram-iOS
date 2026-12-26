import Foundation
import RayContracts

/// Builds the Chat Completions request body. Separated from the transport so the exact JSON sent to
/// the provider can be asserted in tests: stream flag, tools and tool history.
public enum RayOpenAIRequestBuilder {
    public static func body(model: String, request: RayModelRequest, toolsMode: RayToolsMode, stream: Bool) throws -> Data {
        var messages = wireMessages(request.messages, toolsMode: toolsMode)
        if let media = request.media {
            guard media.supported(by: model), request.tools.isEmpty, let last = messages.indices.last,
                  messages[last]["role"] as? String == "user", let text = messages[last]["content"] as? String
            else { throw RayProviderFailure(kind: .unsupported) }
            let part: [String: Any]
            switch media {
            case let .jpeg(data):
                guard (1...2_000_000).contains(data.count) else { throw RayProviderFailure(kind: .unsupported) }
                part = ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + data.base64EncodedString(), "detail": "low"]]
            case let .wav(data):
                guard (45...2_880_044).contains(data.count) else { throw RayProviderFailure(kind: .unsupported) }
                part = ["type": "input_audio", "input_audio": ["format": "wav", "data": data.base64EncodedString()]]
            }
            messages[last]["content"] = [["type": "text", "text": text], part]
        }
        var body: [String: Any] = [
            "model": model,
            "messages": messages
        ]
        if stream {
            body["stream"] = true
        }
        if let temperature = request.temperature {
            body["temperature"] = temperature
        }
        if let maxTokens = request.maxOutputTokens {
            body["max_tokens"] = maxTokens
        }
        let useTools = toolsMode != .disabled && !request.tools.isEmpty
        if useTools {
            body["tools"] = request.tools.map { $0.jsonSchema.toFoundationObject() }
            body["tool_choice"] = "auto"
        }
        return try JSONSerialization.data(withJSONObject: body, options: [])
    }

    public static func wireMessages(_ messages: [RayMessage], toolsMode: RayToolsMode) -> [[String: Any]] {
        var result: [[String: Any]] = []
        for message in messages {
            switch message.role {
            case .system, .user:
                let text = message.text
                if !text.isEmpty {
                    result.append(["role": message.role.rawValue, "content": text])
                }
            case .assistant:
                var object: [String: Any] = ["role": "assistant"]
                let text = message.text
                let calls = message.toolCalls
                if text.isEmpty {
                    guard !calls.isEmpty, toolsMode != .disabled else { continue }
                    object["content"] = NSNull()
                } else {
                    object["content"] = text
                }
                if !calls.isEmpty, toolsMode != .disabled {
                    object["tool_calls"] = calls.map { call -> [String: Any] in
                        return [
                            "id": call.id.rawValue,
                            "type": "function",
                            "function": [
                                "name": call.name,
                                "arguments": call.arguments.encodedString()
                            ]
                        ]
                    }
                }
                result.append(object)
            case .tool:
                // In text-only mode the history must not contain tool rows: the request has no
                // tools and a provider that rejects them would refuse the whole turn.
                guard toolsMode != .disabled else { continue }
                for toolResult in message.toolResults {
                    result.append([
                        "role": "tool",
                        "tool_call_id": toolResult.callID.rawValue,
                        "content": toolResult.output
                    ])
                }
            }
        }
        return result
    }
}
