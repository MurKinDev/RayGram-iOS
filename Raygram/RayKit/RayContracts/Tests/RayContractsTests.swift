import XCTest

final class RayContractsTests: XCTestCase {
    func testJSONPreservesLargeIntegers() throws {
        let value = try JSONDecoder().decode(RayJSONValue.self, from: Data("{\"n\":9007199254740993}".utf8))
        XCTAssertEqual(value.objectValue?["n"]?.intValue, 9_007_199_254_740_993)
    }

    func testMessageBlocksKeepOrder() throws {
        let call = RayToolCall(id: RayToolCallID("call-1"), name: "calculate", arguments: .object(["expression": .string("1+1")]))
        let result = RayToolResult(callID: call.id, name: call.name, status: .ok, output: "{\"result\":2}", durationMilliseconds: 3)
        let message = RayMessage.assistant(text: "thinking", toolCalls: [call], reasoning: "because", sequence: RayMessageSequence(4), at: Date(timeIntervalSince1970: 1))
        let tool = RayMessage.tool(result, sequence: RayMessageSequence(5), at: Date(timeIntervalSince1970: 2))
        let encoded = try JSONEncoder().encode([message, tool])
        let decoded = try JSONDecoder().decode([RayMessage].self, from: encoded)
        XCTAssertEqual(decoded.count, 2)
        XCTAssertEqual(decoded[0].blocks.count, 3)
        XCTAssertEqual(decoded[0].toolCalls.first?.id, RayToolCallID("call-1"))
        XCTAssertEqual(decoded[1].toolCallID, RayToolCallID("call-1"))
        XCTAssertEqual(decoded[1].role, .tool)
    }

    func testSchemaRejectsUnknownAndWrongTypes() {
        let schema = RayToolSchema(parameters: [
            RayToolParameter(name: "expression", type: .string, description: "", required: true)
        ])
        XCTAssertEqual(schema.validate(.object(["unexpected": .int(1)])), .failure(.unknownParameter("unexpected")))
        XCTAssertEqual(schema.validate(.object(["expression": .int(1)])), .failure(.wrongType("expression")))
        XCTAssertEqual(schema.validate(.object([:])), .failure(.missingParameter("expression")))
        if case .success = schema.validate(.object(["expression": .string("1+1")])) {
            // expected
        } else {
            XCTFail("valid arguments rejected")
        }
    }

    func testRetentionAndAudienceAreIndependent() {
        let trusted = RayTrustedContext(
            accountID: RayAccountID("a"),
            audience: .ownerPrivate,
            retention: .ephemeral,
            origin: .owner,
            authorization: RayAuthorization(allowedToolNames: [], allowedOrigins: [], allowNetwork: false),
            baseURL: "https://example/v1",
            capabilityGeneration: 1
        )
        XCTAssertEqual(trusted.audience, .ownerPrivate)
        XCTAssertEqual(trusted.retention, .ephemeral)
    }

    func testToolSignatureIsOrderIndependentAndEffectKeysAreNotCallIDs() {
        let first = RayJSONValue.object(["a": .int(1), "b": .string("два")])
        let second = RayJSONValue.object(["b": .string("два"), "a": .int(1)])
        XCTAssertEqual(first.encodedString(), second.encodedString())
        let callA = RayToolCall(id: RayToolCallID("call-a"), name: "calculate", arguments: first)
        let callB = RayToolCall(id: RayToolCallID("call-b"), name: "calculate", arguments: second)
        XCTAssertNotEqual(callA.id, callB.id)
    }
}

extension RayContractsTests {
    func testDefaultTelegramAccessIsClosed() {
        var policy = RayAccessPolicy.standard
        XCTAssertFalse(policy.allowsChat(peerID: 1, isCurrent: true))
        XCTAssertFalse(policy.allowContextTransfer)
        XCTAssertFalse(policy.allowStorage)
        XCTAssertFalse(policy.allowMutatingActions)
        policy.allowedPeerIDs = [1]
        XCTAssertFalse(policy.allowsChat(peerID: 1, isCurrent: true))
        XCTAssertTrue(policy.allowsChat(peerID: 1, isCurrent: false))
    }

    func testEffectKeyHasUnambiguousFields() {
        let first = RayEffectKey(operationID: RayOperationID("a|b"), effectKind: "c", targetBinding: "d", argumentsDigest: "e")
        let second = RayEffectKey(operationID: RayOperationID("a"), effectKind: "b|c", targetBinding: "d", argumentsDigest: "e")
        XCTAssertNotEqual(first.storageKey, second.storageKey)
    }

    func testArgumentDigestUsesExactIDsAndStableOrder() throws {
        let a = try RayArgumentDigest.make(.object(["text": .string("да"), "id": .int(9007199254740993)]))
        let b = try RayArgumentDigest.make(.object(["id": .int(9007199254740993), "text": .string("да")]))
        let c = try RayArgumentDigest.make(.object(["id": .int(9007199254740992), "text": .string("да")]))
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, c)
    }
}

extension RayContractsTests {
    func testMessageRefArraySchemaMatchesRuntimeValidation() throws {
        let parameter = RayToolParameter(name: "refs", type: .array, description: "", required: true, itemType: .string)
        let schema = RayToolSchema(parameters: [parameter])
        let properties = try XCTUnwrap(schema.jsonSchema.objectValue?["properties"]?.objectValue)
        let items = properties["refs"]?.objectValue?["items"]?.objectValue
        XCTAssertEqual(items?["type"], .string("string"))
        XCTAssertNoThrow(try schema.validate(.object(["refs": .array([.string("100:0:1")])])).get())
        XCTAssertThrowsError(try schema.validate(.object(["refs": .array([.int(1)])])).get())
    }
}
