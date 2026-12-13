import Foundation
import BuildConfig

public struct RGConfig: Codable {
    public var apiUrl: String = "https://api.raygram.app"
    public var webappUrl: String = "https://my.raygram.app"
    public var botUsername: String = "RaygramBot"
    public var publicKey: String?
    public var iaps: [String] = []
}

private func parseRGConfig(_ jsonString: String) -> SGConfig {
    let jsonData = Data(jsonString.utf8)
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    return (try? decoder.decode(SGConfig.self, from: jsonData)) ?? SGConfig()
}

private let baseAppBundleId = Bundle.main.bundleIdentifier!
private let buildConfig = BuildConfig(baseAppBundleId: baseAppBundleId)
public let RG_CONFIG: SGConfig = parseRGConfig(buildConfig.sgConfig)
public let RG_API_WEBAPP_URL_PARSED = URL(string: RG_CONFIG.webappUrl)!
public typealias SGConfig = RGConfig
public let SG_CONFIG: RGConfig = RG_CONFIG
public let SG_API_WEBAPP_URL_PARSED = RG_API_WEBAPP_URL_PARSED
