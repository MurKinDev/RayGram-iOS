import Foundation
import SwiftSignalKit

/// One-time moves of the old RayGram settings (same bundle id, so the old `UserDefaults` are
/// still there after an update). Each feature registers its own "old key → new setting" table in
/// its `register()`; RGCore only runs them.
///
///     RGMigrations.registerGlobal(id: "rayMode.v1") { legacy in
///         if let value = legacy.bool("RayMode.hideReadReceipts") {
///             RayModeSettings.hideReadReceipts.set(value)
///             legacy.removeLegacyKey("RayMode.hideReadReceipts")
///         }
///     }
///
/// A migration runs once: its id is stored in `global.json` (account migrations: in the account's
/// file) after the body returns. Ids are stable; to migrate again, register a new id. Bodies run
/// in the app process only, global ones on the launch thread, account ones on the thread that
/// creates the `Account`; they may only read `legacy` and write RayGram settings.
public enum RGMigrations {
    private struct GlobalEntry {
        let id: String
        let body: (RGLegacyDefaults) -> Void
    }

    private struct AccountEntry {
        let id: String
        let body: (RGLegacyDefaults, RGAccountID) -> Void
    }

    private struct AccountPeerEntry {
        let id: String
        let body: (RGLegacyDefaults, RGAccountID, RGPeerKey) -> Void
    }

    private static let lock = RGUnfairLock()
    private static var pendingMirrors: [() -> Disposable] = []
    private static var activeMirrors: [Disposable] = []
    private static var globalEntries: [GlobalEntry] = []
    private static var accountEntries: [AccountEntry] = []
    private static var accountPeerEntries: [AccountPeerEntry] = []
    /// The account's own peer, once the TelegramCore bridge reported it in this process.
    private static var accountPeers: [RGAccountID: RGPeerKey] = [:]

    static let completedGlobal = RGSetting<[String]>("core.migrations.done", default: [], flags: [.noExport])
    static let completedAccount = RGAccountSetting<[String]>("core.migrations.accountDone", default: [], flags: [.noExport])

    /// Start legacy readers only after all migrations have read and removed their old keys.
    /// The initial signal value also repairs stale caches when the setting is at its default.
    public static func registerLegacyMirror<Value: RGSettingValue>(_ setting: RGSetting<Value>, write: @escaping (Value) -> Void) {
        RGMigrations.lock.withLock {
            RGMigrations.pendingMirrors.append {
                return setting.signal.start(next: write)
            }
        }
    }

    /// `id` is unique and stable ("rayMode.v1"). Runs once, the flag is stored in global.json.
    public static func registerGlobal(id: String, _ body: @escaping (RGLegacyDefaults) -> Void) {
        let isDuplicate = RGMigrations.lock.withLock { () -> Bool in
            if RGMigrations.globalEntries.contains(where: { $0.id == id }) {
                return true
            }
            RGMigrations.globalEntries.append(GlobalEntry(id: id, body: body))
            return false
        }
        assert(!isDuplicate, "Duplicate migration id \(id)")
    }

    /// Runs once per account, when the account registers (and for accounts registered before the
    /// migration was declared, from `RGCore.runGlobalMigrations()`).
    public static func registerAccount(id: String, _ body: @escaping (RGLegacyDefaults, RGAccountID) -> Void) {
        let isDuplicate = RGMigrations.lock.withLock { () -> Bool in
            if RGMigrations.isAccountIdTaken(id) {
                return true
            }
            RGMigrations.accountEntries.append(AccountEntry(id: id, body: body))
            return false
        }
        assert(!isDuplicate, "Duplicate migration id \(id)")
    }

    /// Like `registerAccount`, for old data keyed by the account's own peer id (the old client used
    /// `PeerId.toInt64()` of the account: `RGLegacyKeys.legacyInt64(of: peer)`). The peer is known
    /// only once the account starts (`Account.init`), so the body runs then — after the account's
    /// settings are loaded and before the features' `RGAccountHooks.accountWillStart` handlers.
    /// Shares the "done" list (and the id space) with `registerAccount`.
    public static func registerAccountPeer(id: String, _ body: @escaping (RGLegacyDefaults, RGAccountID, RGPeerKey) -> Void) {
        let isDuplicate = RGMigrations.lock.withLock { () -> Bool in
            if RGMigrations.isAccountIdTaken(id) {
                return true
            }
            RGMigrations.accountPeerEntries.append(AccountPeerEntry(id: id, body: body))
            return false
        }
        assert(!isDuplicate, "Duplicate migration id \(id)")
    }

    /// Called by the TelegramCore bridge when an account starts and its own peer is known: runs the
    /// account's pending `registerAccountPeer` migrations. App process only; other processes only
    /// remember the peer.
    public static func accountPeerDidLoad(_ account: RGAccountID, peer: RGPeerKey) {
        RGMigrations.lock.withLock {
            RGMigrations.accountPeers[account] = peer
        }
        RGMigrations.runPendingAccountPeerMigrations(for: account, peer: peer)
    }

    /// Lock held.
    private static func isAccountIdTaken(_ id: String) -> Bool {
        if RGMigrations.accountEntries.contains(where: { $0.id == id }) {
            return true
        }
        return RGMigrations.accountPeerEntries.contains(where: { $0.id == id })
    }

    /// `RGCore.runGlobalMigrations()`: every pending global migration, then the pending account
    /// migrations of the accounts already registered. App process only.
    static func runPending(legacy: RGLegacyDefaults? = nil) {
        guard RGSettingsStore.shared.processKind == .app else {
            return
        }
        let legacyDefaults = legacy ?? RGLegacyDefaults.current()
        let entries = RGMigrations.lock.withLock {
            return RGMigrations.globalEntries
        }
        var completed = RGMigrations.completedGlobal.value
        var didRun = false
        for entry in entries where !completed.contains(entry.id) {
            RGLog.info("migrations", "running \(entry.id)")
            entry.body(legacyDefaults)
            completed.append(entry.id)
            didRun = true
        }
        if didRun {
            RGMigrations.completedGlobal.set(completed)
        }
        for account in RGSettingsStore.shared.registeredAccounts {
            RGMigrations.runPendingAccountMigrations(for: account, legacy: legacyDefaults)
            let peer = RGMigrations.lock.withLock {
                return RGMigrations.accountPeers[account]
            }
            if let peer = peer {
                RGMigrations.runPendingAccountPeerMigrations(for: account, peer: peer, legacy: legacyDefaults)
            }
        }
        let mirrors = RGMigrations.lock.withLock { () -> [() -> Disposable] in
            let pending = RGMigrations.pendingMirrors
            RGMigrations.pendingMirrors.removeAll()
            return pending
        }
        // Subscribing delivers synchronously. Never call feature code under the registry lock.
        let subscriptions = mirrors.map { $0() }
        RGMigrations.lock.withLock {
            RGMigrations.activeMirrors.append(contentsOf: subscriptions)
        }
        if didRun {
            RGSettingsStore.shared.flush()
        }
    }

    static func runPendingAccountMigrations(for account: RGAccountID, legacy: RGLegacyDefaults? = nil) {
        guard RGSettingsStore.shared.processKind == .app else {
            return
        }
        let entries = RGMigrations.lock.withLock {
            return RGMigrations.accountEntries
        }
        if entries.isEmpty {
            return
        }
        var legacyDefaults = legacy
        var completed = RGMigrations.completedAccount.value(for: account)
        var didRun = false
        for entry in entries where !completed.contains(entry.id) {
            if legacyDefaults == nil {
                legacyDefaults = RGLegacyDefaults.current()
            }
            guard let defaults = legacyDefaults else {
                continue
            }
            RGLog.info("migrations", "running \(entry.id) for an account")
            entry.body(defaults, account)
            completed.append(entry.id)
            didRun = true
        }
        if didRun {
            RGMigrations.completedAccount.set(completed, for: account)
        }
    }

    static func runPendingAccountPeerMigrations(for account: RGAccountID, peer: RGPeerKey, legacy: RGLegacyDefaults? = nil) {
        guard RGSettingsStore.shared.processKind == .app else {
            return
        }
        let entries = RGMigrations.lock.withLock {
            return RGMigrations.accountPeerEntries
        }
        if entries.isEmpty || !RGSettingsStore.shared.registeredAccounts.contains(account) {
            return
        }
        var legacyDefaults = legacy
        var completed = RGMigrations.completedAccount.value(for: account)
        var didRun = false
        for entry in entries where !completed.contains(entry.id) {
            if legacyDefaults == nil {
                legacyDefaults = RGLegacyDefaults.current()
            }
            guard let defaults = legacyDefaults else {
                continue
            }
            RGLog.info("migrations", "running \(entry.id) for an account")
            entry.body(defaults, account, peer)
            completed.append(entry.id)
            didRun = true
        }
        if didRun {
            RGMigrations.completedAccount.set(completed, for: account)
        }
    }

    /// Tests only.
    static func resetForTesting() {
        let subscriptions = RGMigrations.lock.withLock { () -> [Disposable] in
            RGMigrations.pendingMirrors.removeAll()
            let active = RGMigrations.activeMirrors
            RGMigrations.activeMirrors.removeAll()
            RGMigrations.globalEntries.removeAll()
            RGMigrations.accountEntries.removeAll()
            RGMigrations.accountPeerEntries.removeAll()
            RGMigrations.accountPeers.removeAll()
            return active
        }
        for subscription in subscriptions {
            subscription.dispose()
        }
    }
}

/// Read access to the settings of the old RayGram: `UserDefaults.standard` and the old App
/// Group suite. Typed getters return nil when the key is absent or holds another type.
public struct RGLegacyDefaults {
    private let stores: [UserDefaults]

    init(stores: [UserDefaults]) {
        self.stores = stores
    }

    /// `UserDefaults.standard` plus `group.<main bundle id>` (or the environment's legacy group).
    static func current() -> RGLegacyDefaults {
        var stores: [UserDefaults] = [UserDefaults.standard]
        var groupIdentifier = RGCore.environment?.legacyAppGroupIdentifier
        if groupIdentifier == nil, let bundleIdentifier = Bundle.main.bundleIdentifier {
            groupIdentifier = "group.\(bundleIdentifier)"
        }
        if let groupIdentifier = groupIdentifier, let group = UserDefaults(suiteName: groupIdentifier) {
            stores.append(group)
        }
        return RGLegacyDefaults(stores: stores)
    }

    /// Group keys also have fallback defaults registered on .standard. Prefer the actual suite.
    public var appGroupFirst: RGLegacyDefaults {
        return RGLegacyDefaults(stores: Array(self.stores.reversed()))
    }

    public func object(_ key: String) -> Any? {
        for store in self.stores {
            if let value = store.object(forKey: key) {
                return value
            }
        }
        return nil
    }

    public func bool(_ key: String) -> Bool? {
        guard let value = self.object(key) else {
            return nil
        }
        if let number = value as? NSNumber {
            return number.boolValue
        }
        if let string = value as? String {
            switch string.lowercased() {
            case "true", "yes", "1":
                return true
            case "false", "no", "0":
                return false
            default:
                return nil
            }
        }
        return nil
    }

    public func int(_ key: String) -> Int? {
        guard let value = self.object(key) else {
            return nil
        }
        if let number = value as? NSNumber {
            return number.intValue
        }
        if let string = value as? String {
            return Int(string)
        }
        return nil
    }

    public func double(_ key: String) -> Double? {
        guard let value = self.object(key) else {
            return nil
        }
        if let number = value as? NSNumber {
            return number.doubleValue
        }
        if let string = value as? String {
            return Double(string)
        }
        return nil
    }

    public func string(_ key: String) -> String? {
        return self.object(key) as? String
    }

    public func data(_ key: String) -> Data? {
        return self.object(key) as? Data
    }

    public func stringArray(_ key: String) -> [String]? {
        guard let array = self.object(key) as? [Any] else {
            return nil
        }
        var result: [String] = []
        for item in array {
            guard let string = item as? String else {
                return nil
            }
            result.append(string)
        }
        return result
    }

    /// Removes the key from every store, after its value has been moved.
    public func removeLegacyKey(_ key: String) {
        for store in self.stores {
            store.removeObject(forKey: key)
        }
    }

    /// The per-account profile of the old `RGAccountConfigManager` (`RG.accountConfigs.snapshots.
    /// <client>.<sanitized account>`): the old account-scoped `RayMode.*` / `MiscSettings.*` /
    /// `DeviceSpoof.*` values of that account, or nil when profiles were never saved for it.
    /// The old code keyed it by the sanitized `"\(AccountRecordId)"` text, which loses the sign of
    /// the id; a profile of the negated id would also match (practically never, ids are random).
    public func legacyAccountProfile(for account: RGAccountID) -> [String: Any]? {
        let sanitized = RGLegacyDefaults.sanitizedAccountText(account)
        for client in ["raygram", "glegram"] {
            if let profile = self.object("RG.accountConfigs.snapshots.\(client).\(sanitized)") as? [String: Any] {
                return profile
            }
        }
        return nil
    }

    /// Whether the old per-account profiles were switched on (`RG.accountConfigs.enabled.raygram`).
    public var legacyAccountProfilesEnabled: Bool {
        return self.bool("RG.accountConfigs.enabled.raygram") ?? false
    }

    /// The value an old account-scoped key had for `account`. Profiles off: the one shared value.
    /// Profiles on: the shared keys hold the live values of the account that was active
    /// (`RG.accountConfigs.activeAccountId.raygram`; its profile was saved only when switching
    /// away and may be stale); any other account has its profile only — a key missing there was
    /// unset for that account, never the active account's value.
    public func legacyAccountValue(_ key: String, for account: RGAccountID) -> Any? {
        if !self.legacyAccountProfilesEnabled {
            return self.object(key)
        }
        if self.string("RG.accountConfigs.activeAccountId.raygram") == RGLegacyDefaults.sanitizedAccountText(account) {
            return self.object(key)
        }
        return self.legacyAccountProfile(for: account)?[key]
    }

    static func sanitizedAccountText(_ account: RGAccountID) -> String {
        let text = "AccountRecordId(rawValue: \(account.rawValue))"
        var result = ""
        for scalar in text.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                result.unicodeScalars.append(scalar)
            } else {
                result.append("_")
            }
        }
        return result
    }
}
