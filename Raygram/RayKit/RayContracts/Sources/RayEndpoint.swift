import Foundation

public enum RayEndpointError: Error, Equatable, Sendable {
    case empty
    case notAURL
    case requiresHTTPS
    case credentialsInURL
    case missingHost

    public var localizedDescription: String {
        switch self {
        case .empty: return "the API address is empty"
        case .notAURL: return "the API address is not a valid URL"
        case .requiresHTTPS: return "only HTTPS addresses are allowed"
        case .credentialsInURL: return "credentials must not be part of the address"
        case .missingHost: return "the address has no host"
        }
    }
}

/// One canonical root for the provider, SQL storage and authorization checks.
public enum RayEndpoint {
    public static func normalizeBaseURL(_ raw: String) -> Result<URL, RayEndpointError> {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.empty) }
        guard var components = URLComponents(string: trimmed) else { return .failure(.notAURL) }
        guard let scheme = components.scheme?.lowercased(), scheme == "https" else {
            return .failure(.requiresHTTPS)
        }
        if components.user != nil || components.password != nil {
            return .failure(.credentialsInURL)
        }
        guard let host = components.host, !host.isEmpty else {
            return .failure(.missingHost)
        }
        components.query = nil
        components.fragment = nil

        var path = components.path
        // Remove the trailing slash first: a pasted method URL often ends with one, and the method
        // suffix must still be recognized.
        while path.hasSuffix("/") {
            path.removeLast()
        }
        let methodSuffixes = ["/chat/completions", "/completions", "/models"]
        let lowercased = path.lowercased()
        for suffix in methodSuffixes {
            if lowercased.hasSuffix(suffix) {
                path = String(path.dropLast(suffix.count))
                break
            }
        }
        while path.hasSuffix("/") {
            path.removeLast()
        }
        // A pasted method URL may still carry the trailing slash after the method (handled above);
        // an empty path is the host root.
        components.path = path
        components.percentEncodedQuery = nil

        guard let base = components.url else { return .failure(.notAURL) }
        return .success(base)
    }

    public static func address(_ raw: String) -> String? {
        guard case let .success(url) = self.normalizeBaseURL(raw) else { return nil }
        return url.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }
}
