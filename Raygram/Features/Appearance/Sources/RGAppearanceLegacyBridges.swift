import RGCore
import RGSimpleSettings
import RGAppearanceSettings

/// Keep host code that still reads SGSimpleSettings in sync with the RayGram registry.
enum RGAppearanceLegacyBridges {
    static func register() {
        RGMigrations.registerLegacyMirror(RGAppearanceSettings.stickerHideTime) {
            SGSimpleSettings.shared.stickerTimestamp = !$0
        }
        RGMigrations.registerLegacyMirror(RGAppearanceSettings.wideChannelPosts) {
            SGSimpleSettings.shared.wideChannelPosts = $0
        }
        RGMigrations.registerLegacyMirror(RGAppearanceSettings.profileShowDataCenter) {
            SGSimpleSettings.shared.showDC = $0
        }
        RGMigrations.registerLegacyMirror(RGAppearanceSettings.profileShowDates) {
            SGSimpleSettings.shared.showCreationDate = $0
        }
        RGMigrations.registerLegacyMirror(RGAppearanceSettings.stickerSize) {
            SGSimpleSettings.shared.stickerSize = Int32(min(200.0, max(50.0, $0.rounded())))
        }
    }
}
