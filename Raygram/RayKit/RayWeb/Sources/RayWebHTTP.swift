import Foundation
import CFNetwork
import Network
import RayContracts

public enum RayWebError: Error, LocalizedError, Equatable, Sendable {
    case invalidURL
    case blocked(String)
    case proxyRequired
    case httpStatus(Int)
    case tooManyRedirects
    case responseTooLarge
    case invalidResponse
    case transport(String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "invalid or non-http(s) url"
        case let .blocked(reason):
            return reason
        case .proxyRequired:
            return "direct connections are disabled by the proxy settings"
        case let .httpStatus(status):
            return "server returned HTTP \(status)"
        case .tooManyRedirects:
            return "too many redirects"
        case .responseTooLarge:
            return "the response exceeds the size limit"
        case .invalidResponse:
            return "the server returned an invalid HTTP response"
        case let .transport(detail):
            return detail.isEmpty ? "the request could not be sent" : detail
        case .cancelled:
            return "the request was cancelled"
        }
    }

    public static func message(for error: Error) -> String {
        if let value = error as? RayWebError {
            return value.errorDescription ?? "web request failed"
        }
        if error is CancellationError {
            return "the request was cancelled"
        }
        if let value = error as? URLError {
            switch value.code {
            case .timedOut:
                return "the request timed out"
            case .cancelled:
                return "the request was cancelled"
            default:
                return "the request could not be sent"
            }
        }
        return "web request failed"
    }
}

public struct RayWebHTTPRequest: Sendable {
    public let url: URL
    public let method: String
    public let headers: [String: String]
    public let body: Data?
    public let timeout: TimeInterval
    public let maxBytes: Int
    public let safety: RayWebRequestSafety?

    public init(
        url: URL,
        method: String = "GET",
        headers: [String: String] = [:],
        body: Data? = nil,
        timeout: TimeInterval = 10.0,
        maxBytes: Int = 1_048_576,
        safety: RayWebRequestSafety? = nil
    ) {
        self.url = url
        self.method = method.uppercased()
        self.headers = headers
        self.body = body
        self.timeout = timeout
        self.maxBytes = maxBytes
        self.safety = safety
    }
}

public struct RayWebHTTPResponse: Sendable {
    public let statusCode: Int
    public let headers: [String: String]
    public let data: Data

    public init(statusCode: Int, headers: [String: String] = [:], data: Data = Data()) {
        self.statusCode = statusCode
        var normalized: [String: String] = [:]
        for (name, value) in headers {
            normalized[name.lowercased()] = value
        }
        self.headers = normalized
        self.data = data
    }

    public var text: String {
        return RayWebText.decode(data: self.data, contentType: self.headers["content-type"])
    }

    public func header(_ name: String) -> String? {
        return self.headers[name.lowercased()]
    }
}

public protocol RayWebFetcher: Sendable {
    func fetch(_ request: RayWebHTTPRequest) async throws -> RayWebHTTPResponse
}

/// URLSession transport that follows `RayTransportPolicy`: a SOCKS5 proxy can carry requests,
/// while an unsupported proxy with direct connections disabled refuses to send anything.
public final class RayWebHTTPClient: RayWebFetcher, @unchecked Sendable {
    private let transport: RayTransportPolicy
    private let resolver: RayWebResolver

    public init(transport: RayTransportPolicy, resolver: RayWebResolver = .system) {
        self.transport = transport
        self.resolver = resolver
    }

    public func fetch(_ request: RayWebHTTPRequest) async throws -> RayWebHTTPResponse {
        guard self.transport.canSend else {
            throw RayWebError.proxyRequired
        }
        var currentURL = request.url
        var method = request.method.uppercased()
        var headers = request.headers
        var body = request.body
        try await RayWebSafety.validateForRequest(currentURL, safety: request.safety, resolver: self.resolver)

        for redirectIndex in 0 ... 5 {
            try Task.checkCancellation()
            let response = try await self.performSingle(
                url: currentURL, method: method, headers: headers, body: body,
                timeout: request.timeout, maxBytes: request.maxBytes
            )
            guard [301, 302, 303, 307, 308].contains(response.statusCode),
                  let location = response.header("location") else {
                return response
            }
            guard redirectIndex < 5 else {
                throw RayWebError.tooManyRedirects
            }
            guard let nextURL = URL(string: location, relativeTo: currentURL)?.absoluteURL else {
                throw RayWebError.invalidResponse
            }
            if !Self.sameOrigin(currentURL, nextURL) {
                Self.removeHeader("Authorization", from: &headers)
                Self.removeHeader("X-Subscription-Token", from: &headers)
            }
            if response.statusCode == 303 || ((response.statusCode == 301 || response.statusCode == 302) && method != "GET" && method != "HEAD") {
                method = "GET"
                body = nil
                Self.removeHeader("Content-Type", from: &headers)
                Self.removeHeader("Content-Length", from: &headers)
            }
            try await RayWebSafety.validateForRequest(nextURL, safety: request.safety, resolver: self.resolver)
            currentURL = nextURL
        }
        throw RayWebError.tooManyRedirects
    }

    private func performSingle(
        url: URL,
        method: String,
        headers: [String: String],
        body: Data?,
        timeout: TimeInterval,
        maxBytes: Int
    ) async throws -> RayWebHTTPResponse {
        let configuration = try Self.makeConfiguration(transport: self.transport, timeout: timeout)
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: max(1.0, timeout))
        request.httpMethod = method
        request.httpBody = body
        request.httpShouldHandleCookies = false
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        let limit = min(max(1, maxBytes), 10 * 1024 * 1024)
        let loader = RayWebHTTPLoader(maxBytes: limit)
        let session = URLSession(configuration: configuration, delegate: loader, delegateQueue: nil)
        loader.attach(session: session)
        return try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                loader.start(request, continuation: continuation)
            }
        }, onCancel: {
            loader.cancel()
        })
    }

    private static func sameOrigin(_ lhs: URL, _ rhs: URL) -> Bool {
        guard let a = URLComponents(url: lhs, resolvingAgainstBaseURL: false),
              let b = URLComponents(url: rhs, resolvingAgainstBaseURL: false),
              let aScheme = a.scheme?.lowercased(), let bScheme = b.scheme?.lowercased(),
              let aHost = a.host?.lowercased(), let bHost = b.host?.lowercased() else {
            return false
        }
        let aPort = a.port ?? (aScheme == "https" ? 443 : 80)
        let bPort = b.port ?? (bScheme == "https" ? 443 : 80)
        return aScheme == bScheme && aHost == bHost && aPort == bPort
    }

    private static func removeHeader(_ name: String, from headers: inout [String: String]) {
        for key in headers.keys.filter({ $0.caseInsensitiveCompare(name) == .orderedSame }) {
            headers.removeValue(forKey: key)
        }
    }

    private static func makeConfiguration(transport: RayTransportPolicy, timeout: TimeInterval) throws -> URLSessionConfiguration {
        guard transport.canSend else {
            throw RayWebError.proxyRequired
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.httpAdditionalHeaders = [:]
        configuration.timeoutIntervalForRequest = max(1.0, timeout)
        configuration.timeoutIntervalForResource = max(1.0, timeout)
        if let proxy = transport.proxy {
            guard !proxy.host.isEmpty, proxy.host.utf8.count <= 253, (1 ... 65535).contains(proxy.port) else {
                throw RayWebError.invalidResponse
            }
            if #available(iOS 17.0, macOS 14.0, *) {
                guard let port = NWEndpoint.Port(rawValue: UInt16(proxy.port)) else {
                    throw RayWebError.invalidResponse
                }
                var proxyConfiguration = ProxyConfiguration(socksv5Proxy: .hostPort(host: NWEndpoint.Host(proxy.host), port: port))
                proxyConfiguration.allowFailover = false
                if let username = proxy.username, !username.isEmpty {
                    proxyConfiguration.applyCredential(username: username, password: proxy.password ?? "")
                }
                configuration.proxyConfigurations = [proxyConfiguration]
            } else {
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
        }
        return configuration
    }
}

private final class RayWebHTTPLoader: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let maxBytes: Int
    private let lock = NSLock()
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var continuation: CheckedContinuation<RayWebHTTPResponse, Error>?
    private var response: HTTPURLResponse?
    private var data = Data()
    private var cancelled = false
    private var finished = false

    init(maxBytes: Int) {
        self.maxBytes = maxBytes
    }

    func attach(session: URLSession) {
        self.lock.lock()
        self.session = session
        self.lock.unlock()
    }

    func start(_ request: URLRequest, continuation: CheckedContinuation<RayWebHTTPResponse, Error>) {
        self.lock.lock()
        if self.cancelled {
            self.finished = true
            let session = self.session
            self.session = nil
            self.lock.unlock()
            session?.invalidateAndCancel()
            continuation.resume(throwing: RayWebError.cancelled)
            return
        }
        self.continuation = continuation
        let task = self.session?.dataTask(with: request)
        self.task = task
        self.lock.unlock()
        if let task {
            task.resume()
        } else {
            self.finish(.failure(RayWebError.invalidResponse))
        }
    }

    func cancel() {
        self.lock.lock()
        self.cancelled = true
        let task = self.task
        self.lock.unlock()
        task?.cancel()
    }

    private func finish(_ result: Result<RayWebHTTPResponse, Error>) {
        self.lock.lock()
        if self.finished {
            self.lock.unlock()
            return
        }
        self.finished = true
        let continuation = self.continuation
        self.continuation = nil
        let task = self.task
        self.task = nil
        let session = self.session
        self.session = nil
        self.lock.unlock()
        task?.cancel()
        session?.invalidateAndCancel()
        if let continuation {
            continuation.resume(with: result)
        }
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
            completionHandler(.performDefaultHandling, nil)
        } else {
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        self.urlSession(session, didReceive: challenge, completionHandler: completionHandler)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        // Redirects are handled by RayWebHTTPClient so every hop is revalidated.
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            self.finish(.failure(RayWebError.invalidResponse))
            return
        }
        self.lock.lock()
        self.response = http
        self.lock.unlock()
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        self.lock.lock()
        if self.finished {
            self.lock.unlock()
            return
        }
        if self.data.count + data.count > self.maxBytes {
            self.lock.unlock()
            self.finish(.failure(RayWebError.responseTooLarge))
            return
        }
        self.data.append(data)
        self.lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        self.lock.lock()
        let wasCancelled = self.cancelled
        let response = self.response
        let data = self.data
        let finished = self.finished
        self.lock.unlock()
        if finished { return }
        if let error {
            if wasCancelled || (error as? URLError)?.code == .cancelled {
                self.finish(.failure(RayWebError.cancelled))
            } else if (error as? URLError)?.code == .timedOut {
                self.finish(.failure(RayWebError.transport("the request timed out")))
            } else {
                self.finish(.failure(RayWebError.transport("the request could not be sent")))
            }
            return
        }
        guard let response else {
            self.finish(.failure(RayWebError.invalidResponse))
            return
        }
        var headers: [String: String] = [:]
        for (name, value) in response.allHeaderFields {
            if let name = name as? String, let value = value as? String {
                headers[name.lowercased()] = value
            } else if let name = name as? String {
                headers[name.lowercased()] = String(describing: value)
            }
        }
        self.finish(.success(RayWebHTTPResponse(statusCode: response.statusCode, headers: headers, data: data)))
    }
}
