import Foundation
import TelegramCore
import AccountContext
import RGCore
import RGHooks
import RGSettingsMenu
import Display

/// Entry point of the Ray feature. Registration happens once, from RGFeatures, before the hooks are
/// frozen. The runtime is per account and is created lazily by the settings/chat screens.
public enum RGRayAgentModule {
    public static func register() {
        assert(Thread.isMainThread)
        RGRaySettings.register()
        RGRayPulse.registerEvents()
        RGRayMenu.register()
        RGRayMessageMenu.register()
        RGRayChatOverlayRegistration.register()
        RGRayChatListButton.register()
        RGRayPluginRewriteHooks.rewrite.register({ request in
            MainActor.assumeIsolated {
                RGRayPluginRewriteRunner.shared.start(request)
            }
        }, order: 100)

        RGLifecycleHooks.rootControllersDidLoad.register({ context, _ in
            RGRayRuntime.shared.activate(context: context)
            Task { @MainActor in RGRayPulse.shared.observe(context) }
        }, order: 200)

        RGAccountHooks.accountWillBeRemoved.register({ recordId in
            let accountID = recordId.rg
            RGRayRuntime.shared.removeAccount(accountID, basePath: nil)
        }, order: 200)
    }
}
