import Foundation

public enum RayToolsMode: String, Codable, CaseIterable, Sendable {
    /// Offer tools when the provider accepts them; a text-only reply is still valid.
    case auto
    /// Always send `tools`.
    case enabled
    /// Never send `tools`; the model answers in plain text.
    case disabled
}

public struct RayProfile: Codable, Equatable, Identifiable, Sendable {
    public let id: RayProfileID
    public var name: String
    /// Root of the API including the user's prefix, e.g. `https://host.example/gateway/v1/`.
    /// Empty for a local provider that has no URL.
    public var baseURL: String
    /// Arbitrary model id; brands are not restricted and a slash is allowed.
    public var model: String
    public var streaming: Bool
    public var toolsMode: RayToolsMode
    public var temperature: Double?
    public var maxOutputTokens: Int?
    public var systemPrompt: String
    public var maxIterations: Int
    public var isLocal: Bool

    public init(id: RayProfileID, name: String, baseURL: String, model: String, streaming: Bool, toolsMode: RayToolsMode, temperature: Double?, maxOutputTokens: Int?, systemPrompt: String, maxIterations: Int, isLocal: Bool = false) {
        self.id = id
        self.name = name
        self.baseURL = baseURL
        self.model = model
        self.streaming = streaming
        self.toolsMode = toolsMode
        self.temperature = temperature
        self.maxOutputTokens = maxOutputTokens
        self.systemPrompt = systemPrompt
        self.maxIterations = maxIterations
        self.isLocal = isLocal
    }

    public static let defaultSystemPrompt = "You are Ray, a personal assistant running on the user's device. Use the provided tools when they can answer the question precisely. Ground every factual claim in tool output; never invent tool results. Answer in the user's language."
}

// MARK: - Provider request and stream

/// A single, explicitly approved input. Never part of RayMessage or history.
public enum RayMediaInput: Sendable {
    case jpeg(Data)
    case wav(Data)

    public func supported(by model: String) -> Bool {
        let id = model.lowercased().split(separator: "/").last.map(String.init) ?? ""
        switch self {
        case .jpeg: return ["gpt-4o", "gpt-4o-mini", "gpt-4.1", "gpt-4.1-mini", "gpt-4.1-nano"].contains(id)
        case .wav: return ["gpt-audio", "gpt-audio-mini", "gpt-4o-audio-preview", "gpt-4o-mini-audio-preview"].contains(id)
        }
    }
}

public struct RayModelRequest: Sendable {
    public var media: RayMediaInput?
    /// Local transport hooks. Never serialize them into a provider request.
    public var validity: RayValidityCheck?
    public var onHTTPResponse: (@Sendable () -> Void)?
    public var onTransportFailure: (@Sendable () -> Void)?

    public func checkBeforeDispatch() async throws {
        if let validity, !(await validity()) { throw CancellationError() }
        try Task.checkCancellation()
    }

    public let messages: [RayMessage]
    public let tools: [RayToolDefinition]
    public let temperature: Double?
    public let maxOutputTokens: Int?
    public let stream: Bool

    public init(messages: [RayMessage], tools: [RayToolDefinition], temperature: Double?, maxOutputTokens: Int?, stream: Bool) {
        self.messages = messages
        self.tools = tools
        self.temperature = temperature
        self.maxOutputTokens = maxOutputTokens
        self.stream = stream
    }
}

public enum RayModelStreamEvent: Sendable {
    case textDelta(String)
    case reasoningDelta(String)
    /// Emitted only for calls whose arguments are a complete JSON object.
    case toolCalls([RayToolCall])
    case usage(RayUsage)
    case finished(reason: String?)
}

public protocol RayModelProvider: Sendable {
    var id: String { get }
    var model: String { get }
    var contextLength: Int? { get }
    var supportsTools: Bool { get }
    func stream(_ request: RayModelRequest) -> AsyncThrowingStream<RayModelStreamEvent, Error>
}

public protocol RayModelProviderFactory: Sendable {
    func makeProvider(profile: RayProfile, apiKey: String?, transport: RayTransportPolicy) -> RayModelProvider
}

// MARK: - Transport

public struct RayProxyConfiguration: Equatable, Sendable {
    public let host: String
    public let port: Int
    public let username: String?
    public let password: String?

    public init(host: String, port: Int, username: String?, password: String?) {
        self.host = host
        self.port = port
        self.username = username
        self.password = password
    }
}

/// The app's proxy policy. A SOCKS5 proxy can carry an HTTPS request; while a proxy that can not,
/// is active, direct connections are forbidden and the request must not leave the device.
public struct RayTransportPolicy: Equatable, Sendable {
    public let proxy: RayProxyConfiguration?
    public let directConnectionAllowed: Bool

    public init(proxy: RayProxyConfiguration?, directConnectionAllowed: Bool) {
        self.proxy = proxy
        self.directConnectionAllowed = directConnectionAllowed
    }

    public static let direct = RayTransportPolicy(proxy: nil, directConnectionAllowed: true)

    public var canSend: Bool {
        return self.proxy != nil || self.directConnectionAllowed
    }
}

// MARK: - Tools

public enum RayToolAccess: String, Codable, Sendable {
    case owner
    case `public`
}

public struct RayToolDefinition: Codable, Equatable, Sendable {
    public let name: String
    public let version: String
    public let description: String
    public let parameters: RayToolSchema
    public let access: RayToolAccess
    public let category: String
    public let effectClass: RayEffectClass
    public let confirmationPolicy: RayConfirmationPolicy
    public let timeoutMilliseconds: Int
    public let outputLimit: Int
    public let consequences: String

    public init(
        name: String,
        version: String = "1.0",
        description: String,
        parameters: RayToolSchema,
        access: RayToolAccess,
        category: String = "general",
        effectClass: RayEffectClass = .localRead,
        confirmationPolicy: RayConfirmationPolicy = .none,
        timeoutMilliseconds: Int = 10_000,
        outputLimit: Int = 8_000,
        consequences: String = ""
    ) {
        self.name = name
        self.version = version
        self.description = description
        self.parameters = parameters
        self.access = access
        self.category = category
        self.effectClass = effectClass
        self.confirmationPolicy = confirmationPolicy
        self.timeoutMilliseconds = timeoutMilliseconds
        self.outputLimit = outputLimit
        self.consequences = consequences
    }

    public var requiresConfirmation: Bool {
        return self.confirmationPolicy == .always || self.effectClass.requiresOwnerConfirmation
    }

    public var jsonSchema: RayJSONValue {
        return .object([
            "type": .string("function"),
            "function": .object([
                "name": .string(self.name),
                "description": .string(self.description),
                "parameters": self.parameters.jsonSchema
            ])
        ])
    }
}

public struct RayToolExecutionContext: Sendable {
    public let accountID: RayAccountID
    public let sessionID: RaySessionID
    public let turnID: RayTurnID
    public let operationID: RayOperationID
    public let model: String
    public let messageCount: Int
    public let iteration: Int
    public let authorization: RayAuthorization
    public let accessPolicy: RayAccessPolicy
    public let clientContext: RayClientContextSnapshot?
    public let approvedEffect: RayEffectKey?
    public let now: Date
    public let timeZone: TimeZone
    public let locale: Locale

    public init(accountID: RayAccountID, sessionID: RaySessionID, turnID: RayTurnID, operationID: RayOperationID = RayOperationID("op-unknown"), model: String, messageCount: Int, iteration: Int, authorization: RayAuthorization, accessPolicy: RayAccessPolicy = .standard, clientContext: RayClientContextSnapshot? = nil, approvedEffect: RayEffectKey? = nil, now: Date, timeZone: TimeZone, locale: Locale) {
        self.accountID = accountID
        self.sessionID = sessionID
        self.turnID = turnID
        self.operationID = operationID
        self.model = model
        self.messageCount = messageCount
        self.iteration = iteration
        self.authorization = authorization
        self.accessPolicy = accessPolicy
        self.clientContext = clientContext
        self.approvedEffect = approvedEffect
        self.now = now
        self.timeZone = timeZone
        self.locale = locale
    }

    /// Returns a copy with the operation id fixed by the runtime for this turn.
    public func with(operationID: RayOperationID) -> RayToolExecutionContext {
        return RayToolExecutionContext(accountID: self.accountID, sessionID: self.sessionID, turnID: self.turnID, operationID: operationID, model: self.model, messageCount: self.messageCount, iteration: self.iteration, authorization: self.authorization, accessPolicy: self.accessPolicy, clientContext: self.clientContext, now: self.now, timeZone: self.timeZone, locale: self.locale)
    }
}

public protocol RayTool: Sendable {
    var definition: RayToolDefinition { get }
    func execute(arguments: RayJSONValue, context: RayToolExecutionContext) async -> RayToolResult
}

// MARK: - Provider failures

public enum RayProviderFailureKind: Equatable, Sendable {
    case unauthorized
    case forbidden
    case rateLimited(retryAfterSeconds: Int?)
    case modelUnavailable
    case server(status: Int)
    case timeout
    case transport
    case invalidResponse
    case incompleteToolArguments
    case proxyRequired
    case cancelled
    case unsupported

    public var isRetryable: Bool {
        switch self {
        case .rateLimited, .server, .timeout, .transport:
            return true
        case .unauthorized, .forbidden, .modelUnavailable, .invalidResponse, .incompleteToolArguments, .proxyRequired, .cancelled, .unsupported:
            return false
        }
    }
}

public struct RayProviderFailure: Error, Equatable, Sendable {
    public let kind: RayProviderFailureKind
    /// Short, sanitized detail (status, code). Never a response body, key or chat text.
    public let detail: String?

    public init(kind: RayProviderFailureKind, detail: String? = nil) {
        self.kind = kind
        self.detail = detail
    }

    public var localizedDescription: String {
        switch self.kind {
        case .unauthorized: return "the API key was rejected"
        case .forbidden: return "the provider refused the request"
        case let .rateLimited(retryAfter):
            if let retryAfter { return "rate limited; retry after \(retryAfter)s" }
            return "rate limited"
        case .modelUnavailable: return "the model is not available"
        case let .server(status): return "the provider returned HTTP \(status)"
        case .timeout: return "the request timed out"
        case .transport: return "the request could not be sent"
        case .invalidResponse: return "the provider returned an unexpected response"
        case .incompleteToolArguments: return "a tool call had incomplete arguments"
        case .proxyRequired: return "direct connections are disabled by the proxy settings"
        case .cancelled: return "the request was cancelled"
        case .unsupported: return "the provider does not support this operation"
        }
    }
}
