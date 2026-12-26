import Foundation

/// User-configurable settings of the web tools. Keyless providers work with the defaults; API
/// keys and a self-hosted SearXNG address are optional.
public struct RayWebConfiguration: Equatable, Sendable {
    /// Explicit provider: brave, tavily, searxng, parallel, exa or ddg. Empty / nil uses the
    /// automatic cascade: configured keys, then keyless Parallel, Exa and DuckDuckGo.
    public var backend: String?
    public var braveApiKey: String?
    public var tavilyApiKey: String?
    public var searxngURL: String?
    /// Domains that `web_extract` must never open. Subdomains are covered too.
    public var websiteBlocklist: [String]

    public init(
        backend: String? = nil,
        braveApiKey: String? = nil,
        tavilyApiKey: String? = nil,
        searxngURL: String? = nil,
        websiteBlocklist: [String] = []
    ) {
        self.backend = backend
        self.braveApiKey = braveApiKey
        self.tavilyApiKey = tavilyApiKey
        self.searxngURL = searxngURL
        self.websiteBlocklist = websiteBlocklist
    }

    public static let `default` = RayWebConfiguration()

    var resolvedBackend: String {
        return (self.backend ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    var resolvedBraveApiKey: String? {
        return Self.trimmed(self.braveApiKey)
    }

    var resolvedTavilyApiKey: String? {
        return Self.trimmed(self.tavilyApiKey)
    }

    var resolvedSearxngURL: String? {
        return Self.trimmed(self.searxngURL)
    }

    private static func trimmed(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
