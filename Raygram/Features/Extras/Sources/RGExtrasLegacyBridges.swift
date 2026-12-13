import RGCore
import RGSimpleSettings
import RGFeaturesShared

/// Keep host code that still reads SGSimpleSettings in sync with the RayGram registry.
enum RGExtrasLegacyBridges {
    static func register() {
        RGMigrations.registerLegacyMirror(RGExtrasSettings.hideRepostToStory) {
            SGSimpleSettings.shared.showRepostToStoryV2 = !$0
        }
        RGMigrations.registerLegacyMirror(RGExtrasSettings.systemShareSheet) {
            SGSimpleSettings.shared.forceSystemSharing = $0
        }
        RGMigrations.registerLegacyMirror(RGExtrasSettings.showRegDate) {
            SGSimpleSettings.shared.showRegDate = $0
        }
        RGMigrations.registerLegacyMirror(RGExtrasSettings.combinedMediaViewer) {
            SGSimpleSettings.shared.combinedMediaViewer = $0
        }
        RGMigrations.registerLegacyMirror(RGExtrasSettings.videoControlsInFooter) {
            SGSimpleSettings.shared.videoControlsInFooter = $0
        }
    }
}
