import Foundation
import Display
import AccountContext
import RGCore
import RGHooks

/// Shortcut links (Swiftgram's `tg://sg/…` routes, the ones a user has a use for):
/// `raygram://contacts` (also `rg://contacts`) opens the contacts, `raygram://ios_settings` the
/// app's page in the iOS Settings. Handy for Shortcuts and widgets. `raygram://settings` (the menu)
/// is RGSettingsMenu's own.
enum RGExtrasRoutes {
    static func register() {
        RGLifecycleHooks.openURL.register({ url, context, _ in
            guard let scheme = url.scheme?.lowercased(), scheme == "raygram" || scheme == "rg" else {
                return false
            }
            switch url.host?.lowercased() ?? "" {
            case "contacts":
                guard let rootController = context.sharedContext.mainWindow?.viewController as? TelegramRootControllerInterface else {
                    return false
                }
                rootController.openContacts()
                return true
            case "ios_settings", "iossettings":
                context.sharedContext.applicationBindings.openSettings()
                return true
            default:
                return false
            }
        }, order: 900)
    }
}
