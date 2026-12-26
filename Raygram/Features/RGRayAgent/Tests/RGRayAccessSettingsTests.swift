import XCTest
import RayContracts

// Host tests of the access-settings transformation (no UIKit, no Telegram, no network):
//   ./build-input/bazel-9.2.0-darwin-arm64 test //Raygram/Features/RGRayAgent:RGRayTurnStateTests

final class RGRayAccessSettingsTests: XCTestCase {
    private let profileID = RayProfileID("profile-1")
    private let baseURL = "https://Host.example/gateway/v1/"

    private func confirmed() -> (settings: RGRayAccessSettings, key: String) {
        let key = RGRayAccessSettings.consentKey(profileID: self.profileID, baseURL: self.baseURL)
        var settings = RGRayAccessSettings()
        settings.allowContextTransfer = true
        settings.consentKeyText = key
        return (settings, key)
    }

    // MARK: Parsing

    func testPeerIDsAreParsedStrictlyAndStably() {
        let decoded = RGRayAccessSettings.decodePeerIDs(" 10, -1001234567890;10\n+5 junk 0 ")
        XCTAssertEqual(decoded, Set<Int64>([10, -1_001_234_567_890]))
        XCTAssertEqual(RGRayAccessSettings.encodePeerIDs(decoded), "-1001234567890,10")
        XCTAssertTrue(RGRayAccessSettings.decodePeerIDs("").isEmpty)
        XCTAssertTrue(RGRayAccessSettings.decodePeerIDs("+,0,nope").isEmpty)
    }

    func testToolNamesAreAsciiSnakeCaseOnly() {
        let decoded = RGRayAccessSettings.decodeToolNames("tg_search, tg_send;Bad-Name, UPPER, tg_search, 9tool")
        XCTAssertEqual(decoded, Set(["tg_search", "tg_send", "9tool"]))
        XCTAssertEqual(RGRayAccessSettings.encodeToolNames(decoded), "9tool,tg_search,tg_send")
        XCTAssertTrue(RGRayAccessSettings.decodeToolNames("").isEmpty)
    }

    // MARK: Consent

    func testConsentIsBoundToNormalizedAddressAndProfile() {
        let key = RGRayAccessSettings.consentKey(profileID: self.profileID, baseURL: self.baseURL)
        XCTAssertEqual(key, "all-chats-v1|profile-1|https://host.example/gateway/v1")
        // The same address with different case / trailing slash keeps the consent.
        XCTAssertEqual(RGRayAccessSettings.consentKey(profileID: self.profileID, baseURL: "https://host.example/gateway/v1"), key)
        // Another host, prefix, port or profile invalidates it.
        XCTAssertNotEqual(RGRayAccessSettings.consentKey(profileID: self.profileID, baseURL: "https://other.example/gateway/v1"), key)
        XCTAssertNotEqual(RGRayAccessSettings.consentKey(profileID: self.profileID, baseURL: "https://host.example/gateway/v2"), key)
        XCTAssertNotEqual(RGRayAccessSettings.consentKey(profileID: self.profileID, baseURL: "https://host.example:8443/gateway/v1"), key)
        XCTAssertNotEqual(RGRayAccessSettings.consentKey(profileID: RayProfileID("profile-2"), baseURL: self.baseURL), key)
    }

    func testPolicyRequiresConsentForTransfer() {
        var settings = RGRayAccessSettings()
        settings.allowCurrentChat = true
        settings.allowContextTransfer = true
        let withoutConsent = settings.policy(profileID: self.profileID, baseURL: self.baseURL)
        XCTAssertTrue(withoutConsent.allowCurrentChat)
        XCTAssertFalse(withoutConsent.allowContextTransfer)
        XCTAssertFalse(settings.hasTelegramScope(policy: withoutConsent))

        let confirmed = self.confirmed()
        var withConsentSettings = confirmed.settings
        withConsentSettings.allowCurrentChat = true
        let withConsent = withConsentSettings.policy(profileID: self.profileID, baseURL: self.baseURL)
        XCTAssertTrue(withConsent.allowContextTransfer)
        XCTAssertTrue(withConsentSettings.hasTelegramScope(policy: withConsent))

        // Changing the address invalidates the same settings without touching the keys.
        let otherAddress = withConsentSettings.policy(profileID: self.profileID, baseURL: "https://other.example/v1")
        XCTAssertFalse(otherAddress.allowContextTransfer)
        XCTAssertFalse(withConsentSettings.hasTelegramScope(policy: otherAddress))
    }

    func testPolicyCarriesEverySeparateDimension() {
        var settings = RGRayAccessSettings()
        settings.allowCurrentChat = true
        settings.excludedPeerIDs = [99]
        settings.allowSearchOutsideCurrentChat = true
        settings.allowMutatingActions = true
        settings.allowStorage = true
        settings.enabledToolsText = "tg_search,tg_send"
        let policy = settings.policy(profileID: self.profileID, baseURL: self.baseURL, chatList: [-1001, 42, 99])
        XCTAssertTrue(policy.allowCurrentChat)
        XCTAssertEqual(policy.allowedPeerIDs, Set<Int64>([-1001, 42]))
        XCTAssertTrue(policy.allowSearchOutsideCurrentChat)
        XCTAssertFalse(policy.allowContextTransfer)
        XCTAssertTrue(policy.allowMutatingActions)
        XCTAssertTrue(policy.allowStorage)
        XCTAssertEqual(policy.enabledTools, Set(["tg_search", "tg_send"]))
        XCTAssertEqual(policy.maxHistoryLimit, 50)
        XCTAssertTrue(policy.allowsTool("tg_search"))
        XCTAssertTrue(policy.allowsTool("tg_send"))
        XCTAssertFalse(policy.allowsTool("tg_delete"))
    }

    func testAccountScopeIncludesNewChatsAndExcludesEvenCurrentChat() {
        var settings = self.confirmed().settings
        let first = settings.policy(profileID: self.profileID, baseURL: self.baseURL, chatList: [11, 12])
        XCTAssertTrue(first.allowCurrentChat)
        XCTAssertTrue(first.allowSearchOutsideCurrentChat)
        XCTAssertEqual(first.allowedPeerIDs, [11, 12])
        XCTAssertFalse(first.allowMutatingActions)
        XCTAssertFalse(first.allowStorage)
        let previous = settings.fingerprint(profileID: self.profileID, baseURL: self.baseURL)
        settings.excludedPeerIDs = [12]
        var next = settings.policy(profileID: self.profileID, baseURL: self.baseURL, currentPeerID: 12, chatList: [11, 12, 13])
        XCTAssertFalse(next.allowCurrentChat)
        XCTAssertEqual(next.allowedPeerIDs, [11, 13])
        next.chatOrder = [13, 12, 11]
        XCTAssertEqual(next.orderedAllowedPeers, [13, 11])
        XCTAssertTrue(next.allowContextTransfer)
        XCTAssertNotEqual(previous, settings.fingerprint(profileID: self.profileID, baseURL: self.baseURL))
    }

    func testLegacyAllowlistConsentCannotAuthorizeAccountScope() {
        var settings = self.confirmed().settings
        settings.consentKeyText = "profile-1|https://host.example/gateway/v1"
        let policy = settings.policy(profileID: self.profileID, baseURL: self.baseURL, chatList: [11, 12])
        XCTAssertFalse(policy.allowContextTransfer)
        XCTAssertFalse(RGRayAccessSettings.includeTelegramTools(policy: policy))
    }

    // MARK: Retention

    func testRetentionKeepsTelegramOffDiskWithoutStoragePermission() {
        XCTAssertEqual(RGRayAccessSettings.retention(keepHistory: false, allowStorage: true, hasTelegramScope: false), .ephemeral)
        XCTAssertEqual(RGRayAccessSettings.retention(keepHistory: true, allowStorage: true, hasTelegramScope: false), .persistent)
        XCTAssertEqual(RGRayAccessSettings.retention(keepHistory: true, allowStorage: false, hasTelegramScope: false), .persistent)
        XCTAssertEqual(RGRayAccessSettings.retention(keepHistory: true, allowStorage: false, hasTelegramScope: true), .ephemeral)
        XCTAssertEqual(RGRayAccessSettings.retention(keepHistory: true, allowStorage: true, hasTelegramScope: true), .persistent)
    }

    // MARK: Authorization

    func testAuthorizationOffersTelegramOnlyWithConsentScopeAndTransfer() {
        let builtins = ["calculate", "get_current_time"]
        let reads = ["tg_current_chat", "tg_search"]
        let actions = ["tg_preview_reply", "tg_send"]

        var policy = RayAccessPolicy()
        let closed = RGRayAccessSettings.authorization(policy: policy, builtinNames: builtins, readToolNames: reads, actionToolNames: actions)
        XCTAssertEqual(closed.allowedToolNames, Set(builtins))
        XCTAssertFalse(closed.allowedToolNames.contains("tg_search"))
        XCTAssertFalse(closed.allowedToolNames.contains("tg_send"))

        // Transfer allowed but no chat scope: still builtins only.
        policy = RayAccessPolicy(allowContextTransfer: true)
        XCTAssertEqual(RGRayAccessSettings.authorization(policy: policy, builtinNames: builtins, readToolNames: reads, actionToolNames: actions).allowedToolNames, Set(builtins))

        // Current chat granted + transfer: reads appear, actions stay hidden.
        policy = RayAccessPolicy(allowCurrentChat: true, allowContextTransfer: true)
        let readOnly = RGRayAccessSettings.authorization(policy: policy, builtinNames: builtins, readToolNames: reads, actionToolNames: actions)
        XCTAssertTrue(readOnly.allowedToolNames.isSuperset(of: Set(builtins + reads)))
        XCTAssertFalse(readOnly.allowedToolNames.contains("tg_send"))
        XCTAssertTrue(RGRayAccessSettings.includeTelegramTools(policy: policy))

        // Allowed peer without current chat is also a scope.
        XCTAssertTrue(RGRayAccessSettings.includeTelegramTools(policy: RayAccessPolicy(allowedPeerIDs: [42], allowContextTransfer: true)))

        // Mutating actions require their own switch.
        policy = RayAccessPolicy(allowCurrentChat: true, allowContextTransfer: true, allowMutatingActions: true)
        let full = RGRayAccessSettings.authorization(policy: policy, builtinNames: builtins, readToolNames: reads, actionToolNames: actions)
        XCTAssertTrue(full.allowedToolNames.isSuperset(of: Set(builtins + reads + actions)))
        _ = confirmed() // keep the helper used if assertions change
    }

    func testEnabledToolsNarrowFinalAuthorization() {
        let builtins = ["calculate"]
        let reads = ["tg_search"]
        let actions = ["tg_send"]
        let policy = RayAccessPolicy(allowCurrentChat: true, allowContextTransfer: true, allowMutatingActions: true, enabledTools: ["tg_search", "tg_send"])
        let authorization = RGRayAccessSettings.authorization(policy: policy, builtinNames: builtins, readToolNames: reads, actionToolNames: actions)
        XCTAssertEqual(authorization.allowedToolNames, Set(["tg_search", "tg_send"]))
        XCTAssertFalse(authorization.allows(tool: "calculate"))

        // An enabledTools list can not unlock a mutating tool while actions are off.
        let noActions = RayAccessPolicy(allowCurrentChat: true, allowContextTransfer: true, enabledTools: ["tg_search", "tg_send"])
        let narrowed = RGRayAccessSettings.authorization(policy: noActions, builtinNames: builtins, readToolNames: reads, actionToolNames: actions)
        XCTAssertEqual(narrowed.allowedToolNames, Set(["tg_search"]))
    }
}

extension RGRayAccessSettingsTests {
    func testFreshQuestionsShareOnlyTheHistoryNamespace() {
        let prefix = RGRaySessionDomain.scopedPrefix(digest: "same-scope")
        let first = RGRaySessionDomain.newScopedID(prefix: prefix)
        let second = RGRaySessionDomain.newScopedID(prefix: prefix)
        XCTAssertNotEqual(first, second)
        XCTAssertTrue(first.rawValue.hasPrefix(prefix))
        XCTAssertTrue(second.rawValue.hasPrefix(prefix))
        XCTAssertFalse(RGRaySessionDomain.isStandalone(second))
        XCTAssertFalse(RGRaySessionDomain.newPanelID().rawValue.hasPrefix(prefix))
        XCTAssertFalse(first.rawValue.hasPrefix(RGRaySessionDomain.scopedPrefix(digest: "other")))
    }

    func testHistorySeparatesAccountPeerTopicAndGlobal() {
        let keys = [
            RGRaySessionDomain.scopeKey(account: "a", peer: nil, thread: nil),
            RGRaySessionDomain.scopeKey(account: "a", peer: 5, thread: nil),
            RGRaySessionDomain.scopeKey(account: "a", peer: 5, thread: 0),
            RGRaySessionDomain.scopeKey(account: "a", peer: 5, thread: 42),
            RGRaySessionDomain.scopeKey(account: "a", peer: 6, thread: 42),
            RGRaySessionDomain.scopeKey(account: "b", peer: 5, thread: 42)
        ]
        XCTAssertEqual(Set(keys).count, keys.count)
    }

    func testMemoryPolicyExcludesTelegramAndIsolatesSession() {
        let ordinary = RayAccessPolicy(allowCurrentChat: true, allowedPeerIDs: [42], allowSearchOutsideCurrentChat: true,
            allowContextTransfer: true, allowMutatingActions: true, enabledTools: ["calculate", "tg_send", "tg_search"], maxContextWindow: 8192)
        let policy = RGRayAccessSettings.memoryPolicy(from: ordinary)
        XCTAssertFalse(RGRayAccessSettings.includeTelegramTools(policy: policy))
        XCTAssertFalse(policy.allowContextTransfer)
        XCTAssertFalse(policy.allowMutatingActions)
        XCTAssertTrue(policy.allowedPeerIDs.isEmpty)
        XCTAssertEqual(policy.maxContextWindow, ordinary.maxContextWindow)
        let authorization = RGRayAccessSettings.authorization(policy: policy, builtinNames: ["calculate", "get_current_time"],
            readToolNames: ["tg_search"], actionToolNames: ["tg_send"])
        XCTAssertEqual(authorization.allowedToolNames, ["calculate"])
        let domain = RayMemoryDomain(accountID: RayAccountID("one"), profileID: self.profileID, baseURL: self.baseURL)
        let access = RayMemoryAccess(domain: domain, revision: 1, enabled: true, model: "test", searchAvailable: true, epoch: "e1")
        let id = RGRaySessionDomain.newScopedID(prefix: access.sessionPrefix)
        XCTAssertFalse(RGRaySessionDomain.isStandalone(id))
        XCTAssertFalse(id.rawValue.hasPrefix(RGRaySessionDomain.scopedPrefix(digest: "e1")))
        XCTAssertNotEqual(id, RGRaySessionDomain.newScopedID(prefix: access.sessionPrefix))
    }

    func testStandaloneChatExcludesPanelTranscripts() {
        let panelID = RGRaySessionDomain.newPanelID()
        XCTAssertFalse(RGRaySessionDomain.isStandalone(panelID))
        XCTAssertNotEqual(panelID, RGRaySessionDomain.newPanelID())
        XCTAssertTrue(RGRaySessionDomain.isStandalone(RayUUIDGenerator().sessionID()))
    }
}
