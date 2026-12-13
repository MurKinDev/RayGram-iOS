import Foundation
import RGCore
import RGCameraPipeline
import RGFeaturesShared

/// One-time moves of the old app's settings of this zone. Only values the user really stored are
/// moved (a missing key keeps the new default, which is Telegram's behaviour). Files (own masks,
/// virtual camera media) are moved separately, off the launch thread, by the stores.
enum RGCameraMasksMigrations {
    static func register() {
        RGMigrations.registerGlobal(id: "cameraMasks.roundVideo.v1", RGCameraMasksMigrations.migrateRoundVideo)
        RGMigrations.registerGlobal(id: "cameraMasks.photoWatermark.v1", RGCameraMasksMigrations.migratePhotoWatermark)
        RGMigrations.registerGlobal(id: "cameraMasks.masks.v1", RGCameraMasksMigrations.migrateMasks)
        RGMigrations.registerGlobal(id: "cameraMasks.virtualCamera.v1", RGCameraMasksMigrations.migrateVirtualCamera)
        // Repairs of what builds up to 13.0 (190) carried over (MEDIA-11, MEDIA-13).
        RGMigrations.registerGlobal(id: "cameraMasks.photoWatermark.appGroup.v1", RGCameraMasksMigrations.movePhotoWatermarkToAppGroup)
        RGMigrations.registerGlobal(id: "cameraMasks.roundVideo.halfZoom.v1", RGCameraMasksMigrations.repairStartZoom)
        RGMigrations.registerGlobal(id: "cameraMasks.masks.catalogSelection.v1", RGCameraMasksMigrations.dropUnavailableCatalogMasks)
        // The old Swiftgram screen's gallery switches (the section under «Деньги», removed
        // 2026-11-27): «отключить камеру» and «скрыть камеру» are the same polarity.
        RGMigrations.registerGlobal(id: "cameraMasks.gallery.legacy.v1") { legacy in
            RGCameraMasksMigrations.moveBool(legacy, "disableGalleryCamera", RGGalleryCameraSettings.hideCamera)
            RGCameraMasksMigrations.moveBool(legacy, "disableGalleryCameraPreview", RGGalleryCameraSettings.noLivePreview)
        }
    }

    // MARK: Helpers

    private static func moveBool(_ legacy: RGLegacyDefaults, _ key: String, _ setting: RGSetting<Bool>, inverted: Bool = false) {
        if let value = legacy.bool(key) {
            setting.set(inverted ? !value : value)
        }
        legacy.removeLegacyKey(key)
    }

    private static func moveText(_ legacy: RGLegacyDefaults, _ key: String, _ setting: RGSetting<String>, limit: Int) {
        if let value = legacy.string(key) {
            setting.set(String(value.trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit)))
        }
        legacy.removeLegacyKey(key)
    }

    private static func moveNumber(_ legacy: RGLegacyDefaults, _ key: String, _ setting: RGSetting<Double>, range: ClosedRange<Double>) {
        if let value = legacy.double(key) {
            setting.set(min(range.upperBound, max(range.lowerBound, value.rounded())))
        }
        legacy.removeLegacyKey(key)
    }

    /// An old integer code → the new string value; unknown codes keep the default.
    private static func moveCode(_ legacy: RGLegacyDefaults, _ key: String, _ setting: RGSetting<String>, _ map: [Int: String]) {
        if let code = legacy.int(key), let value = map[code] {
            setting.set(value)
        }
        legacy.removeLegacyKey(key)
    }

    private static let fontCodes: [Int: String] = [0: RGWatermarkFont.regular.rawValue, 1: RGWatermarkFont.bold.rawValue, 2: RGWatermarkFont.mono.rawValue, 3: RGWatermarkFont.italic.rawValue]
    private static let colorCodes: [Int: String] = [0: RGWatermarkColor.white.rawValue, 1: RGWatermarkColor.black.rawValue, 2: RGWatermarkColor.red.rawValue, 3: RGWatermarkColor.yellow.rawValue]

    // MARK: Round videos (`RoundVideo.*`, two `MiscSettings.*` keys)

    private static func migrateRoundVideo(_ legacy: RGLegacyDefaults) {
        // 400 is Telegram's own side; 720 was offered but is above what the server takes as a
        // round video, so it becomes the largest side that still is one.
        if let side = legacy.int("RoundVideo.resolution") {
            switch side {
            case 512:
                RGRoundVideoSettings.resolution.set("512")
            case 640, 720:
                RGRoundVideoSettings.resolution.set("640")
            default:
                break
            }
        }
        legacy.removeLegacyKey("RoundVideo.resolution")
        // 1000 kbit/s was the old default and is Telegram's own rate: it stays «standard».
        if let kbps = legacy.int("RoundVideo.bitrateKbps"), kbps != 1000 {
            RGRoundVideoSettings.bitrate.set(min(4000.0, max(500.0, (Double(kbps) / 500.0).rounded() * 500.0)))
        }
        legacy.removeLegacyKey("RoundVideo.bitrateKbps")
        RGCameraMasksMigrations.moveCode(legacy, "RoundVideo.fps", RGRoundVideoSettings.frameRate, [60: "60"])
        RGCameraMasksMigrations.moveCode(legacy, "RoundVideo.codec", RGRoundVideoSettings.codec, [1: RGRoundVideoCodec.hevc.rawValue])
        RGCameraMasksMigrations.moveCode(legacy, "RoundVideo.stabilization", RGRoundVideoSettings.stabilization, [0: RGRoundVideoStabilization.off.rawValue, 2: RGRoundVideoStabilization.cinematic.rawValue])
        // Code 0 (start at 0.5×) is «0,5× на задней камере» here: 0.5× exists only on the back camera.
        if legacy.int("RoundVideo.startZoom") == 0 {
            RGRoundVideoSettings.rearHalfZoom.set(true)
        }
        RGCameraMasksMigrations.moveCode(legacy, "RoundVideo.startZoom", RGRoundVideoSettings.startZoom, [2: RGRoundVideoStartZoom.two.rawValue, 3: RGRoundVideoStartZoom.last.rawValue])
        RGCameraMasksMigrations.moveBool(legacy, "RoundVideo.rememberZoom", RGRoundVideoSettings.rememberZoom)
        RGCameraMasksMigrations.moveBool(legacy, "RoundVideo.zoomSlider", RGRoundVideoSettings.zoomSlider)
        if let zoom = legacy.double("RoundVideo.lastZoomFactor") {
            RGRoundVideoSettings.lastZoom.set(min(RGRoundVideoConfig.maximumZoom, max(0.5, zoom)))
        }
        legacy.removeLegacyKey("RoundVideo.lastZoomFactor")
        RGCameraMasksMigrations.moveBool(legacy, "RoundVideo.sendAsRegularVideo", RGRoundVideoSettings.sendAsRegularVideo)
        RGCameraMasksMigrations.moveBool(legacy, "RoundVideo.countdownEnabled", RGRoundVideoSettings.countdown)
        RGCameraMasksMigrations.moveBool(legacy, "RoundVideo.viewOnceByDefault", RGRoundVideoSettings.viewOnceByDefault)
        RGCameraMasksMigrations.moveBool(legacy, "RoundVideo.saveCopyToGallery", RGRoundVideoSettings.saveCopyToGallery)
        // Code 0 («video recording») was the old default; the new default leaves the session as
        // Telegram sets it, so only the explicit «conversation» choice is carried over.
        RGCameraMasksMigrations.moveCode(legacy, "RoundVideo.micMode", RGRoundVideoSettings.microphoneMode, [1: RGRoundVideoMicrophoneMode.voiceChat.rawValue])
        RGCameraMasksMigrations.moveBool(legacy, "RoundVideo.normalizeAudio", RGRoundVideoSettings.normalizeAudio)
        RGCameraMasksMigrations.moveBool(legacy, "RoundVideo.muteAudio", RGRoundVideoSettings.muteAudio)
        RGCameraMasksMigrations.moveBool(legacy, "RoundVideo.watermarkEnabled", RGRoundVideoSettings.watermark)
        RGCameraMasksMigrations.moveText(legacy, "RoundVideo.watermarkText", RGRoundVideoSettings.watermarkText, limit: 48)
        RGCameraMasksMigrations.moveCode(legacy, "RoundVideo.watermarkPosition", RGRoundVideoSettings.watermarkPosition, [0: RGRoundWatermarkPosition.bottom.rawValue, 1: RGRoundWatermarkPosition.top.rawValue, 2: RGRoundWatermarkPosition.center.rawValue])
        RGCameraMasksMigrations.moveCode(legacy, "RoundVideo.watermarkFontStyle", RGRoundVideoSettings.watermarkFont, RGCameraMasksMigrations.fontCodes)
        RGCameraMasksMigrations.moveNumber(legacy, "RoundVideo.watermarkSize", RGRoundVideoSettings.watermarkSize, range: 2.0 ... 12.0)
        RGCameraMasksMigrations.moveNumber(legacy, "RoundVideo.watermarkOpacity", RGRoundVideoSettings.watermarkOpacity, range: 10.0 ... 100.0)
        RGCameraMasksMigrations.moveCode(legacy, "RoundVideo.watermarkColor", RGRoundVideoSettings.watermarkColor, RGCameraMasksMigrations.colorCodes)

        RGCameraMasksMigrations.moveBool(legacy, "MiscSettings.autoSendVideosAsRoundVideo", RGRoundVideoSettings.galleryVideosAsRound)
        // The one-shot «send the next video as a round video» flag is replaced by per-asset marks.
        legacy.removeLegacyKey("MiscSettings.sendNextAsRoundVideo")
        RGCameraMasksMigrations.moveBool(legacy, "MiscSettings.roundVideoFlipAnimation", RGRoundVideoSettings.flipAnimation)

        // SG-F4, round videos from the rear camera.
        RGCameraMasksMigrations.moveBool(legacy, "startTelescopeWithRearCam", RGRoundVideoSettings.startWithRearCamera)
        // SG-F5, the camera tile of the attachment gallery.
        RGCameraMasksMigrations.moveBool(legacy, "disableGalleryCamera", RGGalleryCameraSettings.hideCamera)
        RGCameraMasksMigrations.moveBool(legacy, "disableGalleryCameraPreview", RGGalleryCameraSettings.noLivePreview)
    }

    // MARK: Photo watermark (`MiscSettings.photoWatermark*`)

    private static func migratePhotoWatermark(_ legacy: RGLegacyDefaults) {
        RGCameraMasksMigrations.moveBool(legacy, "MiscSettings.photoWatermarkEnabled", RGPhotoWatermarkSettings.enabled)
        RGCameraMasksMigrations.moveText(legacy, "MiscSettings.photoWatermarkText", RGPhotoWatermarkSettings.text, limit: 40)
        RGCameraMasksMigrations.moveCode(legacy, "MiscSettings.photoWatermarkPosition", RGPhotoWatermarkSettings.position, [
            0: RGPhotoWatermarkPosition.bottomRight.rawValue,
            1: RGPhotoWatermarkPosition.topLeft.rawValue,
            2: RGPhotoWatermarkPosition.topRight.rawValue,
            3: RGPhotoWatermarkPosition.center.rawValue,
            4: RGPhotoWatermarkPosition.bottomLeft.rawValue
        ])
        RGCameraMasksMigrations.moveCode(legacy, "MiscSettings.photoWatermarkFontStyle", RGPhotoWatermarkSettings.font, RGCameraMasksMigrations.fontCodes)
        RGCameraMasksMigrations.moveNumber(legacy, "MiscSettings.photoWatermarkSize", RGPhotoWatermarkSettings.size, range: 2.0 ... 12.0)
        RGCameraMasksMigrations.moveNumber(legacy, "MiscSettings.photoWatermarkOpacity", RGPhotoWatermarkSettings.opacity, range: 10.0 ... 100.0)
        RGCameraMasksMigrations.moveCode(legacy, "MiscSettings.photoWatermarkColor", RGPhotoWatermarkSettings.color, RGCameraMasksMigrations.colorCodes)
        RGCameraMasksMigrations.moveBool(legacy, "MiscSettings.photoWatermarkTiled", RGPhotoWatermarkSettings.tiled)
    }

    // MARK: Masks and the anonymous mode

    /// A catalog mask can be used only while the catalog can be downloaded; the old app's copies of
    /// catalog masks are not carried over (`RGMaskStore.migrateLegacyMasks` drops them).
    private static func isUsable(_ selection: RGMaskSelection) -> Bool {
        switch selection {
        case .none:
            return false
        case .catalog:
            return RGMaskCatalog.isAvailable
        case .builtIn, .user:
            return true
        }
    }

    private static func migrateMasks(_ legacy: RGLegacyDefaults) {
        // A chosen mask applied to every round video in the old app: the new switch is turned on
        // only for users who had one this build can show (a catalog mask can not be prepared while
        // the catalog is off: the switch would be on and nothing would happen).
        if let stored = legacy.string("selectedVideoMaskSelection"), let selection = RGMaskSelection.fromLegacy(stored), RGCameraMasksMigrations.isUsable(selection) {
            RGMaskSettings.selection.set(selection.storage)
            RGMaskSettings.enabled.set(true)
        }
        legacy.removeLegacyKey("selectedVideoMaskSelection")
        if let megabytes = legacy.int("maskCacheDiskLimitMB") {
            let options = [50, 100, 200, 400, 800, 1024]
            let nearest = options.min(by: { abs($0 - megabytes) < abs($1 - megabytes) }) ?? 200
            RGMaskSettings.cacheLimit.set("\(nearest)")
        }
        legacy.removeLegacyKey("maskCacheDiskLimitMB")
        // «Apply automatically» never did anything (no reader in the old app): dropped.
        legacy.removeLegacyKey("videoMaskAutoApply")
        RGCameraMasksMigrations.moveBool(legacy, "videoMaskCallsEnabled", RGMaskSettings.inCalls)

        if let id = legacy.string("anonymousModeMaskId") {
            // An unusable one keeps the default anonymous mask, so the face is always covered.
            let selection = RGMaskSelection.fromLegacyMaskId(id)
            if RGCameraMasksMigrations.isUsable(selection) {
                RGAnonymousMode.mask.set(selection.storage)
            }
        }
        legacy.removeLegacyKey("anonymousModeMaskId")
        RGCameraMasksMigrations.moveText(legacy, "anonymousModeVoicePreset", RGAnonymousMode.voice, limit: 64)
        // The old mode was one switch for every account plus a snapshot of the voice changer it
        // restored on exit. The new mode is per account and never touches the user's own preset,
        // so the old state is not carried over: the mode starts off.
        for key in ["RG.anonymous.video.active", "RG.anonymous.voice.savedPresetId", "RG.anonymous.voice.savedEnabled", "RG.anonymous.voice.didSaveState"] {
            legacy.removeLegacyKey(key)
        }
        // The old catalog cache lived in UserDefaults; the new one is a file in Caches.
        legacy.removeLegacyKey("RG.masks.catalog.json")
        legacy.removeLegacyKey("RG.masks.catalog.fetchedAt")
    }

    // MARK: Repairs

    /// The photo watermark moved from global.json to the App Group file the share extension reads
    /// (MEDIA-12), under new keys: the values stored under the old ones are carried over.
    private static func movePhotoWatermarkToAppGroup(_ legacy: RGLegacyDefaults) {
        let prefix = "cameraMasks.photoWatermark."
        if let value = RGRetiredSettings.value(prefix + "enabled", as: Bool.self) {
            RGPhotoWatermarkSettings.enabled.set(value)
        }
        if let value = RGRetiredSettings.value(prefix + "text", as: String.self) {
            RGPhotoWatermarkSettings.text.set(value)
        }
        if let value = RGRetiredSettings.value(prefix + "position", as: String.self) {
            RGPhotoWatermarkSettings.position.set(value)
        }
        if let value = RGRetiredSettings.value(prefix + "font", as: String.self) {
            RGPhotoWatermarkSettings.font.set(value)
        }
        if let value = RGRetiredSettings.value(prefix + "size", as: Double.self) {
            RGPhotoWatermarkSettings.size.set(value)
        }
        if let value = RGRetiredSettings.value(prefix + "opacity", as: Double.self) {
            RGPhotoWatermarkSettings.opacity.set(value)
        }
        if let value = RGRetiredSettings.value(prefix + "color", as: String.self) {
            RGPhotoWatermarkSettings.color.set(value)
        }
        if let value = RGRetiredSettings.value(prefix + "tiled", as: Bool.self) {
            RGPhotoWatermarkSettings.tiled.set(value)
        }
        RGRetiredSettings.remove(prefixes: [prefix])
    }

    /// Builds up to 190 carried the old 0.5× start over as a start zoom no menu row offers; it is
    /// «0,5× на задней камере» now. A remembered zoom above the slider's end is cut to it.
    private static func repairStartZoom(_ legacy: RGLegacyDefaults) {
        if RGRoundVideoSettings.startZoom.value == "half" {
            RGRoundVideoSettings.startZoom.reset()
            RGRoundVideoSettings.rearHalfZoom.set(true)
        }
        if RGRoundVideoSettings.lastZoom.value > RGRoundVideoConfig.maximumZoom {
            RGRoundVideoSettings.lastZoom.set(RGRoundVideoConfig.maximumZoom)
        }
    }

    /// Builds up to 190 carried a catalog mask over and switched masks on, although the catalog is
    /// off and the old copies are gone: the choice is dropped (and masks switched off with it), the
    /// anonymous mask goes back to its default.
    private static func dropUnavailableCatalogMasks(_ legacy: RGLegacyDefaults) {
        if RGMaskCatalog.isAvailable {
            return
        }
        if case .catalog = RGMaskSelection(storage: RGMaskSettings.selection.value) {
            RGMaskSettings.selection.reset()
            RGMaskSettings.enabled.set(false)
        }
        if case .catalog = RGMaskSelection(storage: RGAnonymousMode.mask.value) {
            RGAnonymousMode.mask.reset()
        }
    }

    // MARK: Virtual camera (`rgCallVirtualCamera*`)

    private struct LegacyCallMediaItem: Decodable {
        let id: String
        let title: String
        let fileName: String
        let kind: String
        let createdAt: Double
    }

    private static func migrateVirtualCamera(_ legacy: RGLegacyDefaults) {
        if let raw = legacy.string("rgCallVirtualCameraItems"), let data = raw.data(using: .utf8), let items = try? JSONDecoder().decode([LegacyCallMediaItem].self, from: data) {
            // Audio items belong to the soundboard (calls zone), not to the camera.
            let converted: [RGVirtualCameraItem] = items.compactMap { item in
                guard let kind = RGVirtualCameraItem.Kind(rawValue: item.kind) else {
                    return nil
                }
                return RGVirtualCameraItem(id: item.id, title: item.title, fileName: item.fileName, kind: kind, createdAt: item.createdAt)
            }
            if !converted.isEmpty {
                RGVirtualCameraSettings.items.set(converted)
            }
        }
        legacy.removeLegacyKey("rgCallVirtualCameraItems")
        RGCameraMasksMigrations.moveBool(legacy, "rgCallVirtualCameraEnabled", RGVirtualCameraSettings.enabled)
        if let selected = legacy.string("rgCallVirtualCameraSelectedId"), RGVirtualCameraSettings.items.value.contains(where: { $0.id == selected }) {
            RGVirtualCameraSettings.selected.set(selected)
        }
        legacy.removeLegacyKey("rgCallVirtualCameraSelectedId")
        RGCameraMasksMigrations.moveBool(legacy, "rgCallVirtualCameraLoop", RGVirtualCameraSettings.loop)
    }
}
