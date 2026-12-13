import RGCore
import RGSimpleSettings

/// Keep host code that still reads SGSimpleSettings in sync with the RayGram registry.
enum RGCallsMediaLegacyBridges {
    static func register() {
        RGMigrations.registerLegacyMirror(RGCallsMediaSettings.uploadBoost) {
            SGSimpleSettings.shared.uploadSpeedBoost = $0
        }
        RGMigrations.registerLegacyMirror(RGCallsMediaSettings.largePhotos) {
            SGSimpleSettings.shared.sendLargePhotos = $0
        }
        RGMigrations.registerLegacyMirror(RGCallsMediaSettings.downloadBoost) { value in
            let mode = RGDownloadBoostMode(rawValue: value) ?? .off
            SGSimpleSettings.shared.downloadSpeedBoost = mode == .off ? "none" : mode.rawValue
        }
        RGMigrations.registerLegacyMirror(RGCallsMediaSettings.photoQuality) { value in
            // The empty choice uses Telegram's chat quality. Stories pass their own fallback.
            let quality = Int(value) ?? 60
            SGSimpleSettings.shared.outgoingPhotoQuality = Int32(quality > 0 ? min(100, max(50, quality)) : 60)
        }
    }
}
