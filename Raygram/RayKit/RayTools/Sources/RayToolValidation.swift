import Foundation
import RayContracts

public struct RayToolLimits: Sendable {
    public let maxArgumentCharacters: Int
    public let defaultTimeoutMilliseconds: Int
    public let maxTimeoutMilliseconds: Int

    public init(maxArgumentCharacters: Int = 32_000, defaultTimeoutMilliseconds: Int = 10_000, maxTimeoutMilliseconds: Int = 120_000) {
        self.maxArgumentCharacters = maxArgumentCharacters
        self.defaultTimeoutMilliseconds = defaultTimeoutMilliseconds
        self.maxTimeoutMilliseconds = maxTimeoutMilliseconds
    }

    public static let `default` = RayToolLimits()
}

public enum RayToolPreflightFailure: Error, Equatable, Sendable {
    case unavailable(String)
    case denied(String)
    case blocked(String)
    case invalidArguments(String)
    case error(String)

    public var status: RayToolResultStatus {
        switch self {
        case .unavailable:
            return .unavailable
        case .denied, .blocked:
            return .denied
        case .invalidArguments, .error:
            return .error
        }
    }

    public var message: String {
        switch self {
        case let .unavailable(message):
            return message
        case let .denied(message):
            return message
        case let .blocked(message):
            return message
        case let .invalidArguments(message):
            return message
        case let .error(message):
            return message
        }
    }
}

public struct RayToolPreflight: Sendable {
    public let call: RayToolCall
    public let definition: RayToolDefinition
    public let arguments: RayJSONValue
    public let argumentsDigest: String
    public let requiresApproval: Bool
    public let preview: RayToolPreview?
    public let targetBinding: String?
    public let failure: RayToolPreflightFailure?

    public var isExecutable: Bool {
        return self.failure == nil
    }

    public init(call: RayToolCall, definition: RayToolDefinition, arguments: RayJSONValue, argumentsDigest: String, requiresApproval: Bool, preview: RayToolPreview?, targetBinding: String?, failure: RayToolPreflightFailure?) {
        self.call = call
        self.definition = definition
        self.arguments = arguments
        self.argumentsDigest = argumentsDigest
        self.requiresApproval = requiresApproval
        self.preview = preview
        self.targetBinding = targetBinding
        self.failure = failure
    }

    public func failureResult() -> RayToolResult? {
        guard let failure = self.failure else {
            return nil
        }
        return RayToolResult(
            callID: self.call.id,
            name: self.call.name,
            status: failure.status,
            output: failure.message,
            durationMilliseconds: 0
        )
    }
}

public enum RayToolValidator {
    public static func timeoutMilliseconds(for definition: RayToolDefinition, limits: RayToolLimits = .default) -> Int {
        if definition.timeoutMilliseconds > 0 {
            return min(definition.timeoutMilliseconds, max(1, limits.maxTimeoutMilliseconds))
        }
        return max(1, limits.defaultTimeoutMilliseconds)
    }

    public static func validateSchema(_ arguments: RayJSONValue, definition: RayToolDefinition, limits: RayToolLimits = .default) -> Result<[String: RayJSONValue], RayToolPreflightFailure> {
        switch definition.parameters.validate(arguments) {
        case let .failure(error):
            return .failure(.invalidArguments("invalid arguments: \(error.localizedDescription)"))
        case let .success(object):
            let encoded = arguments.encodedString()
            if encoded.utf8.count > limits.maxArgumentCharacters {
                return .failure(.invalidArguments("arguments exceed size limit"))
            }
            return .success(object)
        }
    }

    public static func preflight(call: RayToolCall, tool: RayTool, context: RayToolExecutionContext, accessPolicy: RayAccessPolicy, servicesAvailable: Bool, limits: RayToolLimits = .default) async -> RayToolPreflight {
        let definition = tool.definition
        let originalArguments = call.arguments
        let safeDigest = (try? RayArgumentDigest.make(originalArguments)) ?? ""

        func makeFailure(_ failure: RayToolPreflightFailure) -> RayToolPreflight {
            return RayToolPreflight(
                call: call,
                definition: definition,
                arguments: originalArguments,
                argumentsDigest: safeDigest,
                requiresApproval: false,
                preview: nil,
                targetBinding: nil,
                failure: failure
            )
        }

        guard context.authorization.allows(tool: call.name) else {
            return makeFailure(.denied("tool is not allowed by the authorization"))
        }
        guard accessPolicy.allowsTool(call.name) else {
            return makeFailure(.denied("tool is disabled by the access policy"))
        }
        if RayToolPolicy.isTelegramTool(call.name) {
            guard RayToolPolicy.telegramScopeGranted(accessPolicy) else {
                return makeFailure(.denied("Telegram access is not granted"))
            }
            guard accessPolicy.allowContextTransfer else {
                return makeFailure(.denied("context transfer is disabled"))
            }
        }

        let validatedObject: [String: RayJSONValue]
        switch self.validateSchema(call.arguments, definition: definition, limits: limits) {
        case let .failure(validationFailure):
            return makeFailure(validationFailure)
        case let .success(object):
            validatedObject = object
        }

        let validatedArguments = RayJSONValue.object(validatedObject)
        let argumentsDigest: String
        do {
            argumentsDigest = try RayArgumentDigest.make(validatedArguments)
        } catch {
            return makeFailure(.invalidArguments("invalid arguments: \(error.localizedDescription)"))
        }

        if RayToolPolicy.isMutation(definition) {
            guard servicesAvailable else {
                return makeFailure(.denied("actions are disabled without run services"))
            }
            guard accessPolicy.allowMutatingActions else {
                return makeFailure(.denied("actions are not allowed by the access policy"))
            }
            guard let previewable = tool as? RayPreviewableTool else {
                return makeFailure(.blocked("the action has no safe preview"))
            }
            guard let preview = await previewable.preview(arguments: call.arguments, context: context) else {
                return makeFailure(.blocked("the preview is unavailable"))
            }
            guard !preview.targetBinding.isEmpty else {
                return makeFailure(.blocked("the preview has no target binding"))
            }
            return RayToolPreflight(
                call: call,
                definition: definition,
                arguments: validatedArguments,
                argumentsDigest: argumentsDigest,
                requiresApproval: true,
                preview: preview,
                targetBinding: preview.targetBinding,
                failure: nil
            )
        }

        return RayToolPreflight(
            call: call,
            definition: definition,
            arguments: validatedArguments,
            argumentsDigest: argumentsDigest,
            requiresApproval: false,
            preview: nil,
            targetBinding: nil,
            failure: nil
        )
    }
}
