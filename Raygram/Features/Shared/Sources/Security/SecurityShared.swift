import Foundation
import RGCore

/// The part of RGSecurity that the extensions (notification service, share) also link: settings with
/// `.extensions`, NSE handlers, attribute declarations. Owner: W3-4.
public enum RGSecurityShared {
    /// Called from `RGFeaturesShared.registerForApp()` and `.registerForExtension()`; check
    /// `RGCore.environment?.process` for what only one of them needs.
    public static func register() {
        // Account limit (W3-4b): 100 with and without Premium, app process only.
        RGAccountLimit.register()

        // W3-4: every setting of the zone, then what the extensions need — which chats are protected
        // (push text, Siri, banners, widget). Migrations only in the app, before the feature modules.
        RGSecuritySharedSettings.declare()
        RGSecuritySettings.declare()
        RGChatProtection.register()
        if RGCore.environment?.process.isApp ?? false {
            RGSecurityMigrations.register()
        }
    }
}
