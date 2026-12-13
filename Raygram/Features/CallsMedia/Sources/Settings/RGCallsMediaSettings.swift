import Foundation
import RGCore
import RGFeaturesShared

/// One sound of the call soundboard. The file lives in the soundboard directory (`RGCallSoundLibrary`);
/// only these metadata are in the settings registry.
struct RGCallSoundItem: Codable, Equatable, RGSettingValue {
    var id: String
    var title: String
    var fileName: String
    /// A sound imported by the old RayGram: the file is still in its old `Documents/rgcall/soundboard`.
    var isLegacy: Bool
    var createdAt: Double
}

/// One saved call recording of an account. The file is in that account's recordings directory.
struct RGCallRecordingItem: Codable, Equatable, RGSettingValue {
    enum Kind: String, Codable {
        case audio
        case video
    }

    var id: String
    var fileName: String
    var kind: Kind
    /// Peer of the 1:1 call (canonical key) and its name at the time of the call.
    var peer: RGPeerKey?
    var peerTitle: String
    var startDate: Double
    var duration: Double
    var size: Int64
}

enum RGDownloadBoostMode: String {
    case off
    case medium
    case maximum
}

/// Every setting of the zone. Declared once here; defaults only here.
enum RGCallsMediaSettings {
    // MARK: Calls

    /// `RGCallRecordingMode.rawValue` (one choice since 2026-10-27; replaced «аудиозвонки» / «видеозвонки»).
    static let recordCalls = RGSetting<String>("calls.record", default: RGCallRecordingMode.off.rawValue)
    static let recordOwnVoice = RGSetting<Bool>("calls.recordOwnVoice", default: false)
    static let silentMute = RGSetting<Bool>("calls.silentMute", default: false)
    static let disableRating = RGSetting<Bool>("calls.disableRating", default: false)
    static let statsOverlay = RGSetting<Bool>("calls.statsOverlay", default: false)
    /// Origin of the dragged stats panel, `[x, y]` relative to the screen; empty = default corner.
    static let statsPanelOrigin = RGSetting<[Double]>("calls.statsPanelOrigin", default: [], flags: [.noExport])
    static let soundboard = RGSetting<Bool>("calls.soundboard", default: false)
    /// 0.1…1.0.
    static let soundboardVolume = RGSetting<Double>("calls.soundboardVolume", default: 0.8)
    static let soundboardDuck = RGSetting<Bool>("calls.soundboardDuck", default: false)
    /// Files stay on this device, so the list is not exported.
    static let soundboardItems = RGSetting<[RGCallSoundItem]>("calls.soundboardItems", default: [], flags: [.noExport])
    static let forceTcp = RGSetting<Bool>("calls.forceTcp", default: false)
    /// Recordings of the account (files in the account's directory).
    static let recordings = RGAccountSetting<[RGCallRecordingItem]>("calls.recordings", default: [], flags: [.noExport])

    /// What «Записывать звонки» is set to.
    static var recordingMode: RGCallRecordingMode {
        return RGCallRecordingMode.resolved(RGCallsMediaSettings.recordCalls.value)
    }

    // MARK: Downloads and quality

    static let statusInChatList = RGSetting<Bool>("downloads.statusInChatList", default: false)
    static let statusInChat = RGSetting<Bool>("downloads.statusInChat", default: false)
    static let uploadBoost = RGSetting<Bool>("downloads.uploadBoost", default: false)
    /// `RGDownloadBoostMode` raw value.
    static let downloadBoost = RGSetting<String>("downloads.downloadBoost", default: RGDownloadBoostMode.off.rawValue)
    /// Declared in RGFeaturesShared (App Group): the share extension follows them too.
    static let photoQuality = RGOutgoingPhotoSettings.quality
    static let largePhotos = RGOutgoingPhotoSettings.largePhotos

    // MARK: Gallery

    /// On by default: Swiftgram adds both items always (W6-SGD, owner's decision 2026-10-29).
    static let copyPhotoItem = RGSetting<Bool>("gallery.copyPhoto", default: true)
    static let airPlayItem = RGSetting<Bool>("gallery.airPlay", default: true)

    // MARK: Subtitles

    static let subtitles = RGSetting<Bool>("subtitles.enabled", default: false)
    static let subtitlesTranslate = RGSetting<Bool>("subtitles.translate", default: false)
    /// Target language code; "" = the language of the app.
    static let subtitlesLanguage = RGSetting<String>("subtitles.language", default: "")

    static func declare() {
        let _ = RGCallsMediaSettings.recordCalls
        let _ = RGCallsMediaSettings.recordOwnVoice
        let _ = RGCallsMediaSettings.silentMute
        let _ = RGCallsMediaSettings.disableRating
        let _ = RGCallsMediaSettings.statsOverlay
        let _ = RGCallsMediaSettings.statsPanelOrigin
        let _ = RGCallsMediaSettings.soundboard
        let _ = RGCallsMediaSettings.soundboardVolume
        let _ = RGCallsMediaSettings.soundboardDuck
        let _ = RGCallsMediaSettings.soundboardItems
        let _ = RGCallsMediaSettings.forceTcp
        let _ = RGCallsMediaSettings.recordings

        let _ = RGCallsMediaSettings.statusInChatList
        let _ = RGCallsMediaSettings.statusInChat
        let _ = RGCallsMediaSettings.uploadBoost
        let _ = RGCallsMediaSettings.downloadBoost
        let _ = RGCallsMediaSettings.photoQuality
        let _ = RGCallsMediaSettings.largePhotos

        let _ = RGCallsMediaSettings.copyPhotoItem
        let _ = RGCallsMediaSettings.airPlayItem

        let _ = RGCallsMediaSettings.subtitles
        let _ = RGCallsMediaSettings.subtitlesTranslate
        let _ = RGCallsMediaSettings.subtitlesLanguage
    }
}
