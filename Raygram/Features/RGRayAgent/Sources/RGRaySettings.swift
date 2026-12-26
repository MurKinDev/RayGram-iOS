import RayContracts
import Foundation
import RGCore

/// Per-account switches of the Ray feature. Secrets are not settings: they live in the Keychain.
/// Local chat membership is resolved per turn. Transfer, storage and actions are independent.
public enum RGRaySettings {
    public static let isEnabled = RGAccountSetting<Bool>("ray.enabled", default: false)
    static let pulseEnabled = RGAccountSetting<Bool>("ray.pulse", default: false, flags: [.noExport])
    public static let showInChats = RGAccountSetting<Bool>("ray.showInChats", default: true)
    public static let keepHistory = RGAccountSetting<Bool>("ray.keepHistory", default: true)
    public static let activeProfile = RGAccountSetting<String>("ray.activeProfile", default: "")
    public static let activeSession = RGAccountSetting<String>("ray.activeSession", default: "")

    // Never reinterpret legacy allowlist values as exclusions.
    public static let excludedPeers = RGAccountSetting<Set<RGPeerKey>>("ray.excludedPeers", default: [])
    public static let allowContextTransfer = RGAccountSetting<Bool>("ray.allowTransfer", default: false)
    public static let transferConsentKey = RGAccountSetting<String>("ray.transferConsentKey", default: "")
    public static let allowMutatingActions = RGAccountSetting<Bool>("ray.allowActions", default: false)
    public static let allowStorage = RGAccountSetting<Bool>("ray.allowStorage", default: false)
    public static let enabledTools = RGAccountSetting<String>("ray.enabledTools", default: "")
    public static let allowWebSearch = RGAccountSetting<Bool>("ray.webSearch", default: true)
    public static let webBackend = RGAccountSetting<String>("ray.webBackend", default: "")
    public static let webSearxngURL = RGAccountSetting<String>("ray.webSearxngUrl", default: "")
    public static let webBlocklist = RGAccountSetting<String>("ray.webBlocklist", default: "")

    /// Touches every declaration so the settings registry knows it before export, search and
    /// migrations (see RGSetting). Called once from `RGRayAgentModule.register()`.
    public static func register() {
        _ = self.isEnabled
        _ = self.pulseEnabled
        _ = self.showInChats
        _ = self.keepHistory
        _ = self.activeProfile
        _ = self.activeSession
        _ = self.excludedPeers
        _ = self.allowContextTransfer
        _ = self.transferConsentKey
        _ = self.allowMutatingActions
        _ = self.allowStorage
        _ = self.enabledTools
        _ = self.allowWebSearch
        _ = self.webBackend
        _ = self.webSearxngURL
        _ = self.webBlocklist
    }

    public static func decodeWebBlocklist(_ raw: String) -> [String] {
        return raw
            .split { $0 == "," || $0 == ";" || $0.isWhitespace }
            .map(String.init)
            .filter { !$0.isEmpty }
    }

    public static func encodeWebBlocklist(_ rules: [String]) -> String {
        var seen = Set<String>()
        var result: [String] = []
        for rule in rules {
            let normalized = rule.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !normalized.isEmpty, seen.insert(normalized).inserted else { continue }
            result.append(normalized)
        }
        return result.joined(separator: ", ")
    }

    public static func accessSettings(for account: RGAccountID) -> RGRayAccessSettings {
        return RGRayAccessSettings(
            excludedPeerIDs: Set(self.excludedPeers.value(for: account).compactMap { RGLegacyKeys.legacyInt64(of: $0) }),
            allowContextTransfer: self.allowContextTransfer.value(for: account),
            allowMutatingActions: self.allowMutatingActions.value(for: account),
            allowStorage: self.allowStorage.value(for: account),
            enabledToolsText: self.enabledTools.value(for: account),
            consentKeyText: self.transferConsentKey.value(for: account)
        )
    }

    public static func store(_ settings: RGRayAccessSettings, for account: RGAccountID) {
        self.excludedPeers.set(Set(settings.excludedPeerIDs.map { RGLegacyKeys.peerKey(fromLegacyInt64: $0) }), for: account)
        self.allowContextTransfer.set(settings.allowContextTransfer, for: account)
        self.transferConsentKey.set(settings.consentKeyText, for: account)
        self.allowMutatingActions.set(settings.allowMutatingActions, for: account)
        self.allowStorage.set(settings.allowStorage, for: account)
        self.enabledTools.set(RGRayAccessSettings.encodeToolNames(RGRayAccessSettings.decodeToolNames(settings.enabledToolsText)), for: account)
    }

    /// Explicit owner consent for the currently selected profile and address.
    public static func grantTransferConsent(profileID: RayProfileID, baseURL: String, for account: RGAccountID) {
        self.allowContextTransfer.set(true, for: account)
        self.transferConsentKey.set(RGRayAccessSettings.consentKey(profileID: profileID, baseURL: baseURL), for: account)
    }

    public static func revokeTransferConsent(for account: RGAccountID) {
        self.allowContextTransfer.set(false, for: account)
        self.transferConsentKey.set("", for: account)
    }
}
