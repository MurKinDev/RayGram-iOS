import XCTest
import RayContracts

final class RayProvidersTests: XCTestCase {
    func testBaseURLKeepsTheUserPrefixAndNeverDuplicatesV1() throws {
        let expected = "/gateway/v1/chat/completions"
        for raw in [
            "https://host.example/gateway/v1/",
            "https://host.example/gateway/v1",
            "https://host.example/gateway/v1/chat/completions",
            "https://host.example/gateway/v1/completions",
            "https://host.example/gateway/v1/models"
        ] {
            let url = try RayAPIURL.normalizeBaseURL(raw).get()
            XCTAssertEqual(RayAPIURL.displayPath(baseURL: url), expected, raw)
            XCTAssertEqual(RayAPIURL.displayModelsPath(baseURL: url), "/gateway/v1/models", raw)
            XCTAssertEqual(RayAPIURL.chatCompletionsURL(baseURL: url)?.path, expected, raw)
            XCTAssertEqual(RayAPIURL.modelsURL(baseURL: url)?.path, "/gateway/v1/models", raw)
        }
    }

    func testBaseURLRootAndValidation() throws {
        let root = try RayAPIURL.normalizeBaseURL("https://host.example/").get()
        XCTAssertEqual(root.path, "")
        XCTAssertEqual(RayAPIURL.chatCompletionsURL(baseURL: root)?.path, "/chat/completions")

        XCTAssertEqual(RayAPIURL.normalizeBaseURL("http://host.example/v1"), .failure(.requiresHTTPS))
        XCTAssertEqual(RayAPIURL.normalizeBaseURL("https://user:pass@host.example/v1"), .failure(.credentialsInURL))
        XCTAssertEqual(RayAPIURL.normalizeBaseURL(""), .failure(.empty))
        XCTAssertEqual(RayAPIURL.normalizeBaseURL("not a url"), .failure(.requiresHTTPS))
        XCTAssertEqual(RayAPIURL.normalizeBaseURL("https://"), .failure(.missingHost))
    }

    func testSecretMaskingNeverReturnsTheWholeKey() {
        XCTAssertEqual(RayAPIURL.maskedSecret("sk-1234567890"), "••••7890")
        XCTAssertEqual(RayAPIURL.maskedSecret("abc"), "•••")
        XCTAssertNil(RayAPIURL.maskedSecret("   "))
    }

    func testSSEDecoderHandlesByteByByteSplitOfMultibyteUTF8() throws {
        let payload = "data: {\"choices\":[{\"delta\":{\"content\":\"Привет, мир\"}}]}\n\n"
        var decoder = RaySSEDecoder()
        var lines: [String] = []
        for byte in Data(payload.utf8) {
            lines.append(contentsOf: try decoder.append(Data([byte])))
        }
        // The second newline terminates the SSE event with an empty line.
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines.last, "")
        XCTAssertEqual(lines.compactMap(RaySSEDecoder.payload(of:)).count, 1)
        XCTAssertEqual(lines.first, "data: {\"choices\":[{\"delta\":{\"content\":\"Привет, мир\"}}]}")
        XCTAssertEqual(RaySSEDecoder.payload(of: lines[0]), "{\"choices\":[{\"delta\":{\"content\":\"Привет, мир\"}}]}")
    }

    func testToolCallFragmentsAreAssembledByIndex() throws {
        var accumulator = RayToolCallAccumulator()
        accumulator.append(index: 0, id: "a", name: "first", arguments: "{\"x\":")
        accumulator.append(index: 1, id: "b", name: "second", arguments: "{\"y\":2}")
        accumulator.append(index: 0, id: nil, name: nil, arguments: "1}")
        let calls = try accumulator.finish()
        XCTAssertEqual(calls.count, 2)
        XCTAssertEqual(calls[0].id, RayToolCallID("a"))
        XCTAssertEqual(calls[0].arguments.objectValue?["x"]?.intValue, 1)
        XCTAssertEqual(calls[1].name, "second")
    }

    func testIncompleteToolArgumentsAreRejected() {
        var accumulator = RayToolCallAccumulator()
        accumulator.append(index: 0, id: "a", name: "first", arguments: "{\"x\":")
        XCTAssertThrowsError(try accumulator.finish()) { error in
            guard let failure = error as? RayProviderFailure else {
                return XCTFail("wrong error")
            }
            XCTAssertEqual(failure.kind, .incompleteToolArguments)
        }
    }

    func testHTTPStatusMapping() {
        XCTAssertNil(RayHTTPErrorMapper.failure(status: 200, retryAfter: nil))
        XCTAssertEqual(RayHTTPErrorMapper.failure(status: 401, retryAfter: nil)?.kind, .unauthorized)
        XCTAssertEqual(RayHTTPErrorMapper.failure(status: 403, retryAfter: nil)?.kind, .forbidden)
        XCTAssertEqual(RayHTTPErrorMapper.failure(status: 404, retryAfter: nil)?.kind, .modelUnavailable)
        XCTAssertEqual(RayHTTPErrorMapper.failure(status: 429, retryAfter: "12")?.kind, .rateLimited(retryAfterSeconds: 12))
        XCTAssertEqual(RayHTTPErrorMapper.failure(status: 503, retryAfter: nil)?.kind, .server(status: 503))
    }

    func testNonStreamingResponseParsing() throws {
        let body = """
        {"choices":[{"message":{"content":"hello","tool_calls":[{"id":"call-1","function":{"name":"calculate","arguments":"{\\"expression\\":\\"2+2\\"}"}}]}}],"usage":{"prompt_tokens":10,"completion_tokens":4,"total_tokens":14}}
        """
        let parsed = try RayOpenAIResponseParser.parseCompletion(Data(body.utf8))
        XCTAssertEqual(parsed.text, "hello")
        XCTAssertEqual(parsed.toolCalls.count, 1)
        XCTAssertEqual(parsed.toolCalls[0].arguments.objectValue?["expression"]?.stringValue, "2+2")
        XCTAssertEqual(parsed.usage?.totalTokens, 14)
    }


    func testFullMethodURLWithTrailingSlashIsReducedOnce() throws {
        let url = try RayAPIURL.normalizeBaseURL("https://host.example/gateway/v1/chat/completions/").get()
        XCTAssertEqual(RayAPIURL.chatCompletionsURL(baseURL: url)?.path, "/gateway/v1/chat/completions")
        XCTAssertEqual(RayAPIURL.modelsURL(baseURL: url)?.path, "/gateway/v1/models")
    }

    func testRequestBuilderStreamAndTools() throws {
        let tool = RayToolDefinition(name: "calculate", description: "calc", parameters: RayToolSchema(parameters: []), access: .owner)
        let call = RayToolCall(id: RayToolCallID("c1"), name: "calculate", arguments: .object(["expression": .string("1+1")]))
        let result = RayToolResult(callID: call.id, name: call.name, status: .ok, output: "2", durationMilliseconds: 1)
        let messages: [RayMessage] = [
            RayMessage.user("hi", sequence: RayMessageSequence(0), at: Date()),
            RayMessage.assistant(text: "", toolCalls: [call], reasoning: nil, sequence: RayMessageSequence(1), at: Date()),
            RayMessage.tool(result, sequence: RayMessageSequence(2), at: Date())
        ]

        let streamBody = try RayOpenAIRequestBuilder.body(
            model: "m",
            request: RayModelRequest(messages: messages, tools: [tool], temperature: 0.2, maxOutputTokens: 32, stream: true),
            toolsMode: .enabled,
            stream: true
        )
        let streamJSON = try JSONSerialization.jsonObject(with: streamBody) as? [String: Any]
        XCTAssertEqual(streamJSON?["stream"] as? Bool, true)
        XCTAssertNotNil(streamJSON?["tools"])
        let streamMessages = streamJSON?["messages"] as? [[String: Any]]
        XCTAssertEqual(streamMessages?.count, 3)
        XCTAssertEqual(streamMessages?.last?["role"] as? String, "tool")

        let textBody = try RayOpenAIRequestBuilder.body(
            model: "m",
            request: RayModelRequest(messages: messages, tools: [tool], temperature: nil, maxOutputTokens: nil, stream: false),
            toolsMode: .disabled,
            stream: false
        )
        let textJSON = try JSONSerialization.jsonObject(with: textBody) as? [String: Any]
        XCTAssertNil(textJSON?["stream"])
        XCTAssertNil(textJSON?["tools"])
        let textMessages = textJSON?["messages"] as? [[String: Any]]
        XCTAssertEqual(textMessages?.count, 1, "drop tool results and empty assistant calls together")
        XCTAssertNil((textMessages?.last?["tool_calls"]))
    }

    func testJSONRejectsMissingArgumentsAndTruncatedAnswers() {
        let missing = #"{"choices":[{"message":{"tool_calls":[{"id":"c","function":{"name":"get_device_context"}}]}}]}"#
        let truncated = #"{"choices":[{"finish_reason":"length","message":{"content":"partial"}}]}"#
        for body in [missing, truncated] {
            XCTAssertThrowsError(try RayOpenAIResponseParser.parseCompletion(Data(body.utf8)))
        }
    }

    func testAccumulatorRejectsEmptyArguments() {
        var accumulator = RayToolCallAccumulator()
        accumulator.append(index: 0, id: "c1", name: "calculate", arguments: "")
        XCTAssertThrowsError(try accumulator.finish()) { error in
            XCTAssertEqual((error as? RayProviderFailure)?.kind, .incompleteToolArguments)
        }
    }
    func testModelsParsingEmptyAndMissing() throws {
        let empty = try RayOpenAIResponseParser.parseModels(Data("{\"data\":[]}".utf8))
        XCTAssertTrue(empty.isEmpty)
        XCTAssertThrowsError(try RayOpenAIResponseParser.parseModels(Data("{\"unexpected\":true}".utf8)))
        let list = try RayOpenAIResponseParser.parseModels(Data("{\"data\":[{\"id\":\"vendor/model-x\"}]}".utf8))
        XCTAssertEqual(list.first?.id, "vendor/model-x")
    }
}
