import Foundation
import CFNetwork
import RayContracts

public struct RayModelInfo: Equatable, Sendable {
    public let id: String
    public let ownedBy: String?

    public init(id: String, ownedBy: String?) {
        self.id = id
        self.ownedBy = ownedBy
    }
}

/// Lists the provider's models. The list is optional: an error, an empty list or a missing model
/// never blocks a manually typed model id or the chat.
public enum RayModelsService {
    public static func fetch(baseURL: URL, apiKey: String, transport: RayTransportPolicy) async throws -> [RayModelInfo] {
        guard transport.canSend else {
            throw RayProviderFailure(kind: .proxyRequired)
        }
        guard let url = RayAPIURL.modelsURL(baseURL: baseURL) else {
            throw RayProviderFailure(kind: .invalidResponse, detail: "bad base url")
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30.0)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 30.0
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
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request, delegate: RayNoRedirectDelegate())
        } catch let error as URLError {
            throw mapURLError(error)
        }
        guard let http = response as? HTTPURLResponse else {
            throw RayProviderFailure(kind: .invalidResponse, detail: "not http")
        }
        if let failure = RayHTTPErrorMapper.failure(status: http.statusCode, retryAfter: http.value(forHTTPHeaderField: "Retry-After")) {
            throw failure
        }
        return try RayOpenAIResponseParser.parseModels(data)
    }

    private static func mapURLError(_ error: URLError) -> RayProviderFailure {
        switch error.code {
        case .timedOut: return RayProviderFailure(kind: .timeout)
        case .cancelled: return RayProviderFailure(kind: .cancelled)
        default: return RayProviderFailure(kind: .transport, detail: "\(error.code.rawValue)")
        }
    }
}

public struct RayConnectionCheckResult: Equatable, Sendable {
    public let latencyMilliseconds: Int
    public let model: String
    public let reply: String

    public init(latencyMilliseconds: Int, model: String, reply: String) {
        self.latencyMilliseconds = latencyMilliseconds
        self.model = model
        self.reply = reply
    }
}

/// A short, deliberate check: one tiny request without history and without tools. It spends tokens;
/// the UI says so. The result is not cached and is reset when the profile changes.
public enum RayConnectionChecker {
    public static func check(profile: RayProfile, apiKey: String, transport: RayTransportPolicy) async throws -> RayConnectionCheckResult {
        guard let baseURL = try? RayAPIURL.normalizeBaseURL(profile.baseURL).get() else {
            throw RayProviderFailure(kind: .invalidResponse, detail: "bad base url")
        }
        let provider = RayOpenAICompatibleProvider(
            baseURL: baseURL,
            apiKey: apiKey,
            model: profile.model,
            streaming: false,
            toolsMode: .disabled,
            transport: transport
        )
        let request = RayModelRequest(
            messages: [
                RayMessage(sequence: RayMessageSequence(0), role: .user, blocks: [.text("ping")], createdAt: Date())
            ],
            tools: [],
            temperature: 0,
            maxOutputTokens: 8,
            stream: false
        )
        let started = Date()
        let result = try await provider.complete(request)
        let latency = Int(Date().timeIntervalSince(started) * 1000.0)
        return RayConnectionCheckResult(
            latencyMilliseconds: latency,
            model: profile.model,
            reply: String(result.text.prefix(200))
        )
    }
}
