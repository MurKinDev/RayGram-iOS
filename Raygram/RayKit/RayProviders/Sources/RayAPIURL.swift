import Foundation
import RayContracts

public typealias RayAPIURLError = RayEndpointError

/// Normalizes a user-supplied Base URL and derives the two method paths from it.
///
/// The Base URL is the API root including the user's prefix, e.g.
/// `https://host.example/gateway/v1/`. Methods are:
/// - `https://host.example/gateway/v1/chat/completions`
/// - `https://host.example/gateway/v1/models`
///
/// The prefix is preserved, `v1` is never duplicated, and a full method URL pasted by the user is
/// recognized and reduced to its root.
public enum RayAPIURL {
    public static func normalizeBaseURL(_ raw: String) -> Result<URL, RayAPIURLError> {
        RayEndpoint.normalizeBaseURL(raw)
    }

    public static func chatCompletionsURL(baseURL: URL) -> URL? {
        return self.url(baseURL: baseURL, method: "chat/completions")
    }

    public static func modelsURL(baseURL: URL) -> URL? {
        return self.url(baseURL: baseURL, method: "models")
    }

    /// Path shown to the user: no query, no credentials, no secret.
    public static func displayPath(baseURL: URL) -> String {
        let path = baseURL.path
        if path.isEmpty || path == "/" {
            return "/chat/completions"
        }
        return path + "/chat/completions"
    }

    public static func displayModelsPath(baseURL: URL) -> String {
        let path = baseURL.path
        if path.isEmpty || path == "/" {
            return "/models"
        }
        return path + "/models"
    }

    private static func url(baseURL: URL, method: String) -> URL? {
        var base = baseURL.absoluteString
        while base.hasSuffix("/") {
            base.removeLast()
        }
        guard let url = URL(string: base + "/" + method) else { return nil }
        return url
    }

    /// The last four characters of the key, for the settings row. Never the whole key.
    public static func maskedSecret(_ secret: String) -> String? {
        let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.count <= 4 {
            return String(repeating: "•", count: trimmed.count)
        }
        return "••••" + String(trimmed.suffix(4))
    }
}
