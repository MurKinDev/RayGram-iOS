import XCTest
import RayContracts

private func testResponse(status: Int = 200, body: String, contentType: String = "application/json") -> RayWebHTTPResponse {
    return RayWebHTTPResponse(
        statusCode: status,
        headers: ["content-type": contentType],
        data: Data(body.utf8)
    )
}

private final class RayWebMockFetcher: RayWebFetcher, @unchecked Sendable {
    struct Record {
        let url: String
        let method: String
        let headers: [String: String]
        let body: String?
    }

    private let lock = NSLock()
    private var recorded: [Record] = []
    private let handler: @Sendable (RayWebHTTPRequest) async throws -> RayWebHTTPResponse

    init(handler: @escaping @Sendable (RayWebHTTPRequest) async throws -> RayWebHTTPResponse) {
        self.handler = handler
    }

    func fetch(_ request: RayWebHTTPRequest) async throws -> RayWebHTTPResponse {
        self.lock.lock()
        self.recorded.append(Record(
            url: request.url.absoluteString,
            method: request.method,
            headers: request.headers,
            body: request.body.flatMap { String(data: $0, encoding: .utf8) }
        ))
        self.lock.unlock()
        return try await self.handler(request)
    }

    var requests: [Record] {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.recorded
    }
}

private actor RayWebCounter {
    private var value = 0

    func increment() {
        self.value += 1
    }

    func current() -> Int {
        return self.value
    }
}

private let rayWebDDGSampleHTML = """
<table>
<tr><td>1.</td><td><a rel="nofollow" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.com%2Fpage%3Fa%3D1&amp;rut=abc" class="result-link">Example &amp; Page</a></td></tr>
<tr><td></td><td class="result-snippet">First <b>snippet</b> here.</td></tr>
<tr><td>2.</td><td><a href="https://second.example/" class='result-link'>Second</a></td></tr>
<tr><td class="result-snippet">Second snippet</td></tr>
</table>
"""

private func rayWebDDGResultsHTML(count: Int) -> String {
    var rows = "<table>"
    for index in 0 ..< count {
        rows += "<tr><td><a href=\"https://result\(index).example/\" class=\"result-link\">Result \(index)</a></td></tr>"
        rows += "<tr><td class=\"result-snippet\">Snippet \(index)</td></tr>"
    }
    rows += "</table>"
    return rows
}

final class RayWebTests: XCTestCase {
    // MARK: - Safety

    func testSafetyBlocksPrivateLocalAndCredentialTargets() async throws {
        let blocked = [
            "http://127.0.0.1/",
            "http://10.0.0.1/",
            "http://172.16.1.1/",
            "http://192.168.1.1/",
            "http://100.64.0.1/",
            "http://169.254.169.254/latest/meta-data",
            "http://0.0.0.0/",
            "http://[::1]/",
            "http://[fc00::1]/",
            "http://[fe80::1]/",
            "http://localhost/",
            "http://printer.local/",
            "http://service.internal/",
            "https://user:pass@example.com/"
        ]
        for value in blocked {
            let url = try XCTUnwrap(URL(string: value))
            let verdict = await RayWebSafety.isSafePublicURL(url)
            XCTAssertFalse(verdict.isAllowed, "should block \(value)")
        }

        let publicURL = try XCTUnwrap(URL(string: "https://93.184.216.34/path"))
        let allowed = await RayWebSafety.isSafePublicURL(publicURL)
        XCTAssertTrue(allowed.isAllowed)
    }

    func testSafetyUsesDNSResolverAndBlocksAnyPrivateAnswer() async throws {
        let publicResolver = RayWebResolver { _ in ["93.184.216.34"] }
        let publicURL = try XCTUnwrap(URL(string: "https://public.example/"))
        let allowed = await RayWebSafety.isSafePublicURL(publicURL, resolver: publicResolver)
        XCTAssertTrue(allowed.isAllowed)

        let mixedResolver = RayWebResolver { _ in ["93.184.216.34", "10.0.0.5"] }
        let blocked = await RayWebSafety.isSafePublicURL(publicURL, resolver: mixedResolver)
        XCTAssertFalse(blocked.isAllowed)
        XCTAssertEqual(blocked.reason, "blocked: URL targets a private or internal network address")

        let emptyResolver = RayWebResolver { _ in [] }
        let unresolved = await RayWebSafety.isSafePublicURL(publicURL, resolver: emptyResolver)
        XCTAssertFalse(unresolved.isAllowed)
        XCTAssertEqual(unresolved.reason, "blocked: hostname does not resolve")
    }

    func testSecretParametersAndBlocklist() throws {
        let secret = try XCTUnwrap(URL(string: "https://example.com/search?api_key=1"))
        XCTAssertTrue(RayWebSafety.urlCarriesSecrets(secret))
        let token = try XCTUnwrap(URL(string: "https://example.com/?access_token=abc"))
        XCTAssertTrue(RayWebSafety.urlCarriesSecrets(token))
        let normal = try XCTUnwrap(URL(string: "https://example.com/?q=hello"))
        XCTAssertFalse(RayWebSafety.urlCarriesSecrets(normal))

        let base = try XCTUnwrap(URL(string: "https://sub.example.com/page"))
        XCTAssertTrue(RayWebSafety.isBlocklisted(base, blocklist: ["example.com"]))
        XCTAssertTrue(RayWebSafety.isBlocklisted(base, blocklist: ["https://Example.com/path"]))
        XCTAssertFalse(RayWebSafety.isBlocklisted(base, blocklist: ["notexample.com"]))
    }

    // MARK: - HTML

    func testHeadTailTruncationKeepsBothEnds() {
        let short = "short text"
        XCTAssertEqual(RayWebHTML.headTailTruncate(short, cap: 50), short)

        let long = String(repeating: "a", count: 100)
        let truncated = RayWebHTML.headTailTruncate(long, cap: 60)
        XCTAssertTrue(truncated.hasPrefix(String(repeating: "a", count: 42)))
        XCTAssertTrue(truncated.hasSuffix(String(repeating: "a", count: 15)))
        XCTAssertTrue(truncated.contains("43 characters omitted"))
    }

    func testDuckDuckGoLiteParserDecodesLinksAndSnippets() {
        let results = RayWebHTML.parseDuckDuckGoLite(rayWebDDGSampleHTML, maxResults: 5)
        XCTAssertEqual(results.count, 2)
        XCTAssertEqual(results[0].title, "Example & Page")
        XCTAssertEqual(results[0].url, "https://example.com/page?a=1")
        XCTAssertEqual(results[0].snippet, "First snippet here.")
        XCTAssertEqual(results[1].title, "Second")
        XCTAssertEqual(results[1].url, "https://second.example/")
        XCTAssertEqual(results[1].snippet, "Second snippet")
    }

    // MARK: - Cache

    func testCacheCoalescesConcurrentRequests() async throws {
        let cache = RayWebResultCache(ttlMilliseconds: 60_000)
        let counter = RayWebCounter()
        let firstTask = Task {
            try await cache.wrap(key: "same") {
                await counter.increment()
                try await Task.sleep(nanoseconds: 40_000_000)
                return "value"
            }
        }
        let secondTask = Task {
            try await cache.wrap(key: "same") {
                await counter.increment()
                try await Task.sleep(nanoseconds: 40_000_000)
                return "value"
            }
        }
        let firstValue = try await firstTask.value
        let secondValue = try await secondTask.value
        XCTAssertEqual(firstValue, "value")
        XCTAssertEqual(secondValue, "value")
        let count = await counter.current()
        XCTAssertEqual(count, 1)
        XCTAssertEqual(RayWebResultCache.bucketLimit(4), 5)
        XCTAssertEqual(RayWebResultCache.bucketLimit(9), 10)
    }

    // MARK: - Search

    func testKeylessSearchUsesParallelAndBucketsCache() async throws {
        let fetcher = RayWebMockFetcher { request in
            if request.url.host == "search.parallel.ai" {
                return testResponse(body: #"{"jsonrpc":"2.0","id":1,"result":{"content":[{"type":"text","text":"{\"results\":[{\"title\":\"Parallel result\",\"url\":\"https://parallel.example/\",\"excerpts\":[\"one\",\"two\"]}]}"}]}}"#)
            }
            return testResponse(status: 500, body: "unexpected")
        }
        let engine = RayWebEngine(configuration: .default, fetcher: fetcher)
        let first = try await engine.searchJSON(query: "swift", maxResults: 4)
        let second = try await engine.searchJSON(query: "swift", maxResults: 5)
        XCTAssertEqual(fetcher.requests.count, 1)
        XCTAssertTrue(fetcher.requests[0].url.contains("search.parallel.ai"))
        XCTAssertNotNil(fetcher.requests[0].body?.contains("web_search"))

        let firstObject = RayJSONValue.object(fromJSONString: first)
        XCTAssertEqual(firstObject?["results"]?.arrayValue?.count, 1)
        XCTAssertEqual(firstObject?["results"]?.arrayValue?.first?.objectValue?["title"]?.stringValue, "Parallel result")
        XCTAssertEqual(firstObject?["results"]?.arrayValue?.first?.objectValue?["snippet"]?.stringValue, "one two")
        let secondObject = RayJSONValue.object(fromJSONString: second)
        XCTAssertEqual(secondObject?["results"]?.arrayValue?.count, 1)
    }

    func testSearchCascadeFallsBackThroughExaToDuckDuckGo() async throws {
        let fetcher = RayWebMockFetcher { request in
            switch request.url.host {
            case "search.parallel.ai":
                return testResponse(status: 500, body: "down")
            case "mcp.exa.ai":
                return testResponse(status: 503, body: "down")
            case "lite.duckduckgo.com":
                return testResponse(body: rayWebDDGResultsHTML(count: 3), contentType: "text/html")
            default:
                return testResponse(status: 404, body: "not found")
            }
        }
        let engine = RayWebEngine(configuration: .default, fetcher: fetcher)
        let output = try await engine.searchJSON(query: "fallback", maxResults: 5)
        let object = RayJSONValue.object(fromJSONString: output)
        let results = object?["results"]?.arrayValue ?? []
        XCTAssertEqual(results.count, 3)
        XCTAssertEqual(results.first?.objectValue?["title"]?.stringValue, "Result 0")
        XCTAssertEqual(fetcher.requests.map { $0.url }.compactMap { URL(string: $0)?.host }, ["search.parallel.ai", "mcp.exa.ai", "lite.duckduckgo.com"])
        XCTAssertTrue(fetcher.requests.last?.url.contains("kl=ru-ru") == true)
    }

    func testExplicitBraveBackendUsesKeyAndRequestPayload() async throws {
        let fetcher = RayWebMockFetcher { request in
            if request.url.host == "api.search.brave.com" {
                return testResponse(body: #"{"web":{"results":[{"title":"Brave","url":"https://brave.example/","description":"from brave"}]}}"#)
            }
            return testResponse(status: 500, body: "unexpected")
        }
        let config = RayWebConfiguration(backend: "brave", braveApiKey: "secret-token")
        let engine = RayWebEngine(configuration: config, fetcher: fetcher)
        let output = try await engine.searchJSON(query: "query", maxResults: 5)
        let object = RayJSONValue.object(fromJSONString: output)
        let first = object?["results"]?.arrayValue?.first?.objectValue
        XCTAssertEqual(first?["title"]?.stringValue, "Brave")
        XCTAssertEqual(first?["snippet"]?.stringValue, "from brave")
        XCTAssertEqual(fetcher.requests.count, 1)
        XCTAssertEqual(fetcher.requests[0].headers["X-Subscription-Token"], "secret-token")
        XCTAssertTrue(fetcher.requests[0].url.contains("api.search.brave.com"))
    }

    func testExaSseResponseIsParsed() async throws {
        let response = """
        event: message
        data: {"jsonrpc":"2.0","id":1,"result":{"content":[{"text":"Title: Exa Title\\nURL: https://exa.example/\\nHighlights:\\nline one\\nline two"}]}}
        """
        let fetcher = RayWebMockFetcher { request in
            if request.url.host == "mcp.exa.ai" {
                return testResponse(body: response, contentType: "text/event-stream")
            }
            return testResponse(status: 500, body: "unexpected")
        }
        let config = RayWebConfiguration(backend: "exa")
        let engine = RayWebEngine(configuration: config, fetcher: fetcher)
        let output = try await engine.searchJSON(query: "exa", maxResults: 5)
        let object = RayJSONValue.object(fromJSONString: output)
        let first = object?["results"]?.arrayValue?.first?.objectValue
        XCTAssertEqual(first?["title"]?.stringValue, "Exa Title")
        XCTAssertEqual(first?["url"]?.stringValue, "https://exa.example/")
        XCTAssertEqual(first?["snippet"]?.stringValue, "line one line two")
    }

    // MARK: - Extraction

    func testExtractionStripsHiddenMarkupAndKeepsReadableText() async throws {
        let paragraph = String(repeating: "OpenAI research and documentation. ", count: 20)
        let html = "<html><body><nav>menu</nav><article><h1>Title</h1><p>\(paragraph)</p><script>alert(1)</script></article></body></html>"
        let fetcher = RayWebMockFetcher { _ in
            return testResponse(body: html, contentType: "text/html; charset=utf-8")
        }
        let engine = RayWebEngine(configuration: .default, fetcher: fetcher)
        let output = await engine.extractJSON(urls: ["https://93.184.216.34/page"], maxChars: 1000)
        let pages = RayJSONValue.object(fromJSONString: output)?["pages"]?.arrayValue ?? []
        XCTAssertEqual(pages.count, 1)
        let content = pages[0].objectValue?["content"]?.stringValue ?? ""
        XCTAssertTrue(content.contains("OpenAI research"))
        XCTAssertFalse(content.contains("alert(1)"))
        XCTAssertFalse(content.contains("menu"))
        XCTAssertEqual(fetcher.requests.count, 1)
    }

    func testExtractionRejectsUnsafeUrlsIndividually() async throws {
        let fetcher = RayWebMockFetcher { _ in
            return testResponse(body: "should not be fetched")
        }
        let engine = RayWebEngine(configuration: .default, fetcher: fetcher)
        let output = await engine.extractJSON(
            urls: ["http://127.0.0.1/", "https://example.com/?token=abc", "not a url"],
            maxChars: nil
        )
        let pages = RayJSONValue.object(fromJSONString: output)?["pages"]?.arrayValue ?? []
        XCTAssertEqual(pages.count, 3)
        XCTAssertEqual(pages[0].objectValue?["error"]?.stringValue, "blocked: URL targets a private or internal network address")
        XCTAssertEqual(pages[1].objectValue?["error"]?.stringValue, "blocked: url carries credentials in its query string")
        XCTAssertEqual(pages[2].objectValue?["error"]?.stringValue, "invalid or non-http(s) url")
        XCTAssertTrue(fetcher.requests.isEmpty)
    }

    func testExtractionHonoursBlocklistAndHeadTailCap() async throws {
        let html = "<html><body><main><p>\(String(repeating: "abcdefghij", count: 60))</p></main></body></html>"
        let fetcher = RayWebMockFetcher { _ in
            return testResponse(body: html, contentType: "text/html")
        }
        let blockedEngine = RayWebEngine(
            configuration: RayWebConfiguration(websiteBlocklist: ["93.184.216.34"]),
            fetcher: fetcher
        )
        let blocked = await blockedEngine.extractJSON(urls: ["https://93.184.216.34/"], maxChars: nil)
        let blockedPage = RayJSONValue.object(fromJSONString: blocked)?["pages"]?.arrayValue?.first?.objectValue
        XCTAssertEqual(blockedPage?["error"]?.stringValue, "blocked: host is on the website blocklist")
        XCTAssertTrue(fetcher.requests.isEmpty)

        let engine = RayWebEngine(configuration: .default, fetcher: fetcher)
        let output = await engine.extractJSON(urls: ["https://93.184.216.34/"], maxChars: 100)
        let content = RayJSONValue.object(fromJSONString: output)?["pages"]?.arrayValue?.first?.objectValue?["content"]?.stringValue ?? ""
        XCTAssertTrue(content.contains("characters omitted — middle of the page"))
    }

    func testExtractionFallsBackToReaderProxyForBotWalls() async throws {
        let jinaText = String(repeating: "Readable article content. ", count: 20)
        let fetcher = RayWebMockFetcher { request in
            if request.url.host == "r.jina.ai" {
                return testResponse(body: jinaText, contentType: "text/plain")
            }
            return testResponse(body: "<html><body>Cloudflare — please enable JavaScript</body></html>", contentType: "text/html")
        }
        let engine = RayWebEngine(configuration: .default, fetcher: fetcher)
        let output = await engine.extractJSON(urls: ["https://93.184.216.34/blocked"], maxChars: 500)
        let content = RayJSONValue.object(fromJSONString: output)?["pages"]?.arrayValue?.first?.objectValue?["content"]?.stringValue ?? ""
        XCTAssertTrue(content.contains("Readable article content."))
        XCTAssertTrue(fetcher.requests.contains(where: { $0.url.contains("r.jina.ai") }))
    }

    // MARK: - Tools

    func testToolsExposeDefinitionsAndAuthorization() async throws {
        let fetcher = RayWebMockFetcher { _ in
            return testResponse(body: rayWebDDGResultsHTML(count: 1), contentType: "text/html")
        }
        let tools = RayWebTools.make(configuration: RayWebConfiguration(backend: "ddg"), transport: .direct, fetcher: fetcher)
        XCTAssertEqual(Set(tools.map { $0.definition.name }), RayWebTools.names)
        let search = try XCTUnwrap(tools.first(where: { $0.definition.name == "web_search" }))
        XCTAssertEqual(search.definition.access, .owner)
        XCTAssertEqual(search.definition.category, "web")
        let extract = try XCTUnwrap(tools.first(where: { $0.definition.name == "web_extract" }))
        XCTAssertEqual(extract.definition.access, .owner)
        XCTAssertEqual(extract.definition.timeoutMilliseconds, 45_000)

        let denied = await search.execute(arguments: .object(["query": .string("x")]), context: self.makeContext(allowNetwork: false))
        XCTAssertEqual(denied.status, .denied)

        let empty = await search.execute(arguments: .object(["query": .string("   ")]), context: self.makeContext())
        XCTAssertEqual(empty.status, .error)

        let ok = await search.execute(arguments: .object(["query": .string("hello"), "maxResults": .double(5)]), context: self.makeContext())
        XCTAssertEqual(ok.status, .ok)
        let resultObject = RayJSONValue.object(fromJSONString: ok.output)
        XCTAssertEqual(resultObject?["results"]?.arrayValue?.first?.objectValue?["title"]?.stringValue, "Result 0")

        let tooMany = await extract.execute(
            arguments: .object(["urls": .array([.string("https://a.example/"), .string("https://b.example/"), .string("https://c.example/"), .string("https://d.example/")])]),
            context: self.makeContext()
        )
        XCTAssertEqual(tooMany.status, .error)
    }

    private func makeContext(allowNetwork: Bool = true) -> RayToolExecutionContext {
        let authorization = RayAuthorization(
            allowedToolNames: RayWebTools.names,
            allowedOrigins: [.owner, .tool, .system],
            allowNetwork: allowNetwork
        )
        return RayToolExecutionContext(
            accountID: RayAccountID("a"),
            sessionID: RaySessionID("s"),
            turnID: RayTurnID("t"),
            operationID: RayOperationID("op"),
            model: "model",
            messageCount: 1,
            iteration: 1,
            authorization: authorization,
            accessPolicy: RayAccessPolicy(),
            clientContext: nil,
            approvedEffect: nil,
            now: Date(timeIntervalSince1970: 0),
            timeZone: TimeZone(secondsFromGMT: 0) ?? TimeZone.current,
            locale: Locale(identifier: "en_US")
        )
    }
}
