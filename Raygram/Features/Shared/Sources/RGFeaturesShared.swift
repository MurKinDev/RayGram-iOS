import Foundation

/// Light aggregator linked into the app and into the extensions (notification service, share).
/// Each zone owns its `Sources/<Zone>/<Zone>Shared.swift`; nobody edits this file after wave 1.
public enum RGFeaturesShared {
    /// App process: called by `RGFeatures.registerAll()` before the feature modules register.
    public static func registerForApp() {
        RGFeaturesShared.registerZones()
    }

    /// Extension processes: called instead of `RGFeatures.registerAll()`, after `RGCore.bootstrap`
    /// and before `RGHookRegistry.freeze()`.
    public static func registerForExtension() {
        RGFeaturesShared.registerZones()
    }

    private static func registerZones() {
        RGRayModeShared.register()
        RGAntiDeleteShared.register()
        RGMessagesShared.register()
        RGAppearanceShared.register()
        RGInterfaceShared.register()
        RGVoiceShared.register()
        RGCameraMasksShared.register()
        RGCallsMediaShared.register()
        RGSecurityShared.register()
        RGNetworkSpoofShared.register()
        RGProfileExportShared.register()
        // W5-SG: Swiftgram-parity features (settings, NSE flag, TelegramCore points).
        RGExtrasShared.register()
        // Local push (sideload): silent-audio keep-alive + UNUserNotificationCenter.
        RGLocalPushShared.register()
    }
}
