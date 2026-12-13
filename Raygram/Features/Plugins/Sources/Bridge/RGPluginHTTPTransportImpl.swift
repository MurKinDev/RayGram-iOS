import Foundation
import Network
import RGCore

/// Shared by the JavaScript fetch bridge and the user-initiated plugin URL importer.
public final class RGPluginHTTPTransportImpl: RGPluginHTTPTransport {
    static let maxRequestBytes = 1024 * 1024
    private static let maxInFlight = 8
    private static var inFlight = 0 // main queue
    private let allowLoopbackHTTP: Bool

    public init(allowLoopbackHTTP: Bool = false) {
        self.allowLoopbackHTTP = allowLoopbackHTTP
    }

    public func send(_ request: RGPluginHTTPRequest, completion: @escaping (Result<RGPluginHTTPResponse, Error>) -> Void) {
        self.send(request, isActive: { true }, completion: completion)
    }

    func send(_ request: RGPluginHTTPRequest, isActive: @escaping () -> Bool, completion: @escaping (Result<RGPluginHTTPResponse, Error>) -> Void) {
        if !Thread.isMainThread {
            DispatchQueue.main.async {
                self.send(request, isActive: isActive, completion: completion)
            }
            return
        }
        do {
            guard isActive() else { throw RGPluginHTTPError.inactive }
            let origin = try RGPluginHTTPOrigin(url: request.url, allowLoopbackHTTP: self.allowLoopbackHTTP)
            let method = request.method.uppercased()
            guard ["GET", "HEAD", "POST", "PUT", "PATCH", "DELETE"].contains(method),
                  request.timeoutSeconds.isFinite, request.timeoutSeconds > 0,
                  request.headers.count <= 32, (request.body?.count ?? 0) <= Self.maxRequestBytes,
                  !(request.body != nil && (method == "GET" || method == "HEAD")) else {
                throw RGPluginHTTPError.request
            }
            let timeout = min(max(request.timeoutSeconds, 1), 60)
            var urlRequest = URLRequest(url: request.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
            urlRequest.httpMethod = method
            urlRequest.httpBody = request.body
            urlRequest.httpShouldHandleCookies = false
            urlRequest.setValue("RayGram", forHTTPHeaderField: "User-Agent")
            var headerNames = Set<String>()
            var headerSize = 0
            for (name, value) in request.headers {
                let lower = name.lowercased()
                guard (1 ... 128).contains(name.utf8.count), value.utf8.count <= 4096,
                      name.utf8.allSatisfy({ (48 ... 57).contains($0) || (65 ... 90).contains($0) || (97 ... 122).contains($0) || "!#$%&'*+-.^_`|~".utf8.contains($0) }),
                      value.utf8.allSatisfy({ (32 ... 126).contains($0) }),
                      !lower.hasPrefix("proxy-"), !Self.reservedHeaders.contains(lower), headerNames.insert(lower).inserted else {
                    throw RGPluginHTTPError.request
                }
                headerSize += name.utf8.count + value.utf8.count
                guard headerSize <= 16_384 else { throw RGPluginHTTPError.request }
                urlRequest.setValue(value, forHTTPHeaderField: name)
            }
            guard Self.inFlight < Self.maxInFlight else { throw RGPluginHTTPError.busy }
            let route = try RGPluginHTTPRoute.current(isLoopback: origin.isLoopback)
            let configuration = try route.makeConfiguration(timeout: timeout)
            guard isActive() else { throw RGPluginHTTPError.inactive }
            Self.inFlight += 1
            let delegate = RGPluginHTTPSessionDelegate(origin: origin, route: route, isActive: isActive, completion: { result in
                Self.inFlight -= 1
                completion(result)
            })
            let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: .main)
            session.dataTask(with: urlRequest).resume()
        } catch {
            completion(.failure(error))
        }
    }

    private static let reservedHeaders: Set<String> = [
        "accept-encoding", "connection", "content-length", "cookie", "cookie2", "expect", "host", "keep-alive", "te", "trailer", "transfer-encoding", "upgrade", "user-agent"
    ]
}

private enum RGPluginHTTPError: LocalizedError {
    case inactive, destination, request, route, redirect, response, tooLarge, network, busy

    var errorDescription: String? {
        switch self {
        case .inactive: return "The plugin or its account is no longer active."
        case .destination: return "The network destination is not allowed."
        case .request: return "The network request is invalid or too large."
        case .route: return "The active proxy settings do not allow this request."
        case .redirect: return "The network redirect is not allowed."
        case .response: return "The server returned an invalid HTTP response."
        case .tooLarge: return "The HTTP response exceeds the size limit."
        case .network: return "The HTTP request failed or timed out."
        case .busy: return "Too many plugin HTTP requests are in progress."
        }
    }
}

private struct RGPluginHTTPOrigin: Equatable {
    let scheme: String
    let host: String
    let port: Int
    let isLoopback: Bool

    init(url: URL, allowLoopbackHTTP: Bool) throws {
        guard url.absoluteString.utf8.count <= 4096,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(), let host = components.percentEncodedHost?.lowercased(),
              components.user == nil, components.password == nil, components.fragment == nil else {
            throw RGPluginHTTPError.destination
        }
        let isLoopback = host == "127.0.0.1" || host == "[::1]" || host == "localhost"
        let port = components.port ?? (scheme == "http" ? 80 : 443)
        if isLoopback {
            guard allowLoopbackHTTP, scheme == "http", (1 ... 65535).contains(port) else { throw RGPluginHTTPError.destination }
        } else {
            // Require a conventional DNS hostname. Reject IP literals (including alternate numeric
            // forms), single-label names, trailing dots, encodings and non-public DNS suffixes.
            let labels = host.split(separator: ".", omittingEmptySubsequences: false)
            guard scheme == "https", port == 443, host.utf8.count <= 253, labels.count >= 2,
                  let tld = labels.last, tld.count >= 2, tld.utf8.allSatisfy({ (97 ... 122).contains($0) }),
                  !["arpa", "corp", "home", "internal", "invalid", "lan", "local", "localhost", "onion", "test"].contains(String(tld)),
                  labels.allSatisfy({ label in
                      (1 ... 63).contains(label.utf8.count) && label.first != "-" && label.last != "-"
                          && label.utf8.allSatisfy({ (97 ... 122).contains($0) || (48 ... 57).contains($0) || $0 == 45 })
                  }) else {
                throw RGPluginHTTPError.destination
            }
        }
        self.scheme = scheme
        self.host = host
        self.port = port
        self.isLoopback = isLoopback
    }
}

private enum RGPluginHTTPRoute: Equatable {
    case direct
    case proxied(RGProxy)

    static func current(isLoopback: Bool) throws -> Self {
        guard let proxyProvider = RGNetwork.shared.proxyProvider,
              let directProvider = RGNetwork.shared.isDirectConnectionAllowedProvider else {
            throw RGPluginHTTPError.route
        }
        if let proxy = proxyProvider() {
            // Development loopback means this device, never the SOCKS server's loopback.
            guard !isLoopback else { throw RGPluginHTTPError.route }
            return .proxied(proxy)
        }
        // An unsupported proxy or an in-flight settings change may not fall back to direct.
        guard directProvider(), proxyProvider() == nil else { throw RGPluginHTTPError.route }
        return .direct
    }

    func makeConfiguration(timeout: TimeInterval) throws -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.httpAdditionalHeaders = [:]
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        if case let .proxied(.socks5(host, port, username, password)) = self {
            guard !host.isEmpty, host.utf8.count <= 253, (1 ... 65535).contains(port) else { throw RGPluginHTTPError.route }
            // Older URLSession proxy dictionaries do not expose an explicit failover policy.
            guard #available(iOS 17.0, *), let endpointPort = NWEndpoint.Port(rawValue: UInt16(port)) else {
                throw RGPluginHTTPError.route
            }
            var proxy = ProxyConfiguration(socksv5Proxy: .hostPort(host: NWEndpoint.Host(host), port: endpointPort))
            proxy.allowFailover = false
            if let username, !username.isEmpty { proxy.applyCredential(username: username, password: password ?? "") }
            configuration.proxyConfigurations = [proxy]
        }
        return configuration
    }
}

private final class RGPluginHTTPSessionDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private static let maxResponseBytes = 2 * 1024 * 1024
    private let origin: RGPluginHTTPOrigin
    private let route: RGPluginHTTPRoute
    private let isActive: () -> Bool
    private var completion: ((Result<RGPluginHTTPResponse, Error>) -> Void)?
    private var response: HTTPURLResponse?
    private var body = Data()
    private var redirects = 0

    init(origin: RGPluginHTTPOrigin, route: RGPluginHTTPRoute, isActive: @escaping () -> Bool, completion: @escaping (Result<RGPluginHTTPResponse, Error>) -> Void) {
        self.origin = origin
        self.route = route
        self.isActive = isActive
        self.completion = completion
    }

    private func finish(_ session: URLSession, _ result: Result<RGPluginHTTPResponse, Error>) {
        guard let completion = self.completion else { return }
        self.completion = nil
        session.invalidateAndCancel()
        completion(self.isActive() ? result : .failure(RGPluginHTTPError.inactive))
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
        // Never forward an explicit Authorization header, URL query or body to another origin.
        // Only follow read-only redirects; don't replay or rewrite a mutating HTTP request.
        guard self.isActive(), (try? RGPluginHTTPRoute.current(isLoopback: self.origin.isLoopback)) == self.route,
              let url = request.url, (try? RGPluginHTTPOrigin(url: url, allowLoopbackHTTP: self.origin.isLoopback)) == self.origin,
              self.redirects < 4, let method = task.originalRequest?.httpMethod, method == "GET" || method == "HEAD",
              request.httpMethod == method else {
            completionHandler(nil)
            self.finish(session, .failure(RGPluginHTTPError.redirect))
            return
        }
        self.redirects += 1
        var request = request
        request.httpShouldHandleCookies = false
        completionHandler(request)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard self.isActive(), let response = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            self.finish(session, .failure(RGPluginHTTPError.response))
            return
        }
        guard response.expectedContentLength <= Int64(Self.maxResponseBytes) else {
            completionHandler(.cancel)
            self.finish(session, .failure(RGPluginHTTPError.tooLarge))
            return
        }
        self.response = response
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard self.completion != nil else { return }
        guard self.isActive() else {
            self.finish(session, .failure(RGPluginHTTPError.inactive))
            return
        }
        guard data.count <= Self.maxResponseBytes - self.body.count else {
            self.finish(session, .failure(RGPluginHTTPError.tooLarge))
            return
        }
        self.body.append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard self.completion != nil else { return }
        // Don't surface NSURL errors: their associated data can include a sensitive URL.
        guard error == nil, let response = self.response else {
            self.finish(session, .failure(RGPluginHTTPError.network))
            return
        }
        var headers: [String: String] = [:]
        var headerSize = 0
        for (key, value) in response.allHeaderFields {
            guard let key = (key as? String)?.lowercased(), let value = value as? String else { continue }
            guard !key.hasPrefix("proxy-"), key != "set-cookie", key != "set-cookie2" else { continue }
            headerSize += key.utf8.count + value.utf8.count
            guard headerSize <= 32_768, headers.count < 128 else {
                self.finish(session, .failure(RGPluginHTTPError.tooLarge))
                return
            }
            headers[key] = value
        }
        self.finish(session, .success(RGPluginHTTPResponse(status: response.statusCode, statusText: HTTPURLResponse.localizedString(forStatusCode: response.statusCode), headers: headers, body: self.body)))
    }
}
