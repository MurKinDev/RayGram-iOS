import Foundation
import RGCore

/// The old client's keys of the «Безопасность» zone → the new settings. App process only; registered
/// from `RGSecurityShared.register()`, i.e. before the feature modules, so the Misc master switch is
/// still there when the screenshot setting is read (W2-3 removes it in its own migration).
///
/// Not moved on purpose: the double bottom (`RG.fb.*`), session import and the session backup (not
/// ported, owner 2026-10-22); «collapse accounts in Settings» (removed, owner 2026-10-27). The old
/// shared `secretFolderId` (`SGSimpleSettings`, per-account profiles off) is moved only when the
/// device has one account: folder ids are per account, and with several the old key could not say
/// which account it meant (moving it to every account is exactly the old bug of a random folder
/// becoming «secret»). With the profiles on, each account takes its own value (`migrateAccount`).
enum RGSecurityMigrations {
    static func register() {
        RGMigrations.registerGlobal(id: "security.v1") { legacy in
            RGSecurityMigrations.migrateGlobal(legacy)
        }
        RGMigrations.registerAccount(id: "security.account.v1") { legacy, account in
            RGSecurityMigrations.migrateAccount(legacy, account: account)
        }
        // «Сворачивать аккаунты в Настройках» was removed (owner, 2026-10-27): its switch and the
        // collapsed state of builds ≤ 186 go too.
        RGMigrations.registerGlobal(id: "security.accounts.collapse.removed.v1") { legacy in
            RGRetiredSettings.remove(keys: ["security.accounts.collapsible", "security.accounts.collapsed"])
            legacy.removeLegacyKey("RG.fontCustomization.settingsAccountsCollapsed")
        }
    }

    private static func migrateGlobal(_ legacy: RGLegacyDefaults) {
        if let value = legacy.bool("chatProtectionEnabled") {
            RGSecuritySharedSettings.chatLockEnabled.set(value)
            legacy.removeLegacyKey("chatProtectionEnabled")
        }
        if let value = legacy.string("chatProtectionTargetMode") {
            RGSecuritySharedSettings.chatLockAllChats.set(value == "all")
            legacy.removeLegacyKey("chatProtectionTargetMode")
        }
        if let value = legacy.bool("sensitiveChatsAutolockEnabled") {
            RGSecuritySettings.chatLockAutolock.set(value)
            legacy.removeLegacyKey("sensitiveChatsAutolockEnabled")
        }
        if let value = legacy.int("sensitiveChatsAutolockTimeout") {
            RGSecuritySettings.chatLockAutolockTimeout.set(RGSecurityMigrations.nearestTimeout(value))
            legacy.removeLegacyKey("sensitiveChatsAutolockTimeout")
        }
        if let value = legacy.bool("accountSwitchAuthEnabled") {
            RGSecuritySettings.accountSwitchAuth.set(value)
            legacy.removeLegacyKey("accountSwitchAuthEnabled")
        }
        // The old «Прочее» master gated every Misc switch; only both on meant «on». The master key
        // itself belongs to W2-3's migration and is left in place.
        if let value = legacy.bool("MiscSettings.screenshotPrivacyMode") {
            let master = legacy.bool("MiscSettings.isEnabled") ?? false
            RGSecuritySettings.screenshotPrivacy.set(value && master)
            legacy.removeLegacyKey("MiscSettings.screenshotPrivacyMode")
        }
        if let value = legacy.bool("RG.fontCustomization.showChatListAccountSwitcher") {
            RGSecuritySettings.accountsHeaderButton.set(value)
            legacy.removeLegacyKey("RG.fontCustomization.showChatListAccountSwitcher")
        }
    }

    /// The chosen chats were a list of `PeerId.toInt64()` strings; a user's peer id is the same in every
    /// account. With the old per-account profiles off every account takes the shared values — the
    /// secret folder only when the device has one account (folder ids are an account's own); with them
    /// on the shared keys are the active account's live values and any other account takes its own
    /// profile only (`legacyAccountValue`). The shared keys stay until every account has run this.
    private static func migrateAccount(_ legacy: RGLegacyDefaults, account: RGAccountID) {
        let raw = legacy.legacyAccountValue("chatProtectionSelectedChats", for: account) as? [String]
        if let raw, !raw.isEmpty {
            var keys = Set<RGPeerKey>()
            for text in raw {
                if let value = Int64(text) {
                    keys.insert(RGLegacyKeys.peerKey(fromLegacyInt64: value))
                }
            }
            if !keys.isEmpty {
                RGSecuritySharedSettings.chatLockPeers.set(keys, for: account)
            }
        }
        if legacy.legacyAccountProfilesEnabled || RGLegacyAccounts.isSingleAccount {
            if let folderId = legacy.legacyAccountValue("secretFolderId", for: account) as? NSNumber, folderId.int32Value != 0 {
                RGSecuritySettings.secretFolderId.set(folderId.int32Value, for: account)
            }
        }
    }

    private static func nearestTimeout(_ seconds: Int) -> String {
        let allowed = [0, 15, 30, 60, 300]
        var best = 0
        for value in allowed where value <= max(0, seconds) {
            best = value
        }
        return "\(best)"
    }
}
