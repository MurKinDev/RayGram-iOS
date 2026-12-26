import Foundation
import RayContracts

/// Maps a provider's HTTP status to a typed failure. The mapper never reads or returns the response
/// body: error bodies can contain keys, prompts or chat text.
public enum RayHTTPErrorMapper {
    public static func failure(status: Int, retryAfter: String?) -> RayProviderFailure? {
        switch status {
        case 200 ... 299:
            return nil
        case 401:
            return RayProviderFailure(kind: .unauthorized)
        case 403:
            return RayProviderFailure(kind: .forbidden)
        case 404:
            return RayProviderFailure(kind: .modelUnavailable)
        case 429:
            return RayProviderFailure(kind: .rateLimited(retryAfterSeconds: self.retryAfterSeconds(retryAfter)))
        default:
            return RayProviderFailure(kind: .server(status: status))
        }
    }

    public static func retryAfterSeconds(_ value: String?) -> Int? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        if let seconds = Int(trimmed) {
            return max(0, seconds)
        }
        return nil
    }
}
