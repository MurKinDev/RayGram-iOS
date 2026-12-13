import Foundation
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import ChatListUI
import RGCore
import RGHooks
import RGFeaturesShared

/// Entry point of the RGSecurity feature module. Owner: W3-4.
///
/// Settings, migrations and what the extensions need are in RGFeaturesShared
/// (`Sources/Security/`, registered before this module); here — the app: the common check
/// (`RGLocalAuthGate`), the chat lock, the secret folder, the account switch check and the account
/// button, screenshots, the passcode extras and the «Безопасность» menu.
public enum RGSecurityModule {
    private static var listRefreshDisposable: Disposable?

    /// Declares settings, menu rows, hook handlers and migrations. Called once on the main
    /// thread from `RGFeatures.registerAll()`, before `RGHookRegistry.freeze()`.
    public static func register() {
        RGSecurityMenu.register()
        RGChatLockHandlers.register()
        RGScreenshotPrivacy.register()
        RGPasscodeExtras.register()
        RGAccountSwitchGuard.shared.register()
        RGAccountHeaderButton.register()

        RGChatListHooks.folders.register({ signal, context in
            return RGSecretFolder.shared.folders(signal, context: context)
        })

        RGLifecycleHooks.rootControllersDidLoad.register({ context, _ in
            RGAuthEnvironment.shared.start(sharedContext: context.sharedContext)
            RGAccountSwitchGuard.shared.start(context: context)
            RGAccountsList.shared.start(context: context)
            RGSecretFolder.shared.startMembership(context: context)
            RGSecurityModule.observeListPolicies()
        })
        RGLifecycleHooks.applicationDidEnterBackground.register({
            // The folder first: the chat lock covers the folder's open chats by its state.
            RGSecretFolder.shared.lockAll()
            RGChatLock.shared.applicationDidEnterBackground()
        })
        RGLifecycleHooks.applicationDidBecomeActive.register({
            RGAuthEnvironment.shared.refreshDevice()
            RGChatLock.shared.applicationDidBecomeActive()
        })
    }

    /// «Пароль на чаты» and «Защищать все чаты» change what every chat list row shows; the rows of
    /// single chats are laid out again by `RGChatListHooks.accessoryPeers`, the whole lists — by one
    /// re-emission of the PresentationData (only on these two switches, never on a timer).
    private static func observeListPolicies() {
        if RGSecurityModule.listRefreshDisposable != nil {
            return
        }
        var isFirst = true
        RGSecurityModule.listRefreshDisposable = (combineLatest(RGSecuritySharedSettings.chatLockEnabled.signal, RGSecuritySharedSettings.chatLockAllChats.signal)
        |> deliverOnMainQueue).start(next: { _, _ in
            if isFirst {
                isFirst = false
                return
            }
            RGThemeHooks.invalidate()
        })
    }
}
