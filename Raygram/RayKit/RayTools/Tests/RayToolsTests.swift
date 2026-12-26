import Foundation
import XCTest
import RayContracts

final class RayToolsTests: XCTestCase {
    private let accountID = RayAccountID("account-test")
    private let sessionID = RaySessionID("session-test")
    private let turnID = RayTurnID("turn-test")
    private let operationID = RayOperationID("op-test")
    private let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

    // MARK: - Fixtures

    private func makeDefinition(
        name: String,
        effectClass: RayEffectClass = .localRead,
        confirmationPolicy: RayConfirmationPolicy = .none,
        timeoutMilliseconds: Int = 10_000,
        parameters: [RayToolParameter] = []
    ) -> RayToolDefinition {
        return RayToolDefinition(
            name: name,
            description: "Test tool \(name)",
            parameters: RayToolSchema(parameters: parameters),
            access: .owner,
            effectClass: effectClass,
            confirmationPolicy: confirmationPolicy,
            timeoutMilliseconds: timeoutMilliseconds
        )
    }

    private func makeSchemaDefinition(
        name: String = "local_echo",
        effectClass: RayEffectClass = .localRead,
        confirmationPolicy: RayConfirmationPolicy = .none
    ) -> RayToolDefinition {
        return self.makeDefinition(
            name: name,
            effectClass: effectClass,
            confirmationPolicy: confirmationPolicy,
            parameters: [
                RayToolParameter(name: "text", type: .string, description: "text", required: true),
                RayToolParameter(name: "count", type: .integer, description: "count", required: false)
            ]
        )
    }

    private func makeAuthorization(allowed: Set<String>) -> RayAuthorization {
        return RayAuthorization(allowedToolNames: allowed, allowedOrigins: [], allowNetwork: true)
    }

    private func makePolicy(
        allowCurrentChat: Bool = false,
        allowedPeerIDs: Set<Int64> = [],
        allowSearchOutsideCurrentChat: Bool = false,
        allowContextTransfer: Bool = false,
        allowMutatingActions: Bool = false,
        allowStorage: Bool = false,
        enabledTools: Set<String> = []
    ) -> RayAccessPolicy {
        return RayAccessPolicy(
            allowCurrentChat: allowCurrentChat,
            allowedPeerIDs: allowedPeerIDs,
            allowSearchOutsideCurrentChat: allowSearchOutsideCurrentChat,
            allowContextTransfer: allowContextTransfer,
            allowMutatingActions: allowMutatingActions,
            allowStorage: allowStorage,
            enabledTools: enabledTools
        )
    }

    private func makeContext(
        authorization: RayAuthorization,
        accessPolicy: RayAccessPolicy = .standard
    ) -> RayToolExecutionContext {
        return RayToolExecutionContext(
            accountID: self.accountID,
            sessionID: self.sessionID,
            turnID: self.turnID,
            operationID: self.operationID,
            model: "test-model",
            messageCount: 2,
            iteration: 1,
            authorization: authorization,
            accessPolicy: accessPolicy,
            now: self.baseDate,
            timeZone: TimeZone(identifier: "UTC") ?? TimeZone.current,
            locale: Locale(identifier: "en_US_POSIX")
        )
    }

    private func makeCall(id: String = "call-1", name: String, arguments: RayJSONValue) -> RayToolCall {
        return RayToolCall(id: RayToolCallID(id), name: name, arguments: arguments)
    }

    private func makePreview(
        chatTitle: String? = "Preview Chat",
        recipientName: String? = "Recipient",
        fullText: String? = "secret full text",
        targetBinding: String = "peer:42"
    ) -> RayToolPreview {
        return RayToolPreview(
            accountID: self.accountID.rawValue,
            recipientName: recipientName,
            recipientDescription: nil,
            chatTitle: chatTitle,
            threadTitle: nil,
            replyToDescription: nil,
            fullText: fullText,
            consequences: "changes state",
            targetBinding: targetBinding,
            sourceDescription: nil,
            isEditable: true,
            isRepeatWarning: false
        )
    }

    private func makeMessage(sequence: Int64, role: RayRole, blocks: [RayContentBlock]) -> RayMessage {
        return RayMessage(
            sequence: RayMessageSequence(sequence),
            role: role,
            blocks: blocks,
            createdAt: self.baseDate
        )
    }

    private func assertReceipt(_ actual: RayEffectReceipt?, _ expected: RayEffectReceipt, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual, Optional(expected), file: file, line: line)
    }

    private func assertFailure(_ actual: RayToolPreflightFailure?, _ expected: RayToolPreflightFailure, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual, Optional(expected), file: file, line: line)
    }

    // MARK: - Policy

    func testPolicyHidesTelegramToolsWithoutContextTransfer() {
        let tgRead = self.makeDefinition(name: "tg_read_messages")
        let local = self.makeDefinition(name: "local_time")
        let authorization = self.makeAuthorization(allowed: ["tg_read_messages", "local_time"])
        let policy = self.makePolicy(allowCurrentChat: true, allowSearchOutsideCurrentChat: true, allowContextTransfer: false)

        XCTAssertFalse(RayToolPolicy.canUseTelegramTools(policy, servicesAvailable: true))
        XCTAssertFalse(RayToolPolicy.isOffered(tgRead, authorization: authorization, accessPolicy: policy, servicesAvailable: true))
        XCTAssertTrue(RayToolPolicy.isOffered(local, authorization: authorization, accessPolicy: policy, servicesAvailable: true))

        let offered = RayToolPolicy.offeredDefinitions([tgRead, local], authorization: authorization, accessPolicy: policy, servicesAvailable: true)
        XCTAssertEqual(offered.map { $0.name }, ["local_time"])
    }

    func testPolicyHidesTelegramToolsWithoutScope() {
        let tgRead = self.makeDefinition(name: "tg_read_messages")
        let authorization = self.makeAuthorization(allowed: ["tg_read_messages"])

        let noScope = self.makePolicy(allowCurrentChat: false, allowedPeerIDs: [], allowSearchOutsideCurrentChat: false, allowContextTransfer: true)
        XCTAssertFalse(RayToolPolicy.telegramScopeGranted(noScope))
        XCTAssertFalse(RayToolPolicy.isOffered(tgRead, authorization: authorization, accessPolicy: noScope, servicesAvailable: true))
        XCTAssertTrue(RayToolPolicy.offeredDefinitions([tgRead], authorization: authorization, accessPolicy: noScope, servicesAvailable: true).isEmpty)

        let peerScope = self.makePolicy(allowedPeerIDs: [123], allowContextTransfer: true)
        XCTAssertTrue(RayToolPolicy.telegramScopeGranted(peerScope))
        XCTAssertTrue(RayToolPolicy.isOffered(tgRead, authorization: authorization, accessPolicy: peerScope, servicesAvailable: true))
        XCTAssertFalse(RayToolPolicy.isOffered(tgRead, authorization: authorization, accessPolicy: peerScope, servicesAvailable: false))
        XCTAssertFalse(RayToolPolicy.canUseTelegramTools(peerScope, servicesAvailable: false))

        let searchScope = self.makePolicy(allowSearchOutsideCurrentChat: true, allowContextTransfer: true)
        XCTAssertTrue(RayToolPolicy.telegramScopeGranted(searchScope))
        XCTAssertTrue(RayToolPolicy.isOffered(tgRead, authorization: authorization, accessPolicy: searchScope, servicesAvailable: true))

        let currentChatScope = self.makePolicy(allowCurrentChat: true, allowContextTransfer: true)
        XCTAssertTrue(RayToolPolicy.telegramScopeGranted(currentChatScope))
        XCTAssertTrue(RayToolPolicy.isOffered(tgRead, authorization: authorization, accessPolicy: currentChatScope, servicesAvailable: true))
    }

    func testPolicyHidesMutatingToolsWhenDisallowedOrServicesUnavailable() {
        let mutation = self.makeDefinition(name: "local_write", effectClass: .storageWrite)
        let confirmedRead = self.makeDefinition(name: "local_confirmed_read", effectClass: .localRead, confirmationPolicy: .always)
        let authorization = self.makeAuthorization(allowed: ["local_write", "local_confirmed_read"])
        let noMutation = self.makePolicy(allowMutatingActions: false)
        let yesMutation = self.makePolicy(allowMutatingActions: true)

        XCTAssertTrue(RayToolPolicy.isMutation(mutation))
        XCTAssertTrue(RayToolPolicy.requiresApproval(mutation))
        XCTAssertTrue(RayToolPolicy.isMutation(confirmedRead))
        XCTAssertTrue(RayToolPolicy.requiresApproval(confirmedRead))

        XCTAssertFalse(RayToolPolicy.canUseMutations(yesMutation, servicesAvailable: false))
        XCTAssertTrue(RayToolPolicy.canUseMutations(yesMutation, servicesAvailable: true))
        XCTAssertFalse(RayToolPolicy.isOffered(mutation, authorization: authorization, accessPolicy: noMutation, servicesAvailable: true))
        XCTAssertFalse(RayToolPolicy.isOffered(mutation, authorization: authorization, accessPolicy: yesMutation, servicesAvailable: false))
        XCTAssertFalse(RayToolPolicy.isOffered(confirmedRead, authorization: authorization, accessPolicy: yesMutation, servicesAvailable: false))
        XCTAssertTrue(RayToolPolicy.isOffered(mutation, authorization: authorization, accessPolicy: yesMutation, servicesAvailable: true))

        let offered = RayToolPolicy.offeredDefinitions([mutation, confirmedRead], authorization: authorization, accessPolicy: yesMutation, servicesAvailable: true)
        XCTAssertEqual(offered.map { $0.name }, ["local_confirmed_read", "local_write"])
    }

    func testPolicyKeepsLocalReadToolsWithoutServices() {
        let read = self.makeDefinition(name: "local_time")
        let authorization = self.makeAuthorization(allowed: ["local_time"])
        let policy = self.makePolicy()

        XCTAssertFalse(RayToolPolicy.isMutation(read))
        XCTAssertFalse(RayToolPolicy.requiresApproval(read))
        XCTAssertFalse(RayToolPolicy.canUseTelegramTools(policy, servicesAvailable: false))
        XCTAssertTrue(RayToolPolicy.isOffered(read, authorization: authorization, accessPolicy: policy, servicesAvailable: false))
        XCTAssertEqual(RayToolPolicy.offeredDefinitions([read], authorization: authorization, accessPolicy: policy, servicesAvailable: false).map { $0.name }, ["local_time"])
    }

    func testPolicyEnabledToolsAndAuthorizationFilter() {
        let alpha = self.makeDefinition(name: "alpha")
        let beta = self.makeDefinition(name: "beta")
        let tg = self.makeDefinition(name: "tg_alpha")
        let both = self.makeAuthorization(allowed: ["alpha", "beta", "tg_alpha"])
        let onlyAlpha = self.makeAuthorization(allowed: ["alpha"])

        let enabledAlpha = self.makePolicy(allowCurrentChat: true, allowContextTransfer: true, enabledTools: ["alpha"])
        XCTAssertTrue(enabledAlpha.allowsTool("alpha"))
        XCTAssertFalse(enabledAlpha.allowsTool("beta"))
        XCTAssertFalse(RayToolPolicy.isOffered(beta, authorization: both, accessPolicy: enabledAlpha, servicesAvailable: true))
        XCTAssertTrue(RayToolPolicy.isOffered(alpha, authorization: both, accessPolicy: enabledAlpha, servicesAvailable: true))
        XCTAssertFalse(RayToolPolicy.isOffered(tg, authorization: both, accessPolicy: enabledAlpha, servicesAvailable: true))

        let offered = RayToolPolicy.offeredDefinitions([beta, alpha, tg], authorization: both, accessPolicy: enabledAlpha, servicesAvailable: true)
        XCTAssertEqual(offered.map { $0.name }, ["alpha"])

        let authOffered = RayToolPolicy.offeredDefinitions([beta, alpha], authorization: onlyAlpha, accessPolicy: self.makePolicy(), servicesAvailable: true)
        XCTAssertEqual(authOffered.map { $0.name }, ["alpha"])
    }

    // MARK: - Validator

    func testValidatorSchemaRejectsMissingUnknownAndWrongType() {
        let definition = self.makeSchemaDefinition()
        let cases: [(RayJSONValue, RayToolPreflightFailure)] = [
            (.object([:]), .invalidArguments("invalid arguments: missing parameter: text")),
            (.object(["text": .string("ok"), "extra": .int(1)]), .invalidArguments("invalid arguments: unknown parameter: extra")),
            (.object(["text": .int(5)]), .invalidArguments("invalid arguments: wrong type for parameter: text")),
            (.string("not-an-object"), .invalidArguments("invalid arguments: arguments must be a JSON object"))
        ]
        for item in cases {
            let result = RayToolValidator.validateSchema(item.0, definition: definition)
            switch result {
            case .success:
                XCTFail("expected schema validation to fail")
            case let .failure(failure):
                XCTAssertEqual(failure, item.1)
                XCTAssertEqual(failure.status, .error)
                XCTAssertEqual(failure.message, item.1.message)
            }
        }

        let valid = RayToolValidator.validateSchema(.object(["text": .string("ok")]), definition: definition)
        switch valid {
        case let .success(object):
            XCTAssertEqual(object["text"], RayJSONValue.string("ok"))
        case .failure:
            XCTFail("expected valid arguments")
        }
    }

    func testValidatorRejectsOversizedArguments() {
        let definition = self.makeSchemaDefinition()
        let limits = RayToolLimits(maxArgumentCharacters: 24, defaultTimeoutMilliseconds: 1_000, maxTimeoutMilliseconds: 2_000)
        let arguments: RayJSONValue = .object(["text": .string(String(repeating: "a", count: 64))])

        let result = RayToolValidator.validateSchema(arguments, definition: definition, limits: limits)
        switch result {
        case .success:
            XCTFail("expected oversized arguments to be rejected")
        case let .failure(failure):
            XCTAssertEqual(failure, RayToolPreflightFailure.invalidArguments("arguments exceed size limit"))
            XCTAssertEqual(failure.status, .error)
        }
    }

    func testValidatorTimeoutLimits() {
        let limits = RayToolLimits(maxArgumentCharacters: 100, defaultTimeoutMilliseconds: 5_000, maxTimeoutMilliseconds: 20_000)
        XCTAssertEqual(RayToolValidator.timeoutMilliseconds(for: self.makeDefinition(name: "a", timeoutMilliseconds: 10_000), limits: limits), 10_000)
        XCTAssertEqual(RayToolValidator.timeoutMilliseconds(for: self.makeDefinition(name: "a", timeoutMilliseconds: 50_000), limits: limits), 20_000)
        XCTAssertEqual(RayToolValidator.timeoutMilliseconds(for: self.makeDefinition(name: "a", timeoutMilliseconds: 0), limits: limits), 5_000)

        let tiny = RayToolLimits(maxArgumentCharacters: 100, defaultTimeoutMilliseconds: 0, maxTimeoutMilliseconds: 0)
        XCTAssertEqual(RayToolValidator.timeoutMilliseconds(for: self.makeDefinition(name: "a", timeoutMilliseconds: 10_000), limits: tiny), 1)
        XCTAssertEqual(RayToolValidator.timeoutMilliseconds(for: self.makeDefinition(name: "a", timeoutMilliseconds: 0), limits: tiny), 1)
    }

    func testPreflightDeniesUnauthorizedTool() async {
        let definition = self.makeSchemaDefinition(name: "local_echo")
        let tool = StubReadTool(definition: definition)
        let call = self.makeCall(name: "local_echo", arguments: .object(["text": .string("hi")]))
        let context = self.makeContext(authorization: self.makeAuthorization(allowed: []))

        let preflight = await RayToolValidator.preflight(call: call, tool: tool, context: context, accessPolicy: self.makePolicy(), servicesAvailable: true)
        XCTAssertFalse(preflight.isExecutable)
        self.assertFailure(preflight.failure, .denied("tool is not allowed by the authorization"))
        XCTAssertEqual(preflight.call, call)
        XCTAssertEqual(preflight.definition, definition)
        XCTAssertEqual(preflight.arguments, call.arguments)
        XCTAssertFalse(preflight.requiresApproval)
        XCTAssertNil(preflight.preview)
        XCTAssertNil(preflight.targetBinding)
        XCTAssertEqual(preflight.argumentsDigest, (try? RayArgumentDigest.make(call.arguments)) ?? "")

        let result = preflight.failureResult()
        XCTAssertEqual(result?.callID, call.id)
        XCTAssertEqual(result?.name, call.name)
        XCTAssertEqual(result?.status, RayToolResultStatus.denied)
        XCTAssertEqual(result?.output, "tool is not allowed by the authorization")
        XCTAssertEqual(result?.durationMilliseconds, 0)
    }

    func testPreflightDeniesToolDisabledByPolicy() async {
        let definition = self.makeSchemaDefinition(name: "local_echo")
        let tool = StubReadTool(definition: definition)
        let call = self.makeCall(name: "local_echo", arguments: .object(["text": .string("hi")]))
        let context = self.makeContext(authorization: self.makeAuthorization(allowed: ["local_echo"]))

        let preflight = await RayToolValidator.preflight(call: call, tool: tool, context: context, accessPolicy: self.makePolicy(enabledTools: ["other_tool"]), servicesAvailable: true)
        XCTAssertFalse(preflight.isExecutable)
        self.assertFailure(preflight.failure, .denied("tool is disabled by the access policy"))
        XCTAssertEqual(preflight.failureResult()?.status, RayToolResultStatus.denied)
    }

    func testPreflightEnforcesTelegramPolicy() async {
        let definition = self.makeSchemaDefinition(name: "tg_read_messages")
        let tool = StubReadTool(definition: definition)
        let call = self.makeCall(name: "tg_read_messages", arguments: .object(["text": .string("hi")]))
        let authorization = self.makeAuthorization(allowed: ["tg_read_messages"])
        let context = self.makeContext(authorization: authorization)

        let noScope = self.makePolicy(allowCurrentChat: false, allowedPeerIDs: [], allowSearchOutsideCurrentChat: false, allowContextTransfer: true)
        let noScopePreflight = await RayToolValidator.preflight(call: call, tool: tool, context: context, accessPolicy: noScope, servicesAvailable: true)
        XCTAssertFalse(noScopePreflight.isExecutable)
        self.assertFailure(noScopePreflight.failure, .denied("Telegram access is not granted"))

        let noTransfer = self.makePolicy(allowCurrentChat: true, allowContextTransfer: false)
        let noTransferPreflight = await RayToolValidator.preflight(call: call, tool: tool, context: context, accessPolicy: noTransfer, servicesAvailable: true)
        XCTAssertFalse(noTransferPreflight.isExecutable)
        self.assertFailure(noTransferPreflight.failure, .denied("context transfer is disabled"))

        let allowed = self.makePolicy(allowCurrentChat: true, allowContextTransfer: true)
        let allowedPreflight = await RayToolValidator.preflight(call: call, tool: tool, context: context, accessPolicy: allowed, servicesAvailable: true)
        XCTAssertTrue(allowedPreflight.isExecutable)
        XCTAssertNil(allowedPreflight.failure)
        XCTAssertFalse(allowedPreflight.requiresApproval)
        XCTAssertNil(allowedPreflight.preview)
        XCTAssertNil(allowedPreflight.targetBinding)
        XCTAssertNil(allowedPreflight.failureResult())
    }

    func testPreflightBlocksMutationWithoutPreviewableTool() async {
        let definition = self.makeSchemaDefinition(name: "local_mutate", effectClass: .storageWrite)
        let tool = NonPreviewableMutationTool(definition: definition)
        let call = self.makeCall(name: "local_mutate", arguments: .object(["text": .string("hi")]))
        let context = self.makeContext(authorization: self.makeAuthorization(allowed: ["local_mutate"]))
        let allowedPolicy = self.makePolicy(allowMutatingActions: true)

        let noServices = await RayToolValidator.preflight(call: call, tool: tool, context: context, accessPolicy: allowedPolicy, servicesAvailable: false)
        XCTAssertFalse(noServices.isExecutable)
        self.assertFailure(noServices.failure, .denied("actions are disabled without run services"))

        let noMutations = await RayToolValidator.preflight(call: call, tool: tool, context: context, accessPolicy: self.makePolicy(allowMutatingActions: false), servicesAvailable: true)
        XCTAssertFalse(noMutations.isExecutable)
        self.assertFailure(noMutations.failure, .denied("actions are not allowed by the access policy"))

        let blocked = await RayToolValidator.preflight(call: call, tool: tool, context: context, accessPolicy: allowedPolicy, servicesAvailable: true)
        XCTAssertFalse(blocked.isExecutable)
        self.assertFailure(blocked.failure, .blocked("the action has no safe preview"))
        XCTAssertEqual(blocked.failure?.status, RayToolResultStatus.denied)
        XCTAssertEqual(blocked.failureResult()?.status, RayToolResultStatus.denied)
        XCTAssertEqual(blocked.failureResult()?.output, "the action has no safe preview")
    }

    func testPreflightBlocksUnavailablePreviewAndMissingTargetBinding() async {
        let definition = self.makeSchemaDefinition(name: "local_send", effectClass: .messageSend)
        let call = self.makeCall(name: "local_send", arguments: .object(["text": .string("hello")]))
        let context = self.makeContext(authorization: self.makeAuthorization(allowed: ["local_send"]))
        let policy = self.makePolicy(allowMutatingActions: true)

        let nilCounter = ExecuteCounter()
        let nilPreviewTool = PreviewableStubTool(definition: definition, previewResult: nil, counter: nilCounter)
        let nilPreflight = await RayToolValidator.preflight(call: call, tool: nilPreviewTool, context: context, accessPolicy: policy, servicesAvailable: true)
        XCTAssertFalse(nilPreflight.isExecutable)
        self.assertFailure(nilPreflight.failure, .blocked("the preview is unavailable"))
        XCTAssertNil(nilPreflight.preview)
        XCTAssertNil(nilPreflight.targetBinding)
        XCTAssertEqual(nilCounter.count, 0)

        let emptyCounter = ExecuteCounter()
        let emptyPreviewTool = PreviewableStubTool(definition: definition, previewResult: self.makePreview(targetBinding: ""), counter: emptyCounter)
        let emptyPreflight = await RayToolValidator.preflight(call: call, tool: emptyPreviewTool, context: context, accessPolicy: policy, servicesAvailable: true)
        XCTAssertFalse(emptyPreflight.isExecutable)
        self.assertFailure(emptyPreflight.failure, .blocked("the preview has no target binding"))
        XCTAssertEqual(emptyCounter.count, 0)
    }

    func testPreflightAcceptsPreviewableMutationWithoutExecuting() async {
        let definition = self.makeSchemaDefinition(name: "local_send", effectClass: .messageSend)
        let preview = self.makePreview(chatTitle: "Chat", recipientName: "Alice", fullText: "hello", targetBinding: "peer:42")
        let counter = ExecuteCounter()
        let tool = PreviewableStubTool(definition: definition, previewResult: preview, counter: counter)
        let arguments: RayJSONValue = .object(["text": .string("hello"), "count": .int(2)])
        let call = self.makeCall(id: "call-send", name: "local_send", arguments: arguments)
        let context = self.makeContext(authorization: self.makeAuthorization(allowed: ["local_send"]))
        let policy = self.makePolicy(allowMutatingActions: true)

        let preflight = await RayToolValidator.preflight(call: call, tool: tool, context: context, accessPolicy: policy, servicesAvailable: true)
        XCTAssertTrue(preflight.isExecutable)
        XCTAssertNil(preflight.failure)
        XCTAssertTrue(preflight.requiresApproval)
        XCTAssertEqual(preflight.preview, preview)
        XCTAssertEqual(preflight.targetBinding, "peer:42")
        XCTAssertEqual(preflight.arguments, arguments)
        XCTAssertEqual(preflight.argumentsDigest, (try? RayArgumentDigest.make(arguments)) ?? "")
        XCTAssertNil(preflight.failureResult())
        XCTAssertEqual(counter.count, 0)
    }

    func testPreflightAcceptsLocalReadWithoutApproval() async {
        let definition = self.makeSchemaDefinition(name: "local_echo")
        let counter = ExecuteCounter()
        let tool = PreviewableStubTool(definition: definition, previewResult: self.makePreview(), counter: counter)
        let arguments: RayJSONValue = .object(["text": .string("hi")])
        let call = self.makeCall(id: "call-read", name: "local_echo", arguments: arguments)
        let context = self.makeContext(authorization: self.makeAuthorization(allowed: ["local_echo"]))

        let preflight = await RayToolValidator.preflight(call: call, tool: tool, context: context, accessPolicy: self.makePolicy(), servicesAvailable: false)
        XCTAssertTrue(preflight.isExecutable)
        XCTAssertNil(preflight.failure)
        XCTAssertFalse(preflight.requiresApproval)
        XCTAssertNil(preflight.preview)
        XCTAssertNil(preflight.targetBinding)
        XCTAssertEqual(preflight.argumentsDigest, (try? RayArgumentDigest.make(arguments)) ?? "")
        XCTAssertNil(preflight.failureResult())
        XCTAssertEqual(counter.count, 0)
    }

    func testPreflightReturnsSchemaFailure() async {
        let definition = self.makeSchemaDefinition(name: "local_echo")
        let tool = StubReadTool(definition: definition)
        let call = self.makeCall(name: "local_echo", arguments: .object([:]))
        let context = self.makeContext(authorization: self.makeAuthorization(allowed: ["local_echo"]))

        let preflight = await RayToolValidator.preflight(call: call, tool: tool, context: context, accessPolicy: self.makePolicy(), servicesAvailable: true)
        XCTAssertFalse(preflight.isExecutable)
        self.assertFailure(preflight.failure, .invalidArguments("invalid arguments: missing parameter: text"))
        XCTAssertEqual(preflight.failureResult()?.status, RayToolResultStatus.error)
        XCTAssertEqual(preflight.failureResult()?.output, "invalid arguments: missing parameter: text")
        XCTAssertEqual(preflight.call, call)
        XCTAssertEqual(preflight.definition, definition)
        XCTAssertEqual(preflight.arguments, call.arguments)
    }

    // MARK: - Journal helpers

    func testJournalReceiptMappings() {
        self.assertReceipt(RayToolJournalSupport.receipt(for: .ok, effectClass: .localRead, executed: true), .readCompleted)
        self.assertReceipt(RayToolJournalSupport.receipt(for: .ok, effectClass: .messageSend, executed: true, output: "{\"status\":\"sent\"}"), .mutationCommitted)
        self.assertReceipt(RayToolJournalSupport.receipt(for: .ok, effectClass: .externalEffect, executed: true), .mutationCommitted)
        self.assertReceipt(RayToolJournalSupport.receipt(for: .ok, effectClass: .messageSend, executed: true, output: "{\"status\":\"unknown\"}"), .uncertain)
        self.assertReceipt(RayToolJournalSupport.receipt(for: .ok, effectClass: .draftChange, executed: true, output: "{\"uncertain\":true}"), .uncertain)
        self.assertReceipt(RayToolJournalSupport.receipt(for: .ok, effectClass: .messageSend, executed: true, output: "{\"uncertain\":false}"), .mutationCommitted)

        let failingStatuses: [RayToolResultStatus] = [.error, .timeout, .interrupted]
        for status in failingStatuses {
            self.assertReceipt(RayToolJournalSupport.receipt(for: status, effectClass: .messageSend, executed: true), .uncertain)
            self.assertReceipt(RayToolJournalSupport.receipt(for: status, effectClass: .localRead, executed: true), .failedNoEffect)
        }

        self.assertReceipt(RayToolJournalSupport.receipt(for: .denied, effectClass: .messageSend, executed: true), .failedNoEffect)
        self.assertReceipt(RayToolJournalSupport.receipt(for: .unavailable, effectClass: .messageSend, executed: true), .failedNoEffect)
        XCTAssertNil(RayToolJournalSupport.receipt(for: .started, effectClass: .localRead, executed: true))
        XCTAssertNil(RayToolJournalSupport.receipt(for: .started, effectClass: .messageSend, executed: true))

        self.assertReceipt(RayToolJournalSupport.receipt(for: .ok, effectClass: .localRead, executed: false), .notStarted)
        self.assertReceipt(RayToolJournalSupport.receipt(for: .started, effectClass: .messageSend, executed: false), .notStarted)
        self.assertReceipt(RayToolJournalSupport.receipt(for: .denied, effectClass: .messageSend, executed: false), .notStarted)
    }

    func testJournalOutputIndicatesUncertain() {
        XCTAssertTrue(RayToolJournalSupport.outputIndicatesUncertain("{\"status\":\"unknown\"}"))
        XCTAssertTrue(RayToolJournalSupport.outputIndicatesUncertain("{\"uncertain\":true}"))
        XCTAssertTrue(RayToolJournalSupport.outputIndicatesUncertain(" {\"status\": \"unknown\", \"extra\": 1} "))
        XCTAssertFalse(RayToolJournalSupport.outputIndicatesUncertain("{\"status\":\"sent\"}"))
        XCTAssertFalse(RayToolJournalSupport.outputIndicatesUncertain("{\"uncertain\":false}"))
        XCTAssertFalse(RayToolJournalSupport.outputIndicatesUncertain("{\"status\":5}"))
        XCTAssertFalse(RayToolJournalSupport.outputIndicatesUncertain("not json"))
        XCTAssertFalse(RayToolJournalSupport.outputIndicatesUncertain("[]"))
    }

    func testJournalEffectKeyAndBindingFields() {
        let definition = self.makeDefinition(name: "tg_send_message", effectClass: .messageSend)
        let key = RayToolJournalSupport.effectKey(
            operationID: self.operationID,
            definition: definition,
            targetBinding: "peer:42",
            argumentsDigest: "digest-abc"
        )
        XCTAssertEqual(key.operationID, self.operationID)
        XCTAssertEqual(key.effectKind, "tg_send_message")
        XCTAssertEqual(key.targetBinding, "peer:42")
        XCTAssertEqual(key.argumentsDigest, "digest-abc")

        let binding = RayToolJournalSupport.approvalBinding(
            accountID: self.accountID,
            accountGeneration: 7,
            sessionID: self.sessionID,
            turnID: self.turnID,
            toolCallID: RayToolCallID("call-9"),
            operationID: self.operationID,
            definition: definition,
            targetBinding: "peer:42",
            argumentsDigest: "digest-abc",
            turnStateVersion: 3
        )
        XCTAssertEqual(binding.accountID, self.accountID)
        XCTAssertEqual(binding.accountGeneration, 7)
        XCTAssertEqual(binding.sessionID, self.sessionID)
        XCTAssertEqual(binding.turnID, self.turnID)
        XCTAssertEqual(binding.toolCallID, RayToolCallID("call-9"))
        XCTAssertEqual(binding.operationID, self.operationID)
        XCTAssertEqual(binding.effectClass, .messageSend)
        XCTAssertEqual(binding.effectKind, "tg_send_message")
        XCTAssertEqual(binding.targetBinding, "peer:42")
        XCTAssertEqual(binding.argumentsDigest, "digest-abc")
        XCTAssertEqual(binding.turnStateVersion, 3)
    }

    func testJournalEntryAndStatusMapping() {
        let definition = self.makeDefinition(name: "local_echo", effectClass: .localRead)
        let key = RayEffectKey(operationID: self.operationID, effectKind: "local_echo", targetBinding: "local", argumentsDigest: "d")
        let approvalID = RayApprovalID("approval-1")
        let startedAt = Date(timeIntervalSince1970: 1_000)
        let finishedAt = Date(timeIntervalSince1970: 1_005)

        let entry = RayToolJournalSupport.makeJournalEntry(
            callID: RayToolCallID("call-1"),
            sessionID: self.sessionID,
            turnID: self.turnID,
            iteration: 2,
            definition: definition,
            operationID: self.operationID,
            argumentsDigest: "d",
            effectKey: key,
            status: .ok,
            receipt: .readCompleted,
            approvalID: approvalID,
            startedAt: startedAt,
            finishedAt: finishedAt
        )
        XCTAssertEqual(entry.callID, RayToolCallID("call-1"))
        XCTAssertEqual(entry.sessionID, self.sessionID)
        XCTAssertEqual(entry.turnID, self.turnID)
        XCTAssertEqual(entry.iteration, 2)
        XCTAssertEqual(entry.name, "local_echo")
        XCTAssertEqual(entry.operationID, self.operationID)
        XCTAssertEqual(entry.argumentsDigest, "d")
        XCTAssertEqual(entry.effectClass, .localRead)
        XCTAssertEqual(entry.effectKey, key)
        XCTAssertEqual(entry.status, .ok)
        XCTAssertEqual(entry.receipt, RayEffectReceipt.readCompleted)
        XCTAssertEqual(entry.approvalID, approvalID)
        XCTAssertEqual(entry.startedAt, startedAt)
        XCTAssertEqual(entry.finishedAt, finishedAt)

        XCTAssertEqual(RayToolJournalSupport.journalStatus(for: .started), .started)
        XCTAssertEqual(RayToolJournalSupport.journalStatus(for: .ok), .ok)
        XCTAssertEqual(RayToolJournalSupport.journalStatus(for: .error), .error)
        XCTAssertEqual(RayToolJournalSupport.journalStatus(for: .timeout), .timeout)
        XCTAssertEqual(RayToolJournalSupport.journalStatus(for: .denied), .denied)
        XCTAssertEqual(RayToolJournalSupport.journalStatus(for: .unavailable), .unavailable)
        XCTAssertEqual(RayToolJournalSupport.journalStatus(for: .interrupted), .interrupted)
    }

    func testApprovalRecordStoresContentOnlyWhenAllowed() {
        let definition = self.makeDefinition(name: "tg_send_message", effectClass: .messageSend)
        let preview = self.makePreview(chatTitle: "Secret Chat", recipientName: "Alice", fullText: "secret full text", targetBinding: "peer:42")
        let arguments: RayJSONValue = .object(["text": .string("secret full text")])
        let binding = RayToolJournalSupport.approvalBinding(
            accountID: self.accountID,
            accountGeneration: 1,
            sessionID: self.sessionID,
            turnID: self.turnID,
            toolCallID: RayToolCallID("call-1"),
            operationID: self.operationID,
            definition: definition,
            targetBinding: "peer:42",
            argumentsDigest: "digest",
            turnStateVersion: 1
        )
        let approvalID = RayApprovalID("approval-1")
        let createdAt = Date(timeIntervalSince1970: 2_000)
        let deadline = Date(timeIntervalSince1970: 2_060)
        let storageAllowed = self.makePolicy(allowStorage: true)
        let storageDenied = self.makePolicy(allowStorage: false)

        XCTAssertTrue(RayToolJournalSupport.canStoreContent(retention: .persistent, accessPolicy: storageAllowed))
        XCTAssertTrue(RayToolJournalSupport.canStoreContent(retention: .session, accessPolicy: storageAllowed))
        XCTAssertFalse(RayToolJournalSupport.canStoreContent(retention: .ephemeral, accessPolicy: storageAllowed))
        XCTAssertFalse(RayToolJournalSupport.canStoreContent(retention: .persistent, accessPolicy: storageDenied))

        let allowedSubject = RayToolJournalSupport.subject(for: definition, preview: preview, contentAllowed: true)
        XCTAssertEqual(allowedSubject, "tg_send_message → Secret Chat")
        XCTAssertFalse(allowedSubject.contains("secret full text"))

        let storedRecord = RayToolJournalSupport.makeApprovalRecord(
            id: approvalID,
            binding: binding,
            preview: preview,
            arguments: arguments,
            subject: allowedSubject,
            createdAt: createdAt,
            deadline: deadline,
            retention: .persistent,
            accessPolicy: storageAllowed
        )
        XCTAssertEqual(storedRecord.id, approvalID)
        XCTAssertEqual(storedRecord.binding, binding)
        XCTAssertEqual(storedRecord.subject, allowedSubject)
        XCTAssertEqual(storedRecord.preview, preview)
        XCTAssertEqual(storedRecord.arguments, arguments)
        XCTAssertEqual(storedRecord.state, .pending)
        XCTAssertEqual(storedRecord.version, 1)
        XCTAssertEqual(storedRecord.createdAt, createdAt)
        XCTAssertEqual(storedRecord.deadline, deadline)

        let redactedSubject = RayToolJournalSupport.subject(for: definition, preview: preview, contentAllowed: false)
        XCTAssertEqual(redactedSubject, "tg_send_message")
        XCTAssertFalse(redactedSubject.contains("secret full text"))

        let ephemeralRecord = RayToolJournalSupport.makeApprovalRecord(
            id: approvalID,
            binding: binding,
            preview: preview,
            arguments: arguments,
            subject: redactedSubject,
            createdAt: createdAt,
            deadline: deadline,
            retention: .ephemeral,
            accessPolicy: storageAllowed
        )
        XCTAssertNil(ephemeralRecord.preview)
        XCTAssertNil(ephemeralRecord.arguments)
        XCTAssertEqual(ephemeralRecord.subject, "tg_send_message")
        XCTAssertEqual(ephemeralRecord.state, .pending)
        XCTAssertEqual(ephemeralRecord.version, 1)

        let noStorageRecord = RayToolJournalSupport.makeApprovalRecord(
            id: approvalID,
            binding: binding,
            preview: preview,
            arguments: arguments,
            subject: redactedSubject,
            createdAt: createdAt,
            deadline: deadline,
            retention: .persistent,
            accessPolicy: storageDenied
        )
        XCTAssertNil(noStorageRecord.preview)
        XCTAssertNil(noStorageRecord.arguments)
        XCTAssertEqual(noStorageRecord.subject, "tg_send_message")
        XCTAssertFalse(noStorageRecord.subject.contains("secret full text"))

        let card = RayToolJournalSupport.approvalCard(from: ephemeralRecord, preview: preview, isEditable: true)
        XCTAssertEqual(card.id, ephemeralRecord.id)
        XCTAssertEqual(card.binding, ephemeralRecord.binding)
        XCTAssertEqual(card.subject, ephemeralRecord.subject)
        XCTAssertEqual(card.preview, preview)
        XCTAssertEqual(card.createdAt, ephemeralRecord.createdAt)
        XCTAssertEqual(card.deadline, ephemeralRecord.deadline)
        XCTAssertEqual(card.version, ephemeralRecord.version)
        XCTAssertTrue(card.isEditable)

        let nonEditableCard = RayToolJournalSupport.approvalCard(from: storedRecord, preview: nil, isEditable: false)
        XCTAssertNil(nonEditableCard.preview)
        XCTAssertFalse(nonEditableCard.isEditable)

        let recipientOnlyPreview = self.makePreview(chatTitle: nil, recipientName: "Bob", fullText: "private body", targetBinding: "peer:7")
        XCTAssertEqual(RayToolJournalSupport.subject(for: definition, preview: recipientOnlyPreview, contentAllowed: true), "tg_send_message → Bob")
        XCTAssertFalse(RayToolJournalSupport.subject(for: definition, preview: recipientOnlyPreview, contentAllowed: false).contains("Bob"))

        let emptyNamesPreview = self.makePreview(chatTitle: "", recipientName: "", fullText: "private body", targetBinding: "peer:7")
        XCTAssertEqual(RayToolJournalSupport.subject(for: definition, preview: emptyNamesPreview, contentAllowed: true), "tg_send_message")
        XCTAssertEqual(RayToolJournalSupport.subject(for: definition, preview: nil, contentAllowed: true), "tg_send_message")
    }

    // MARK: - History sanitizer

    func testHistorySanitizerRemovesTelegramArtifactsAndKeepsNormalPairs() {
        let tgCall = RayToolCall(id: RayToolCallID("tg-call-1"), name: "tg_search", arguments: .object([:]))
        let normalCall = RayToolCall(id: RayToolCallID("normal-call-1"), name: "local_read", arguments: .object([:]))
        let tgOnlyCall = RayToolCall(id: RayToolCallID("tg-call-2"), name: "tg_send", arguments: .object([:]))
        let tgResult = RayToolResult(callID: RayToolCallID("tg-call-1"), name: "tg_search", status: .ok, output: "{}", durationMilliseconds: 1)
        let normalResult = RayToolResult(callID: RayToolCallID("normal-call-1"), name: "local_read", status: .ok, output: "{}", durationMilliseconds: 2)
        let tgOnlyResult = RayToolResult(callID: RayToolCallID("tg-call-2"), name: "tg_send", status: .ok, output: "{}", durationMilliseconds: 3)
        let orphanTgResult = RayToolResult(callID: RayToolCallID("orphan"), name: "tg_lookup", status: .ok, output: "{}", durationMilliseconds: 4)

        let messages: [RayMessage] = [
            self.makeMessage(sequence: 1, role: .user, blocks: [.text("owner text")]),
            self.makeMessage(sequence: 2, role: .assistant, blocks: [
                .reasoning("thinking"),
                .text("assistant text"),
                .toolCall(tgCall),
                .toolCall(normalCall)
            ]),
            self.makeMessage(sequence: 3, role: .tool, blocks: [.toolResult(tgResult)]),
            self.makeMessage(sequence: 4, role: .tool, blocks: [.toolResult(normalResult)]),
            self.makeMessage(sequence: 5, role: .assistant, blocks: [.toolCall(tgOnlyCall)]),
            self.makeMessage(sequence: 6, role: .tool, blocks: [.toolResult(tgOnlyResult)]),
            self.makeMessage(sequence: 7, role: .tool, blocks: [.toolResult(orphanTgResult)]),
            self.makeMessage(sequence: 8, role: .assistant, blocks: [.text("second assistant text")]),
            self.makeMessage(sequence: 9, role: .system, blocks: [.text("system prompt")])
        ]

        let sanitized = RayToolHistorySanitizer.removingTelegramArtifacts(from: messages)
        XCTAssertEqual(sanitized.map { $0.sequence.value }, [1, 2, 4, 8, 9])
        XCTAssertEqual(sanitized[0], messages[0])
        XCTAssertEqual(sanitized[1].role, .assistant)
        XCTAssertEqual(sanitized[1].createdAt, messages[1].createdAt)
        XCTAssertEqual(sanitized[1].blocks, [.reasoning("thinking"), .text("assistant text"), .toolCall(normalCall)])
        XCTAssertEqual(sanitized[2], messages[3])
        XCTAssertEqual(sanitized[3], messages[7])
        XCTAssertEqual(sanitized[4], messages[8])

        let remainingCalls = sanitized.flatMap { $0.toolCalls }.map { $0.id }
        let remainingResults = sanitized.flatMap { $0.toolResults }.map { $0.callID }
        XCTAssertEqual(remainingCalls, [RayToolCallID("normal-call-1")])
        XCTAssertEqual(remainingResults, [RayToolCallID("normal-call-1")])
        for message in sanitized {
            for call in message.toolCalls {
                XCTAssertFalse(call.name.hasPrefix("tg_"))
            }
            for result in message.toolResults {
                XCTAssertFalse(result.name.hasPrefix("tg_"))
                XCTAssertTrue(remainingCalls.contains(result.callID))
            }
        }
    }

    func testHistorySanitizerRemovesResultByCollectedCallIDAndOrphan() {
        let tgCall = RayToolCall(id: RayToolCallID("tg-call-1"), name: "tg_search", arguments: .object([:]))
        let mismatchedResult = RayToolResult(callID: RayToolCallID("tg-call-1"), name: "local_read", status: .ok, output: "{}", durationMilliseconds: 1)
        let orphanResult = RayToolResult(callID: RayToolCallID("orphan-call"), name: "tg_send", status: .ok, output: "{}", durationMilliseconds: 2)

        let messages: [RayMessage] = [
            self.makeMessage(sequence: 1, role: .assistant, blocks: [.text("before"), .toolCall(tgCall), .text("after")]),
            self.makeMessage(sequence: 2, role: .tool, blocks: [.toolResult(mismatchedResult)]),
            self.makeMessage(sequence: 3, role: .tool, blocks: [.toolResult(orphanResult)]),
            self.makeMessage(sequence: 4, role: .assistant, blocks: [.text("kept")])
        ]

        let sanitized = RayToolHistorySanitizer.removingTelegramArtifacts(from: messages)
        XCTAssertEqual(sanitized.map { $0.sequence.value }, [1, 4])
        XCTAssertEqual(sanitized[0].blocks, [.text("before"), .text("after")])
        XCTAssertEqual(sanitized[1], messages[3])
        XCTAssertTrue(sanitized.flatMap { $0.toolResults }.isEmpty)
        XCTAssertTrue(sanitized.flatMap { $0.toolCalls }.isEmpty)
    }

    func testHistorySanitizerLeavesCleanHistoryUnchanged() {
        let messages: [RayMessage] = [
            self.makeMessage(sequence: 1, role: .system, blocks: [.text("system")]),
            self.makeMessage(sequence: 2, role: .user, blocks: [.text("hello")]),
            self.makeMessage(sequence: 3, role: .assistant, blocks: [.reasoning("r"), .text("hi")])
        ]
        XCTAssertEqual(RayToolHistorySanitizer.removingTelegramArtifacts(from: messages), messages)
        XCTAssertTrue(RayToolHistorySanitizer.removingTelegramArtifacts(from: []).isEmpty)
    }
}

// MARK: - Mocks

private final class ExecuteCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0

    func recordCall() {
        self.lock.lock()
        self.calls += 1
        self.lock.unlock()
    }

    var count: Int {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.calls
    }
}

private struct StubReadTool: RayTool {
    let definition: RayToolDefinition

    func execute(arguments: RayJSONValue, context: RayToolExecutionContext) async -> RayToolResult {
        return RayToolResult(callID: RayToolCallID("stub"), name: self.definition.name, status: .ok, output: "stub", durationMilliseconds: 0)
    }
}

private struct NonPreviewableMutationTool: RayTool {
    let definition: RayToolDefinition

    func execute(arguments: RayJSONValue, context: RayToolExecutionContext) async -> RayToolResult {
        return RayToolResult(callID: RayToolCallID("mutation"), name: self.definition.name, status: .ok, output: "ok", durationMilliseconds: 0)
    }
}

private struct PreviewableStubTool: RayPreviewableTool {
    let definition: RayToolDefinition
    let previewResult: RayToolPreview?
    let counter: ExecuteCounter

    func preview(arguments: RayJSONValue, context: RayToolExecutionContext) async -> RayToolPreview? {
        return self.previewResult
    }

    func execute(arguments: RayJSONValue, context: RayToolExecutionContext) async -> RayToolResult {
        self.counter.recordCall()
        XCTFail("execute must not be called during preflight")
        return RayToolResult(callID: RayToolCallID("unexpected"), name: self.definition.name, status: .error, output: "unexpected execute", durationMilliseconds: 0)
    }
}
