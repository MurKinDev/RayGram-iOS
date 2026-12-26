import Foundation
import RGSettingsMenu
import RGFeaturesShared
import RGRayMode
import RGAntiDelete
import RGMessages
import RGAppearance
import RGInterface
import RGVoice
import RGCameraMasks
import RGCallsMedia
import RGSecurity
import RGNetworkSpoof
import RGVless
import RGProfileExport
import RGExtras
import RGTikTok
import RGLocalPremium
import RGPlugins
import RGRayAgent

/// Aggregator of the feature modules, called from `AppDelegate` (see FOUNDATION_SPEC §2):
/// `RGCore.bootstrap` → `RGFeatures.registerAll()` → `RGCore.runGlobalMigrations()` →
/// `RGHookRegistry.freeze()`. Only `register()` calls live here; nobody edits it after wave 1.
public enum RGFeatures {
    public static func registerAll() {
        assert(Thread.isMainThread)
        // The menu skeleton first: features add rows to its sections.
        RGSettingsMenu.register()
        RGFeaturesShared.registerForApp()
        RGRayModeModule.register()
        RGAntiDeleteModule.register()
        RGMessagesModule.register()
        RGAppearanceModule.register()
        RGInterfaceModule.register()
        RGVoiceModule.register()
        RGCameraMasksModule.register()
        RGCallsMediaModule.register()
        RGSecurityModule.register()
        RGNetworkSpoofModule.register()
        RGVlessModule.register()
        RGProfileExportModule.register()
        // W5-SG: Swiftgram-parity features.
        RGExtrasModule.register()
        RGTikTokModule.register()
        RGLocalPremiumModule.register()
        RGPluginsModule.register()
        RGRayAgentModule.register()
    }
}
