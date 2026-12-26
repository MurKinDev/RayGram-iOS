import Foundation
import RayContracts

public enum RayWebTools {
    public static let names: Set<String> = ["web_search", "web_extract"]

    /// Builds both web tools sharing one cache. Without an explicit fetcher, requests go through
    /// URLSession with the app's proxy policy.
    public static func make(
        configuration: RayWebConfiguration = .default,
        transport: RayTransportPolicy = .direct,
        fetcher: (any RayWebFetcher)? = nil,
        cache: RayWebResultCache? = nil,
        resolver: RayWebResolver = .system
    ) -> [RayTool] {
        let actualFetcher: any RayWebFetcher
        if let fetcher {
            actualFetcher = fetcher
        } else {
            actualFetcher = RayWebHTTPClient(transport: transport, resolver: resolver)
        }
        let engine = RayWebEngine(
            configuration: configuration,
            fetcher: actualFetcher,
            cache: cache ?? RayWebResultCache(),
            resolver: resolver
        )
        return [RayWebSearchTool(engine: engine), RayWebExtractTool(engine: engine)]
    }
}

public struct RayWebSearchTool: RayTool {
    public let definition = RayToolDefinition(
        name: "web_search",
        description: "Search the web using a fast multi-engine search (Brave, Tavily, Parallel, Exa, DuckDuckGo) and return titles, URLs and snippets. For real questions follow up with `web_extract` on the promising URLs — snippets alone are rarely enough.",
        parameters: RayToolSchema(parameters: [
            RayToolParameter(name: "query", type: .string, description: "Search query.", required: true),
            RayToolParameter(name: "maxResults", type: .number, description: "Maximum results (default 5, cap 10).", required: false)
        ]),
        access: .owner,
        category: "web",
        effectClass: .localRead,
        timeoutMilliseconds: 30_000,
        outputLimit: 8_000,
        consequences: "Sends the search query to the selected internet search provider."
    )

    private let engine: RayWebEngine

    public init(engine: RayWebEngine) {
        self.engine = engine
    }

    public func execute(arguments: RayJSONValue, context: RayToolExecutionContext) async -> RayToolResult {
        guard context.authorization.allowNetwork else {
            return self.result(status: .denied, output: Self.errorOutput("network access is disabled"))
        }
        let values = arguments.objectValue ?? [:]
        let query = (values["query"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            return self.result(status: .error, output: Self.errorOutput("`query` is required."))
        }
        let requested = values["maxResults"]?.doubleValue ?? 0
        let maxResults = requested.isFinite && requested > 0 ? min(10, max(1, Int(requested.rounded()))) : 5
        do {
            let output = try await self.engine.searchJSON(query: query, maxResults: maxResults)
            if Task.isCancelled {
                return self.result(status: .interrupted, output: "[cancelled]")
            }
            return self.result(status: .ok, output: output)
        } catch {
            if Task.isCancelled {
                return self.result(status: .interrupted, output: "[cancelled]")
            }
            if let webError = error as? RayWebError, webError == .cancelled {
                return self.result(status: .interrupted, output: "[cancelled]")
            }
            return self.result(status: .error, output: Self.errorOutput("search failed: \(RayWebError.message(for: error))"))
        }
    }

    private func result(status: RayToolResultStatus, output: String) -> RayToolResult {
        return RayToolResult(
            callID: RayToolCallID(self.definition.name),
            name: self.definition.name,
            status: status,
            output: output,
            durationMilliseconds: 0
        )
    }

    private static func errorOutput(_ message: String) -> String {
        return RayJSONValue.object(["error": .string(message)]).encodedString()
    }
}

public struct RayWebExtractTool: RayTool {
    public let definition = RayToolDefinition(
        name: "web_extract",
        description: "Read the full text content of one or more public http(s) URLs (max 3). JS-heavy and bot-walled sites are handled through a reader proxy with a direct fetch fallback.",
        parameters: RayToolSchema(parameters: [
            RayToolParameter(name: "urls", type: .array, description: "Absolute http(s) URLs to read (1..3).", required: true, itemType: .string),
            RayToolParameter(name: "maxChars", type: .number, description: "Character cap per page (default 20000).", required: false)
        ]),
        access: .owner,
        category: "web",
        effectClass: .localRead,
        timeoutMilliseconds: 45_000,
        outputLimit: 24_000,
        consequences: "Opens the requested public web pages and sends the extracted text back to the model."
    )

    private let engine: RayWebEngine

    public init(engine: RayWebEngine) {
        self.engine = engine
    }

    public func execute(arguments: RayJSONValue, context: RayToolExecutionContext) async -> RayToolResult {
        guard context.authorization.allowNetwork else {
            return self.result(status: .denied, output: Self.errorOutput("network access is disabled"))
        }
        let values = arguments.objectValue ?? [:]
        let rawValues = values["urls"]?.arrayValue ?? []
        let rawURLs = rawValues.compactMap { $0.stringValue }
        guard rawURLs.count == rawValues.count, (1 ... 3).contains(rawURLs.count) else {
            return self.result(status: .error, output: Self.errorOutput("`urls` must contain 1 to 3 absolute http(s) URLs."))
        }
        let requested = values["maxChars"]?.doubleValue
        let output = await self.engine.extractJSON(urls: rawURLs, maxChars: requested)
        if Task.isCancelled {
            return self.result(status: .interrupted, output: "[cancelled]")
        }
        return self.result(status: .ok, output: output)
    }

    private func result(status: RayToolResultStatus, output: String) -> RayToolResult {
        return RayToolResult(
            callID: RayToolCallID(self.definition.name),
            name: self.definition.name,
            status: status,
            output: output,
            durationMilliseconds: 0
        )
    }

    private static func errorOutput(_ message: String) -> String {
        return RayJSONValue.object(["error": .string(message)]).encodedString()
    }
}
