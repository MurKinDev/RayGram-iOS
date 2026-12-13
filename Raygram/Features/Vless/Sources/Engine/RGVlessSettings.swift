import Foundation
import TelegramCore
import RGCore
import RGFeaturesShared

// Settings of «VPN по подписке». Global: Telegram's proxy is shared by every account of the app.
// The loopback port is in RGFeaturesShared (the extensions must recognise the loopback entry).

public struct RGVlessSavedProxy: Codable, Equatable, RGSettingValue {
    public var enabled: Bool
    public var activeServer: ProxyServerSettings?

    public init(enabled: Bool, activeServer: ProxyServerSettings?) {
        self.enabled = enabled
        self.activeServer = activeServer
    }
}

public enum RGVlessSettings {
    public static let enabled = RGSetting<Bool>("vless.enabled", default: false)
    /// Identity of the chosen server (`RGVlessServer.id`), "" = none.
    public static let selectedServer = RGSetting<String>("vless.selectedServer", default: "")
    /// Send a random installation id (`x-hwid`) with subscription requests. Off: panels that limit
    /// devices by it will refuse; the user decides.
    public static let sendHwid = RGSetting<Bool>("vless.sendHwid", default: false)
    /// The random id itself, created on first use. Never derived from the device.
    public static let hwid = RGSetting<String>("vless.hwid", default: "", flags: [.noExport])
    /// Telegram's proxy state before the VPN took it over, restored when the VPN is switched off.
    public static let previousProxy = RGSetting<RGVlessSavedProxy?>("vless.previousProxy", default: nil, flags: [.noExport])
    /// Credentials of the loopback SOCKS5 listener (the same pair is in Telegram's proxy entry).
    public static let inboundUser = RGSetting<String>("vless.inboundUser", default: "", flags: [.noExport])
    public static let inboundPassword = RGSetting<String>("vless.inboundPassword", default: "", flags: [.noExport])

    static func declare() {
        let _ = RGVlessSettings.enabled
        let _ = RGVlessSettings.selectedServer
        let _ = RGVlessSettings.sendHwid
        let _ = RGVlessSettings.hwid
        let _ = RGVlessSettings.previousProxy
        let _ = RGVlessSettings.inboundUser
        let _ = RGVlessSettings.inboundPassword
    }

    /// The installation id for `x-hwid`, created when first needed.
    static func installationId() -> String {
        let current = RGVlessSettings.hwid.value
        if !current.isEmpty {
            return current
        }
        let value = UUID().uuidString
        RGVlessSettings.hwid.set(value)
        return value
    }
}
