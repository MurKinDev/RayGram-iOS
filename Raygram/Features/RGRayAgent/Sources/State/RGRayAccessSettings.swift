import Foundation
import RayContracts

/// Pure transformation between the per-account settings and the frozen `RayAccessPolicy`.
/// The owner consent to transfer context to the selected provider is bound to one profile and one
/// normalized API address: changing either invalidates it and forces a fresh explicit consent.
public struct RGRayAccessSettings: Equatable, Sendable {
    /// Called only after validating the owner grant and keepHistory. A Telegram storage
    /// preference controls Telegram data exclusively, which is absent from this mode.
    static func memoryPolicy(from ordinary: RayAccessPolicy) -> RayAccessPolicy {
        RayAccessPolicy(allowStorage: true, enabledTools: ordinary.enabledTools, maxContextWindow: ordinary.maxContextWindow)
    }

    public var allowCurrentChat: Bool
    public var excludedPeerIDs: Set<Int64>
    public var allowSearchOutsideCurrentChat: Bool
    public var allowContextTransfer: Bool
    public var allowMutatingActions: Bool
    public var allowStorage: Bool
    public var enabledToolsText: String
    /// The consent key the owner confirmed, empty when never confirmed.
    public var consentKeyText: String

    public init(
        allowCurrentChat: Bool = true,
        excludedPeerIDs: Set<Int64> = [],
        allowSearchOutsideCurrentChat: Bool = true,
        allowContextTransfer: Bool = false,
        allowMutatingActions: Bool = false,
        allowStorage: Bool = false,
        enabledToolsText: String = "",
        consentKeyText: String = ""
    ) {
        self.allowCurrentChat = allowCurrentChat
        self.excludedPeerIDs = excludedPeerIDs
        self.allowSearchOutsideCurrentChat = allowSearchOutsideCurrentChat
        self.allowContextTransfer = allowContextTransfer
        self.allowMutatingActions = allowMutatingActions
        self.allowStorage = allowStorage
        self.enabledToolsText = enabledToolsText
        self.consentKeyText = consentKeyText
    }

    // MARK: Parsing

    /// Accepts decimal Int64 values separated by commas, semicolons or whitespace. Invalid tokens
    /// and zero are dropped; the result is sorted and unique.
    public static func decodePeerIDs(_ raw: String) -> Set<Int64> {
        var result = Set<Int64>()
        for token in raw.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isWhitespace }) {
            let text = String(token)
            guard let value = Int64(text), value != 0 else { continue }
            // Reject a leading plus sign: Int64("+123") is accepted by the standard library.
            if text.hasPrefix("+") { continue }
            result.insert(value)
        }
        return result
    }

    public static func encodePeerIDs(_ peers: Set<Int64>) -> String {
        return peers.sorted().map(String.init).joined(separator: ",")
    }

    /// Tool names are ASCII snake_case tokens. Empty means no additional filter.
    public static func decodeToolNames(_ raw: String) -> Set<String> {
        var result = Set<String>()
        for token in raw.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isWhitespace }) {
            let name = String(token)
            guard !name.isEmpty else { continue }
            var valid = true
            for scalar in name.unicodeScalars {
                let value = scalar.value
                let isLower = value >= 97 && value <= 122
                let isDigit = value >= 48 && value <= 57
                let isUnderscore = value == 95
                if !isLower && !isDigit && !isUnderscore {
                    valid = false
                    break
                }
            }
            if valid { result.insert(name) }
        }
        return result
    }

    public static func encodeToolNames(_ names: Set<String>) -> String {
        return names.sorted().joined(separator: ",")
    }

    // MARK: Consent binding

    /// Normalized `scheme://host[:port]/path` with the trailing slash removed. The same form is
    /// shown to the owner in the consent dialog, so the visible address and the bound key agree.
    public static func normalizeAddress(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let components = URLComponents(string: trimmed),
           let scheme = components.scheme?.lowercased(),
           let host = components.host?.lowercased(), !host.isEmpty {
            var result = scheme + "://" + host
            if let port = components.port {
                result += ":" + String(port)
            }
            var path = components.percentEncodedPath
            while path.hasSuffix("/") {
                path.removeLast()
            }
            if !path.isEmpty {
                if !path.hasPrefix("/") { path = "/" + path }
                result += path
            }
            return result
        }
        var result = trimmed
        while result.hasSuffix("/") {
            result.removeLast()
        }
        return result
    }

    public static func consentKey(profileID: RayProfileID, baseURL: String) -> String {
        return "all-chats-v1|" + profileID.rawValue + "|" + self.normalizeAddress(baseURL)
    }

    public func consentKey(profileID: RayProfileID, baseURL: String) -> String {
        return RGRayAccessSettings.consentKey(profileID: profileID, baseURL: baseURL)
    }

    public func hasConsent(for key: String) -> Bool {
        return !key.isEmpty && !self.consentKeyText.isEmpty && self.consentKeyText == key
    }

    // MARK: Policy

    /// Builds the only policy the app gives to the reader, actor and runner. Context transfer
    /// remains disabled until the owner confirmed the exact provider address.
    public func policy(profileID: RayProfileID, baseURL: String, currentPeerID: Int64? = nil, chatList: Set<Int64> = []) -> RayAccessPolicy {
        let peers = chatList.subtracting(self.excludedPeerIDs)
        let tools = RGRayAccessSettings.decodeToolNames(self.enabledToolsText)
        let key = self.consentKey(profileID: profileID, baseURL: baseURL)
        let transfer = self.allowContextTransfer && self.hasConsent(for: key)
        return RayAccessPolicy(
            allowCurrentChat: self.allowCurrentChat && !(currentPeerID.map { self.excludedPeerIDs.contains($0) } ?? false),
            allowedPeerIDs: peers,
            allowSearchOutsideCurrentChat: self.allowSearchOutsideCurrentChat,
            allowContextTransfer: transfer,
            allowMutatingActions: self.allowMutatingActions,
            allowStorage: self.allowStorage,
            enabledTools: tools,
            maxContextWindow: nil,
            maxHistoryLimit: 50
        )
    }

    /// Both the local reading grant and the transfer consent are needed for Telegram tools to be
    /// offered to the model at all. Without a chat scope the runtime keeps builtins only.
    public func hasTelegramScope(policy: RayAccessPolicy) -> Bool {
        return (policy.allowCurrentChat || !policy.allowedPeerIDs.isEmpty) && policy.allowContextTransfer
    }

    /// Stable live fingerprint of every permission dimension and the bound address. The runtime
    /// compares it on each validity check, so revoking or widening any switch immediately
    /// invalidates an admission even if no explicit notification was delivered.
    public func fingerprint(profileID: RayProfileID, baseURL: String) -> String {
        let peers = RGRayAccessSettings.encodePeerIDs(self.excludedPeerIDs)
        let tools = RGRayAccessSettings.encodeToolNames(RGRayAccessSettings.decodeToolNames(self.enabledToolsText))
        let consent = self.consentKey(profileID: profileID, baseURL: baseURL)
        return [
            "all-except-v1", self.allowCurrentChat ? "1" : "0",
            peers,
            self.allowSearchOutsideCurrentChat ? "1" : "0",
            self.allowContextTransfer ? "1" : "0",
            self.allowMutatingActions ? "1" : "0",
            self.allowStorage ? "1" : "0",
            tools,
            self.hasConsent(for: consent) ? "1" : "0",
            self.consentKeyText,
            profileID.rawValue,
            RGRayAccessSettings.normalizeAddress(baseURL)
        ].joined(separator: "|")
    }

    /// Retention of the conversation: the history toggle alone never keeps Telegram-derived
    /// content on disk when storage is not allowed; such conversations live in RAM.
    public static func retention(keepHistory: Bool, allowStorage: Bool, hasTelegramScope: Bool) -> RayRetention {
        if !keepHistory {
            return .ephemeral
        }
        if hasTelegramScope && !allowStorage {
            return .ephemeral
        }
        return .persistent
    }

    /// The model authorization is derived from the app policy, never from the model. Builtins are
    /// always candidates; Telegram read tools need transfer consent and a chat scope; mutating
    /// action tools additionally need `allowMutatingActions`. A non-empty `enabledTools` narrows
    /// the final set to those names.
    public static func authorization(
        policy: RayAccessPolicy,
        builtinNames: [String],
        readToolNames: [String],
        actionToolNames: [String]
    ) -> RayAuthorization {
        var allowed = Set(builtinNames)
        let hasScope = policy.allowCurrentChat || !policy.allowedPeerIDs.isEmpty
        if policy.allowContextTransfer && hasScope {
            allowed.formUnion(readToolNames)
            if policy.allowMutatingActions {
                allowed.formUnion(actionToolNames)
            }
        }
        if !policy.enabledTools.isEmpty {
            allowed.formIntersection(policy.enabledTools)
        }
        return RayAuthorization(
            allowedToolNames: allowed,
            allowedOrigins: [.owner, .tool, .system],
            allowNetwork: true
        )
    }

    public static func includeTelegramTools(policy: RayAccessPolicy) -> Bool {
        return policy.allowContextTransfer && (policy.allowCurrentChat || !policy.allowedPeerIDs.isEmpty)
    }
}

/// The standalone chat must never resume a panel transcript, even for the same provider.
enum RGRaySessionDomain {
    private static let panelPrefix = "panel-"

    static func scopeKey(account: String, peer: Int64?, thread: Int64?) -> String {
        guard let peer else { return account + "|global" }
        return account + "|chat|" + String(peer) + "|" + (thread.map(String.init) ?? "-")
    }

    static func scopedPrefix(digest: String) -> String {
        panelPrefix + "v2-" + digest + "-"
    }

    static func newScopedID(prefix: String) -> RaySessionID {
        RaySessionID(prefix + UUID().uuidString.lowercased())
    }

    static func newPanelID() -> RaySessionID {
        RaySessionID(panelPrefix + RayUUIDGenerator().sessionID().rawValue)
    }

    static func isStandalone(_ id: RaySessionID) -> Bool {
        !id.rawValue.hasPrefix(panelPrefix)
    }
}
