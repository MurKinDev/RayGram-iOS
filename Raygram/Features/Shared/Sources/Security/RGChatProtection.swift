import Foundation
import Postbox
import TelegramCore
import RGCore

/// Which chats are protected — configuration only (the app's unlock state is RGSecurity's). One
/// answer for every place that must not show a protected chat's content: the chat list preview and
/// the search (app), the push text (notification service), in-app banners, the widget and Siri.
public enum RGChatProtection {
    /// The chat is protected by «Пароль на чаты» or belongs to the locked-away secret folder.
    /// Snapshot reads only: layout paths, signal maps, the extensions.
    public static func isProtected(account: RGAccountID, peerId: PeerId) -> Bool {
        let key = peerId.rgKey
        if RGSecuritySharedSettings.chatLockEnabled.value {
            if RGSecuritySharedSettings.chatLockAllChats.value {
                return RGChatProtection.isLockable(peerId)
            }
            if RGSecuritySharedSettings.chatLockPeers.value(for: account).contains(key) {
                return true
            }
        }
        return RGSecuritySharedSettings.secretFolderPeers.value(for: account).contains(key)
    }

    /// «Все чаты» means every chat except Telegram's service notifications (777000): login codes must
    /// stay readable in their pushes.
    public static func isLockable(_ peerId: PeerId) -> Bool {
        if peerId.namespace == Namespaces.Peer.CloudUser && peerId.id._internalGetInt64Value() == 777000 {
            return false
        }
        return true
    }

    /// Notification service, Siri, in-app banners, widget (RGContentPrivacyHooks.hidesContent) and the
    /// push text (RGNotificationServiceHooks.content).
    static func register() {
        RGContentPrivacyHooks.hidesContent.register({ accountId, peerId in
            return RGChatProtection.isProtected(account: accountId.rg, peerId: peerId)
        })
        RGNotificationServiceHooks.content.register({ content, context in
            guard let accountId = context.accountId, let peerId = context.peerId, !content.isHidden else {
                return
            }
            if !RGChatProtection.isProtected(account: accountId.rg, peerId: peerId) {
                return
            }
            RGChatProtection.adoptAppLanguage()
            content.body = RGAppStrings.Security.Notifications.hiddenText
            content.hidesAttachments = true
        }, order: 10000)
    }

    /// The extension does not learn Telegram's language from a PresentationData; the app leaves it in
    /// `extensionLanguage` (the user's manual RayGram language still wins inside RGLocalization).
    private static func adoptAppLanguage() {
        if RGCore.environment?.process.isApp ?? true {
            return
        }
        let code = RGSecuritySharedSettings.extensionLanguage.value
        if !code.isEmpty {
            RGLocalization.shared.setTelegramLanguageCode(code)
        }
    }
}
