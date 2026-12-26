import Foundation
import CFNetwork
import RayContracts

/// OpenAI-compatible Chat Completions: streaming SSE and non-streaming JSON. The provider is
/// stateless apart from its immutable configuration and its URLSession; cancellation cancels the
/// URLSession task because the bytes sequence is tied to it.
public final class RayOpenAICompatibleProvider: RayModelProvider, @unchecked Sendable {
    public let id = "openai-compatible"
    public let model: String
    public let contextLength: Int? = nil
    public let supportsTools: Bool

    private let baseURL: URL
    private let apiKey: String
    private let streaming: Bool
    private let toolsMode: RayToolsMode
    private let transport: RayTransportPolicy
    private let session: URLSession
    private let redirectBlocker = RayNoRedirectDelegate()

    public init(baseURL: URL, apiKey: String, model: String, streaming: Bool, toolsMode: RayToolsMode, transport: RayTransportPolicy) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.model = model
        self.streaming = streaming
        self.toolsMode = toolsMode
        self.transport = transport
        self.supportsTools = toolsMode != .disabled

        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 120.0
        configuration.timeoutIntervalForResource = 300.0
        if let proxy = transport.proxy {
            var dictionary: [AnyHashable: Any] = [
                "SOCKSEnable": 1,
                "SOCKSProxy": proxy.host,
                "SOCKSPort": proxy.port,
                kCFStreamPropertySOCKSVersion as String: kCFStreamSocketSOCKSVersion5 as String
            ]
            if let username = proxy.username, !username.isEmpty {
                dictionary[kCFStreamPropertySOCKSUser as String] = username
            }
            if let password = proxy.password, !password.isEmpty {
                dictionary[kCFStreamPropertySOCKSPassword as String] = password
            }
            configuration.connectionProxyDictionary = dictionary
        }
        self.session = URLSession(configuration: configuration)
    }

    // MARK: - Streaming

    public func stream(_ request: RayModelRequest) -> AsyncThrowingStream<RayModelStreamEvent, Error> {
        return AsyncThrowingStream { continuation in
            let task = Task { [weak self] in
                guard let self else {
                    continuation.finish(throwing: RayProviderFailure(kind: .cancelled))
                    return
                }
                do {
                    if request.stream {
                        try await self.runStream(request, continuation: continuation)
                    } else {
                        // A JSON-only model uses the same event interface: the completed answer is
                        // replayed as one text delta (or tool calls) and a final event.
                        let result = try await self.complete(request)
                        if let reasoning = result.reasoning, !reasoning.isEmpty {
                            continuation.yield(.reasoningDelta(reasoning))
                        }
                        if !result.text.isEmpty {
                            continuation.yield(.textDelta(result.text))
                        }
                        if !result.toolCalls.isEmpty {
                            continuation.yield(.toolCalls(result.toolCalls))
                        }
                        if let usage = result.usage {
                            continuation.yield(.usage(usage))
                        }
                        continuation.yield(.finished(reason: result.toolCalls.isEmpty ? "stop" : "tool_calls"))
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: RayProviderFailure(kind: .cancelled))
                } catch let error as URLError {
                    continuation.finish(throwing: self.mapURLError(error))
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    private func runStream(_ request: RayModelRequest, continuation: AsyncThrowingStream<RayModelStreamEvent, Error>.Continuation) async throws {
        guard self.transport.canSend else {
            throw RayProviderFailure(kind: .proxyRequired)
        }
        guard let url = RayAPIURL.chatCompletionsURL(baseURL: self.baseURL) else {
            throw RayProviderFailure(kind: .invalidResponse, detail: "bad base url")
        }
        var urlRequest = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 120.0)
        urlRequest.httpMethod = "POST"
        urlRequest.httpShouldHandleCookies = false
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        if !self.apiKey.isEmpty {
            urlRequest.setValue("Bearer \(self.apiKey)", forHTTPHeaderField: "Authorization")
        }
        urlRequest.httpBody = try self.makeBody(request, stream: true)

        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        try await request.checkBeforeDispatch()
        do {
            (bytes, response) = try await self.session.bytes(for: urlRequest, delegate: self.redirectBlocker)
        } catch {
            request.onTransportFailure?()
            if let error = error as? URLError { throw self.mapURLError(error) }
            throw error
        }
        request.onHTTPResponse?()
        try self.check(response: response)

        let accumulator = ToolCallAccumulatorBox()
        var textBytes = 0
        var reasoningBytes = 0
        var finishReason: String?
        var usage: RayUsage?
        var sawTerminal = false

        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard line.utf8.count <= 1_048_576 else {
                throw RayProviderFailure(kind: .invalidResponse, detail: "sse line too long")
            }
            guard let payload = RaySSEDecoder.payload(of: line) else { continue }
            if payload == "[DONE]" {
                sawTerminal = true
                break
            }
            guard let data = payload.data(using: .utf8) else {
                throw RayProviderFailure(kind: .invalidResponse, detail: "sse payload is not utf8")
            }
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw RayProviderFailure(kind: .invalidResponse, detail: "sse payload is not json")
            }
            if let errorObject = object["error"] as? [String: Any] {
                let code = (errorObject["code"] as? String) ?? ""
                throw RayProviderFailure(kind: .invalidResponse, detail: code.isEmpty ? "stream error" : code)
            }
            if let usageObject = object["usage"] as? [String: Any] {
                usage = RayOpenAIResponseParser.parseUsage(usageObject)
            }
            guard let choices = object["choices"] as? [[String: Any]], let choice = choices.first else { continue }
            if let reason = choice["finish_reason"] as? String {
                finishReason = reason
                sawTerminal = true
            }
            guard let delta = choice["delta"] as? [String: Any] else { continue }
            if let content = delta["content"] as? String, !content.isEmpty {
                textBytes += content.utf8.count
                guard textBytes <= 2_097_152 else {
                    throw RayProviderFailure(kind: .invalidResponse, detail: "response too large")
                }
                continuation.yield(.textDelta(content))
            }
            if let reasoning = (delta["reasoning_content"] as? String) ?? (delta["reasoning"] as? String), !reasoning.isEmpty {
                reasoningBytes += reasoning.utf8.count
                guard reasoningBytes <= 2_097_152 else {
                    throw RayProviderFailure(kind: .invalidResponse, detail: "reasoning too large")
                }
                continuation.yield(.reasoningDelta(reasoning))
            }
            if let calls = delta["tool_calls"] as? [[String: Any]] {
                for call in calls {
                    let index = (call["index"] as? Int) ?? (call["index"] as? NSNumber)?.intValue ?? 0
                    let callID = call["id"] as? String
                    var name: String?
                    var arguments: String?
                    if let function = call["function"] as? [String: Any] {
                        name = function["name"] as? String
                        arguments = function["arguments"] as? String
                    }
                    guard accumulator.append(index: index, id: callID, name: name, arguments: arguments) else {
                        throw RayProviderFailure(kind: .invalidResponse, detail: "tool arguments too large")
                    }
                }
            }
        }

        // EOF without [DONE] or finish_reason is a broken stream, not a successful answer.
        guard sawTerminal else {
            throw RayProviderFailure(kind: .invalidResponse, detail: "stream ended without finish")
        }
        try RayOpenAIResponseParser.validateFinishReason(finishReason)
        if accumulator.hasAny {
            let calls = try accumulator.finish()
            if !calls.isEmpty {
                continuation.yield(.toolCalls(calls))
            }
        }
        if let usage {
            continuation.yield(.usage(usage))
        }
        continuation.yield(.finished(reason: finishReason))
    }

    // MARK: - Non-streaming

    public func complete(_ request: RayModelRequest) async throws -> (text: String, reasoning: String?, toolCalls: [RayToolCall], usage: RayUsage?) {
        guard self.transport.canSend else {
            throw RayProviderFailure(kind: .proxyRequired)
        }
        guard let url = RayAPIURL.chatCompletionsURL(baseURL: self.baseURL) else {
            throw RayProviderFailure(kind: .invalidResponse, detail: "bad base url")
        }
        var urlRequest = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 120.0)
        urlRequest.httpMethod = "POST"
        urlRequest.httpShouldHandleCookies = false
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        if !self.apiKey.isEmpty {
            urlRequest.setValue("Bearer \(self.apiKey)", forHTTPHeaderField: "Authorization")
        }
        urlRequest.httpBody = try self.makeBody(request, stream: false)

        let data: Data
        let response: URLResponse
        try await request.checkBeforeDispatch()
        do {
            (data, response) = try await self.session.data(for: urlRequest, delegate: self.redirectBlocker)
        } catch {
            request.onTransportFailure?()
            if let error = error as? URLError { throw self.mapURLError(error) }
            throw error
        }
        request.onHTTPResponse?()
        try self.check(response: response)
        let parsed = try RayOpenAIResponseParser.parseCompletion(data)
        return (parsed.text, parsed.reasoning, parsed.toolCalls, parsed.usage)
    }

    // MARK: - Request body

    private func makeBody(_ request: RayModelRequest, stream: Bool) throws -> Data {
        return try RayOpenAIRequestBuilder.body(model: self.model, request: request, toolsMode: self.toolsMode, stream: stream)
    }

    // MARK: - Response helpers

    private func check(response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else {
            throw RayProviderFailure(kind: .invalidResponse, detail: "not http")
        }
        if let failure = RayHTTPErrorMapper.failure(status: http.statusCode, retryAfter: http.value(forHTTPHeaderField: "Retry-After")) {
            throw failure
        }
    }

    private func parseUsage(_ object: [String: Any]) -> RayUsage {
        let input = (object["prompt_tokens"] as? NSNumber)?.intValue ?? 0
        let output = (object["completion_tokens"] as? NSNumber)?.intValue ?? 0
        let total = (object["total_tokens"] as? NSNumber)?.intValue ?? (input + output)
        return RayUsage(inputTokens: input, outputTokens: output, totalTokens: total)
    }

    private func mapURLError(_ error: URLError) -> RayProviderFailure {
        switch error.code {
        case .timedOut:
            return RayProviderFailure(kind: .timeout)
        case .cancelled:
            return RayProviderFailure(kind: .cancelled)
        default:
            return RayProviderFailure(kind: .transport, detail: "\(error.code.rawValue)")
        }
    }
}

/// Blocks every HTTP redirect: an API request carrying an Authorization header must never follow a
/// redirect to another host, where the secret would otherwise be sent.
final class RayNoRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// A small reference box so the accumulator can be used from the streaming loop without a
/// mutating capture warning.
private final class ToolCallAccumulatorBox {
    private var accumulator = RayToolCallAccumulator()
    private let lock = NSLock()

    @discardableResult
    func append(index: Int, id: String?, name: String?, arguments: String?) -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.accumulator.append(index: index, id: id, name: name, arguments: arguments)
    }

    var hasAny: Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.accumulator.hasAny
    }

    func finish() throws -> [RayToolCall] {
        self.lock.lock()
        defer { self.lock.unlock() }
        return try self.accumulator.finish()
    }
}

extension RayJSONValue {
    /// Converts to the Foundation object graph expected by `JSONSerialization`.
    public func toFoundationObject() -> Any {
        switch self {
        case .null: return NSNull()
        case let .bool(value): return value
        case let .int(value): return NSNumber(value: value)
        case let .double(value): return value
        case let .string(value): return value
        case let .array(value): return value.map { $0.toFoundationObject() }
        case let .object(value):
            var result: [String: Any] = [:]
            for (key, item) in value {
                result[key] = item.toFoundationObject()
            }
            return result
        }
    }
}
