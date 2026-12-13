import RGCore
import RGSimpleSettings
import RGFeaturesShared

/// Keep host code that still reads SGSimpleSettings in sync with the RayGram registry.
enum RGRayLegacyBridges {
    static func register() {
        RGMigrations.registerLegacyMirror(RGRaySettings.confirmCalls) {
            SGSimpleSettings.shared.confirmCalls = $0
        }
        RGMigrations.registerLegacyMirror(RGRaySettings.warnBeforeStories) {
            SGSimpleSettings.shared.warnOnStoriesOpen = $0
        }
        RGMigrations.registerLegacyMirror(RGRaySettings.hidePhoneInSettings) {
            SGSimpleSettings.shared.hidePhoneInSettings = $0
        }
    }
}
