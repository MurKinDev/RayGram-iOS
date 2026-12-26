import Foundation
import RayContracts

public struct RayWebSearchResult: Equatable, Sendable {
    public let title: String
    public let url: String
    public let snippet: String

    public init(title: String, url: String, snippet: String) {
        self.title = title
        self.url = url
        self.snippet = snippet
    }
}

private struct RayWebExtractPage: Sendable {
    let url: String
    let content: String?
    let error: String?

    var jsonValue: RayJSONValue {
        if let content = self.content {
            return .object(["url": .string(self.url), "content": .string(content)])
        }
        return .object(["url": .string(self.url), "error": .string(self.error ?? "unknown error")])
    }
}

/// Search and extraction engine shared by `web_search` and `web_extract`. Mirrors the Ray-v3
/// provider cascade and safety checks while using the app-provided fetcher, which enforces the
/// proxy/transport policy.
public final class RayWebEngine: @unchecked Sendable {
    private let configuration: RayWebConfiguration
    private let fetcher: any RayWebFetcher
    private let cache: RayWebResultCache
    private let resolver: RayWebResolver

    public init(
        configuration: RayWebConfiguration = .default,
        fetcher: any RayWebFetcher,
        cache: RayWebResultCache = RayWebResultCache(),
        resolver: RayWebResolver = .system
    ) {
        self.configuration = configuration
        self.fetcher = fetcher
        self.cache = cache
        self.resolver = resolver
    }

    // MARK: - Search

    public func searchJSON(query: String, maxResults: Int) async throws -> String {
        let requested = max(1, min(10, maxResults))
        let fetchLimit = RayWebResultCache.bucketLimit(requested)
        let body = try await self.cache.wrap(key: "search:\(query):\(fetchLimit)") { [self] in
            let results = try await self.searchWeb(query: query, maxResults: fetchLimit)
            let values: [RayJSONValue] = results.map { result in
                return .object([
                    "title": .string(result.title),
                    "url": .string(result.url),
                    "snippet": .string(result.snippet)
                ])
            }
            return RayJSONValue.object([
                "query": .string(query),
                "results": .array(values)
            ]).encodedString()
        }
        let parsed = RayJSONValue.object(fromJSONString: body)
        let results = parsed?["results"]?.arrayValue ?? []
        let sliced = Array(results.prefix(requested))
        return RayJSONValue.object([
            "query": .string(query),
            "results": .array(sliced)
        ]).encodedString()
    }

    private func searchWeb(query: String, maxResults: Int) async throws -> [RayWebSearchResult] {
        let backend = self.configuration.resolvedBackend
        let braveKey = self.configuration.resolvedBraveApiKey
        let tavilyKey = self.configuration.resolvedTavilyApiKey
        let searxngURL = self.configuration.resolvedSearxngURL

        if backend == "brave", let key = braveKey {
            return try await self.searchBrave(query: query, maxResults: maxResults, apiKey: key)
        }
        if backend == "tavily", let key = tavilyKey {
            return try await self.searchTavily(query: query, maxResults: maxResults, apiKey: key)
        }
        if backend == "searxng", let baseURL = searxngURL {
            return try await self.searchSearxng(query: query, maxResults: maxResults, baseURL: baseURL)
        }
        if backend == "parallel" {
            return try await self.searchParallel(query: query, maxResults: maxResults)
        }
        if backend == "exa" {
            return try await self.searchExa(query: query, maxResults: maxResults)
        }
        if backend == "ddg" {
            return try await self.searchDDG(query: query, maxResults: maxResults)
        }

        if let key = braveKey {
            if let results = try? await self.searchBrave(query: query, maxResults: maxResults, apiKey: key), !results.isEmpty {
                return results
            }
        }
        if let key = tavilyKey {
            if let results = try? await self.searchTavily(query: query, maxResults: maxResults, apiKey: key), !results.isEmpty {
                return results
            }
        }
        if let baseURL = searxngURL {
            if let results = try? await self.searchSearxng(query: query, maxResults: maxResults, baseURL: baseURL), !results.isEmpty {
                return results
            }
        }
        if let results = try? await self.searchParallel(query: query, maxResults: maxResults), !results.isEmpty {
            return results
        }
        if let results = try? await self.searchExa(query: query, maxResults: maxResults), !results.isEmpty {
            return results
        }
        return try await self.searchDDG(query: query, maxResults: maxResults)
    }

    private func searchBrave(query: String, maxResults: Int, apiKey: String) async throws -> [RayWebSearchResult] {
        guard let url = Self.url(base: "https://api.search.brave.com/res/v1/web/search", query: [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "count", value: String(max(1, min(maxResults, 20))))
        ]) else {
            throw RayWebError.invalidURL
        }
        let request = RayWebHTTPRequest(
            url: url,
            headers: ["X-Subscription-Token": apiKey, "Accept": "application/json"],
            timeout: 5.0,
            safety: Self.publicEndpointSafety
        )
        let response = try await self.fetcher.fetch(request)
        try Self.checkStatus(response)
        let object = Self.jsonObject(response.data) ?? [:]
        let web = object["web"] as? [String: Any]
        let raw = web?["results"] as? [[String: Any]] ?? []
        return raw.prefix(maxResults).map { item in
            return RayWebSearchResult(
                title: item["title"] as? String ?? "",
                url: item["url"] as? String ?? "",
                snippet: item["description"] as? String ?? ""
            )
        }
    }

    private func searchTavily(query: String, maxResults: Int, apiKey: String) async throws -> [RayWebSearchResult] {
        guard let url = URL(string: "https://api.tavily.com/search") else {
            throw RayWebError.invalidURL
        }
        let bodyObject: [String: Any] = [
            "api_key": apiKey,
            "query": query,
            "max_results": maxResults,
            "include_answer": false
        ]
        let body = try Self.jsonData(bodyObject)
        let request = RayWebHTTPRequest(
            url: url,
            method: "POST",
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: body,
            timeout: 6.0,
            safety: Self.publicEndpointSafety
        )
        let response = try await self.fetcher.fetch(request)
        try Self.checkStatus(response)
        let object = Self.jsonObject(response.data) ?? [:]
        let raw = object["results"] as? [[String: Any]] ?? []
        return raw.prefix(maxResults).map { item in
            return RayWebSearchResult(
                title: item["title"] as? String ?? "",
                url: item["url"] as? String ?? "",
                snippet: item["content"] as? String ?? ""
            )
        }
    }

    private func searchSearxng(query: String, maxResults: Int, baseURL: String) async throws -> [RayWebSearchResult] {
        var cleanBase = baseURL
        while cleanBase.hasSuffix("/") {
            cleanBase.removeLast()
        }
        guard let url = Self.url(base: cleanBase + "/search", query: [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "format", value: "json")
        ]) else {
            throw RayWebError.invalidURL
        }
        let request = RayWebHTTPRequest(
            url: url,
            headers: ["Accept": "application/json"],
            timeout: 6.0
        )
        let response = try await self.fetcher.fetch(request)
        try Self.checkStatus(response)
        let object = Self.jsonObject(response.data) ?? [:]
        let raw = object["results"] as? [[String: Any]] ?? []
        return raw.prefix(maxResults).map { item in
            return RayWebSearchResult(
                title: item["title"] as? String ?? "",
                url: item["url"] as? String ?? "",
                snippet: item["content"] as? String ?? ""
            )
        }
    }

    private func searchParallel(query: String, maxResults: Int) async throws -> [RayWebSearchResult] {
        guard let url = URL(string: "https://search.parallel.ai/mcp") else {
            throw RayWebError.invalidURL
        }
        let arguments: [String: Any] = [
            "objective": query,
            "search_queries": [query],
            "session_id": Self.sessionID()
        ]
        let params: [String: Any] = ["name": "web_search", "arguments": arguments]
        let bodyObject: [String: Any] = [
            "jsonrpc": "2.0",
            "id": 1,
            "method": "tools/call",
            "params": params
        ]
        let body = try Self.jsonData(bodyObject)
        let request = RayWebHTTPRequest(
            url: url,
            method: "POST",
            headers: [
                "Content-Type": "application/json",
                "Accept": "application/json",
                "User-Agent": "ray-agent"
            ],
            body: body,
            timeout: 6.0,
            safety: Self.publicEndpointSafety
        )
        let response = try await self.fetcher.fetch(request)
        try Self.checkStatus(response)
        guard let object = Self.jsonObject(response.data),
              let text = Self.mcpText(object),
              let data = text.data(using: .utf8),
              let parsed = Self.jsonObject(data) else {
            return []
        }
        let raw = parsed["results"] as? [[String: Any]] ?? []
        return raw.prefix(maxResults).map { item in
            let excerpts = item["excerpts"] as? [String] ?? []
            return RayWebSearchResult(
                title: item["title"] as? String ?? "",
                url: item["url"] as? String ?? "",
                snippet: String(excerpts.joined(separator: " ").prefix(500))
            )
        }
    }

    private func searchExa(query: String, maxResults: Int) async throws -> [RayWebSearchResult] {
        guard let url = URL(string: "https://mcp.exa.ai/mcp") else {
            throw RayWebError.invalidURL
        }
        let arguments: [String: Any] = ["query": query, "numResults": maxResults]
        let params: [String: Any] = ["name": "web_search_exa", "arguments": arguments]
        let bodyObject: [String: Any] = [
            "jsonrpc": "2.0",
            "id": 1,
            "method": "tools/call",
            "params": params
        ]
        let body = try Self.jsonData(bodyObject)
        let request = RayWebHTTPRequest(
            url: url,
            method: "POST",
            headers: [
                "Content-Type": "application/json",
                "Accept": "application/json, text/event-stream",
                "User-Agent": "ray-agent"
            ],
            body: body,
            timeout: 6.0,
            safety: Self.publicEndpointSafety
        )
        let response = try await self.fetcher.fetch(request)
        try Self.checkStatus(response)
        let rawText = response.text
        var payloadText = rawText
        if rawText.hasPrefix("event:") || rawText.contains("data:") {
            if let dataLine = rawText.split(separator: "\n").first(where: { $0.hasPrefix("data:") }) {
                payloadText = String(dataLine.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        guard let data = payloadText.data(using: .utf8),
              let rpc = Self.jsonObject(data),
              let payload = Self.mcpText(rpc),
              !payload.isEmpty else {
            return []
        }
        var results: [RayWebSearchResult] = []
        for block in payload.components(separatedBy: "\n---\n") {
            var title = ""
            var url = ""
            var highlights: [String] = []
            for line in block.components(separatedBy: "\n") {
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.hasPrefix("Title:") {
                    title = String(trimmed.dropFirst(6)).trimmingCharacters(in: .whitespacesAndNewlines)
                } else if trimmed.hasPrefix("URL:") {
                    url = String(trimmed.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines)
                } else if !trimmed.isEmpty && !trimmed.hasPrefix("Published:") && !trimmed.hasPrefix("Author:") && !trimmed.hasPrefix("Highlights:") {
                    highlights.append(trimmed)
                }
            }
            if !url.isEmpty {
                results.append(RayWebSearchResult(
                    title: title,
                    url: url,
                    snippet: String(highlights.joined(separator: " ").prefix(500))
                ))
            }
            if results.count >= maxResults {
                break
            }
        }
        return results
    }

    private func searchDDG(query: String, maxResults: Int) async throws -> [RayWebSearchResult] {
        guard let url = Self.url(base: "https://lite.duckduckgo.com/lite/", query: [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "kl", value: "ru-ru")
        ]) else {
            throw RayWebError.invalidURL
        }
        var headers = Self.browserHeaders
        headers["Accept"] = "text/html,*/*"
        let request = RayWebHTTPRequest(
            url: url,
            headers: headers,
            timeout: 8.0,
            maxBytes: 2 * 1024 * 1024,
            safety: Self.publicEndpointSafety
        )
        let response = try await self.fetcher.fetch(request)
        try Self.checkStatus(response)
        return RayWebHTML.parseDuckDuckGoLite(response.text, maxResults: maxResults)
    }

    // MARK: - Extraction

    /// Returns the JSON document `{ "pages": [...] }`. Each URL is validated and extracted
    /// independently so one blocked or failing entry does not discard the rest.
    public func extractJSON(urls rawUrls: [String], maxChars: Double?) async -> String {
        let requested = maxChars ?? 0
        let cap = requested.isFinite && requested > 0 ? min(50_000, Int(requested.rounded())) : 20_000
        let pages: [RayWebExtractPage] = await withTaskGroup(of: (Int, RayWebExtractPage).self) { group in
            for (index, rawURL) in rawUrls.enumerated() {
                group.addTask { [self] in
                    let page = await self.extractOne(rawURL: rawURL, maxChars: cap)
                    return (index, page)
                }
            }
            var collected: [Int: RayWebExtractPage] = [:]
            for await (index, page) in group {
                collected[index] = page
            }
            return (0 ..< rawUrls.count).compactMap { collected[$0] }
        }
        return RayJSONValue.object(["pages": .array(pages.map { $0.jsonValue })]).encodedString()
    }

    private func extractOne(rawURL: String, maxChars: Int) async -> RayWebExtractPage {
        guard let url = RayWebSafety.sanitizeURL(rawURL) else {
            return RayWebExtractPage(url: rawURL, content: nil, error: "invalid or non-http(s) url")
        }
        if RayWebSafety.isBlocklisted(url, blocklist: self.configuration.websiteBlocklist) {
            return RayWebExtractPage(url: url.absoluteString, content: nil, error: "blocked: host is on the website blocklist")
        }
        if RayWebSafety.urlCarriesSecrets(url) {
            return RayWebExtractPage(url: url.absoluteString, content: nil, error: "blocked: url carries credentials in its query string")
        }
        let verdict = await RayWebSafety.isSafePublicURL(url, blocklist: self.configuration.websiteBlocklist, resolver: self.resolver)
        if case let .blocked(reason) = verdict {
            return RayWebExtractPage(url: url.absoluteString, content: nil, error: reason)
        }
        let ceiling = min(maxChars * 3, 150_000)
        do {
            let content = try await self.fetchPage(url: url, maxLength: ceiling)
            return RayWebExtractPage(
                url: url.absoluteString,
                content: RayWebHTML.headTailTruncate(content, cap: maxChars),
                error: nil
            )
        } catch {
            if let webError = error as? RayWebError, webError == .cancelled {
                return RayWebExtractPage(url: url.absoluteString, content: nil, error: "the request was cancelled")
            }
            return RayWebExtractPage(url: url.absoluteString, content: nil, error: RayWebError.message(for: error))
        }
    }

    private func fetchPage(url: URL, maxLength: Int) async throws -> String {
        do {
            let direct = try await self.fetchDirect(url: url, maxLength: maxLength)
            if direct.count >= 200 && !Self.isBlockShell(direct) && direct != "No readable content" {
                return direct
            }
        } catch {
        }
        if let jina = await self.fetchWithJina(url: url, maxLength: maxLength), jina.count >= 100 {
            return jina
        }
        if let parallel = await self.fetchWithParallel(urlString: url.absoluteString, maxLength: maxLength), parallel.count >= 100 {
            return parallel
        }
        return try await self.fetchDirect(url: url, maxLength: maxLength)
    }

    private func fetchDirect(url: URL, maxLength: Int) async throws -> String {
        let safety = RayWebRequestSafety(
            blocklist: self.configuration.websiteBlocklist,
            rejectSecretQuery: true,
            requirePublicHost: true
        )
        let maxBytes = max(512 * 1024, min(maxLength * 8, 2 * 1024 * 1024))
        let request = RayWebHTTPRequest(
            url: url,
            headers: Self.browserHeaders,
            timeout: 6.0,
            maxBytes: maxBytes,
            safety: safety
        )
        let response = try await self.fetcher.fetch(request)
        try Self.checkStatus(response)
        return RayWebHTML.extractReadableText(response.text, maxLength: maxLength)
    }

    private func fetchWithJina(url: URL, maxLength: Int) async -> String? {
        guard let jinaURL = URL(string: "https://r.jina.ai/" + url.absoluteString) else { return nil }
        let maxBytes = max(512 * 1024, min(maxLength * 4, 2 * 1024 * 1024))
        let request = RayWebHTTPRequest(
            url: jinaURL,
            headers: ["Accept": "text/plain"],
            timeout: 6.0,
            maxBytes: maxBytes,
            safety: Self.publicEndpointSafety
        )
        do {
            let response = try await self.fetcher.fetch(request)
            guard (200 ..< 300).contains(response.statusCode) else { return nil }
            let content = response.text
            return content.isEmpty ? nil : String(content.prefix(maxLength))
        } catch {
            return nil
        }
    }

    private func fetchWithParallel(urlString: String, maxLength: Int) async -> String? {
        guard let url = URL(string: "https://search.parallel.ai/mcp") else { return nil }
        let arguments: [String: Any] = [
            "urls": [urlString],
            "objective": "Full article or documentation content",
            "session_id": Self.sessionID()
        ]
        let params: [String: Any] = ["name": "web_fetch", "arguments": arguments]
        let bodyObject: [String: Any] = [
            "jsonrpc": "2.0",
            "id": 1,
            "method": "tools/call",
            "params": params
        ]
        guard let body = try? Self.jsonData(bodyObject) else {
            return nil
        }
        let request = RayWebHTTPRequest(
            url: url,
            method: "POST",
            headers: [
                "Content-Type": "application/json",
                "Accept": "application/json",
                "User-Agent": "ray-agent"
            ],
            body: body,
            timeout: 6.0,
            safety: Self.publicEndpointSafety
        )
        do {
            let response = try await self.fetcher.fetch(request)
            guard (200 ..< 300).contains(response.statusCode) else { return nil }
            guard let object = Self.jsonObject(response.data),
                  let text = Self.mcpText(object),
                  let data = text.data(using: .utf8),
                  let parsed = Self.jsonObject(data) else {
                return nil
            }
            let raw = parsed["results"] as? [[String: Any]] ?? []
            guard let first = raw.first else { return nil }
            var content = (first["excerpts"] as? [String] ?? []).joined(separator: "\n\n")
            if let full = first["full_content"] as? String, !full.isEmpty {
                content = full
            }
            guard !content.isEmpty else { return nil }
            return String(content.prefix(maxLength))
        } catch {
            return nil
        }
    }

    // MARK: - Helpers

    private static let browserHeaders: [String: String] = [
        "Accept-Language": "ru-RU,ru;q=0.9,en;q=0.5",
        "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
    ]

    private static let publicEndpointSafety = RayWebRequestSafety(requirePublicHost: true)

    private static func isBlockShell(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("please enable javascript")
            || lower.contains("enable js")
            || lower.contains("cloudflare")
            || lower.contains("access denied")
            || lower.contains("captcha")
            || lower.contains("just a moment...")
            || lower.contains("ddos protection")
            || lower.contains("attention required")
    }

    private static func url(base: String, query: [URLQueryItem]) -> URL? {
        guard var components = URLComponents(string: base) else { return nil }
        components.queryItems = query
        return components.url
    }

    private static func sessionID() -> String {
        let raw = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        return "ray_" + String(raw.prefix(8))
    }

    private static func jsonData(_ object: Any) throws -> Data {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object) else {
            throw RayWebError.invalidResponse
        }
        return data
    }

    private static func jsonObject(_ data: Data) -> [String: Any]? {
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func mcpText(_ object: [String: Any]) -> String? {
        guard let result = object["result"] as? [String: Any],
              let content = result["content"] as? [[String: Any]],
              let first = content.first,
              let text = first["text"] as? String else {
            return nil
        }
        return text
    }

    private static func checkStatus(_ response: RayWebHTTPResponse) throws {
        guard (200 ..< 300).contains(response.statusCode) else {
            throw RayWebError.httpStatus(response.statusCode)
        }
    }
}
