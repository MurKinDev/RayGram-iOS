import Foundation
import RGCore

/// Every setting of the camera zone that the upstream camera modules read (round videos, the
/// gallery camera tile, watermarks). Declared once here, in a module that depends on RGCore only,
/// so `Camera`, `CameraNeo`, `CameraLegacy`, `MediaEditor` and the picker read the same registry the
/// menu writes. Defaults are Telegram's own behaviour: with every value at its default, all upstream
/// call sites take their original path.
///
/// Recording reads a snapshot (`RGRoundVideoConfig.recording()`) once per camera session, never
/// these values per frame.
public enum RGRoundVideoSettings {
    // MARK: Quality — 0 means «as Telegram does it»

    /// Side of the square in pixels: "standard" (Telegram's), "400", "512", "640".
    public static let resolution = RGSetting<String>("cameraMasks.roundVideo.resolution", default: "standard")
    /// Average video bitrate, kbit/s: 0 (Telegram's) or 500…4000 (a slider, step 500).
    public static let bitrate = RGSetting<Double>("cameraMasks.roundVideo.bitrate", default: 0.0)
    /// `RGRoundVideoCodec.rawValue`.
    public static let codec = RGSetting<String>("cameraMasks.roundVideo.codec", default: "h264")
    /// "30" or "60".
    public static let frameRate = RGSetting<String>("cameraMasks.roundVideo.frameRate", default: "30")
    /// `RGRoundVideoStabilization.rawValue`.
    public static let stabilization = RGSetting<String>("cameraMasks.roundVideo.stabilization", default: "standard")

    // MARK: Camera

    /// SG-F4: start round videos with the rear camera.
    public static let startWithRearCamera = RGSetting<Bool>("cameraMasks.roundVideo.rearCamera", default: false)
    /// `RGRoundVideoStartZoom.rawValue`.
    public static let startZoom = RGSetting<String>("cameraMasks.roundVideo.startZoom", default: "one")
    public static let rememberZoom = RGSetting<Bool>("cameraMasks.roundVideo.rememberZoom", default: false)
    public static let zoomSlider = RGSetting<Bool>("cameraMasks.roundVideo.zoomSlider", default: false)
    /// The back camera opens at 0.5× (the ultra-wide lens), at the start and after a flip
    /// (owner, 2026-10-28).
    public static let rearHalfZoom = RGSetting<Bool>("cameraMasks.roundVideo.rearHalfZoom", default: false)
    /// The zoom multiplier the user left the camera at (only kept while `rememberZoom` is on).
    public static let lastZoom = RGSetting<Double>("cameraMasks.roundVideo.lastZoom", default: 1.0, flags: [.noExport])
    public static let flipAnimation = RGSetting<Bool>("cameraMasks.roundVideo.flipAnimation", default: false)

    // MARK: Recording

    public static let countdown = RGSetting<Bool>("cameraMasks.roundVideo.countdown", default: false)
    public static let viewOnceByDefault = RGSetting<Bool>("cameraMasks.roundVideo.viewOnce", default: false)
    public static let sendAsRegularVideo = RGSetting<Bool>("cameraMasks.roundVideo.sendAsVideo", default: false)
    public static let saveCopyToGallery = RGSetting<Bool>("cameraMasks.roundVideo.saveToGallery", default: false)

    // MARK: Sound

    /// `RGRoundVideoMicrophoneMode.rawValue`; "default" leaves the audio session as Telegram sets it.
    public static let microphoneMode = RGSetting<String>("cameraMasks.roundVideo.microphone", default: "default")
    public static let normalizeAudio = RGSetting<Bool>("cameraMasks.roundVideo.normalize", default: false)
    public static let muteAudio = RGSetting<Bool>("cameraMasks.roundVideo.mute", default: false)

    // MARK: Watermark over the circle

    public static let watermark = RGSetting<Bool>("cameraMasks.roundVideo.watermark", default: false)
    public static let watermarkText = RGSetting<String>("cameraMasks.roundVideo.watermarkText", default: "")
    /// `RGRoundWatermarkPosition.rawValue`.
    public static let watermarkPosition = RGSetting<String>("cameraMasks.roundVideo.watermarkPosition", default: "bottom")
    /// `RGWatermarkFont.rawValue`.
    public static let watermarkFont = RGSetting<String>("cameraMasks.roundVideo.watermarkFont", default: "bold")
    /// % of the side, 2…12.
    public static let watermarkSize = RGSetting<Double>("cameraMasks.roundVideo.watermarkSize", default: 6.0)
    /// %, 10…100.
    public static let watermarkOpacity = RGSetting<Double>("cameraMasks.roundVideo.watermarkOpacity", default: 55.0)
    /// `RGWatermarkColor.rawValue`.
    public static let watermarkColor = RGSetting<String>("cameraMasks.roundVideo.watermarkColor", default: "white")

    // MARK: Gallery

    /// Every video picked from the gallery goes out as a round video.
    public static let galleryVideosAsRound = RGSetting<Bool>("cameraMasks.roundVideo.galleryAsRound", default: false)
    /// «Send as a round video» in the attachment picker's «…» menu (for the chosen videos only).
    public static let galleryMenuItem = RGSetting<Bool>("cameraMasks.roundVideo.galleryMenuItem", default: false)

    /// Settings the «reset the round video settings» row resets (the watermark and the gallery keys
    /// have their own rows and are reset with it as well).
    public static var resettableKeys: [RGRoundVideoAnySetting] {
        return [
            RGRoundVideoAnySetting(RGRoundVideoSettings.resolution),
            RGRoundVideoAnySetting(RGRoundVideoSettings.bitrate),
            RGRoundVideoAnySetting(RGRoundVideoSettings.codec),
            RGRoundVideoAnySetting(RGRoundVideoSettings.frameRate),
            RGRoundVideoAnySetting(RGRoundVideoSettings.stabilization),
            RGRoundVideoAnySetting(RGRoundVideoSettings.startWithRearCamera),
            RGRoundVideoAnySetting(RGRoundVideoSettings.startZoom),
            RGRoundVideoAnySetting(RGRoundVideoSettings.rememberZoom),
            RGRoundVideoAnySetting(RGRoundVideoSettings.zoomSlider),
            RGRoundVideoAnySetting(RGRoundVideoSettings.rearHalfZoom),
            RGRoundVideoAnySetting(RGRoundVideoSettings.lastZoom),
            RGRoundVideoAnySetting(RGRoundVideoSettings.flipAnimation),
            RGRoundVideoAnySetting(RGRoundVideoSettings.countdown),
            RGRoundVideoAnySetting(RGRoundVideoSettings.viewOnceByDefault),
            RGRoundVideoAnySetting(RGRoundVideoSettings.sendAsRegularVideo),
            RGRoundVideoAnySetting(RGRoundVideoSettings.saveCopyToGallery),
            RGRoundVideoAnySetting(RGRoundVideoSettings.microphoneMode),
            RGRoundVideoAnySetting(RGRoundVideoSettings.normalizeAudio),
            RGRoundVideoAnySetting(RGRoundVideoSettings.muteAudio),
            RGRoundVideoAnySetting(RGRoundVideoSettings.watermark),
            RGRoundVideoAnySetting(RGRoundVideoSettings.watermarkText),
            RGRoundVideoAnySetting(RGRoundVideoSettings.watermarkPosition),
            RGRoundVideoAnySetting(RGRoundVideoSettings.watermarkFont),
            RGRoundVideoAnySetting(RGRoundVideoSettings.watermarkSize),
            RGRoundVideoAnySetting(RGRoundVideoSettings.watermarkOpacity),
            RGRoundVideoAnySetting(RGRoundVideoSettings.watermarkColor),
            RGRoundVideoAnySetting(RGRoundVideoSettings.galleryVideosAsRound),
            RGRoundVideoAnySetting(RGRoundVideoSettings.galleryMenuItem)
        ]
    }

    static func declare() {
        let _ = RGRoundVideoSettings.resettableKeys
    }
}

/// A type-erased setting for the reset row.
public struct RGRoundVideoAnySetting {
    public let key: String
    public let isDefault: () -> Bool
    public let reset: () -> Void

    init<Value>(_ setting: RGSetting<Value>) {
        self.key = setting.key
        self.isDefault = {
            return setting.isDefault
        }
        self.reset = {
            setting.reset()
        }
    }
}

/// SG-F5: the camera tile in the attachment gallery.
public enum RGGalleryCameraSettings {
    /// No camera tile at all (the picker never starts the camera).
    public static let hideCamera = RGSetting<Bool>("cameraMasks.gallery.hideCamera", default: false)
    /// The tile stays but shows no live feed until it is tapped.
    public static let noLivePreview = RGSetting<Bool>("cameraMasks.gallery.noLivePreview", default: false)

    static func declare() {
        let _ = RGGalleryCameraSettings.hideCamera
        let _ = RGGalleryCameraSettings.noLivePreview
    }
}

/// «Водяной знак на фото». Read once per photo as a snapshot (`RGPhotoWatermarkConfig.current()`).
/// App Group settings: photos sent from other apps through the share extension get the mark too.
/// (Until 13.0 (190) they were global, under `cameraMasks.photoWatermark.*`; moved by the migration
/// `cameraMasks.photoWatermark.appGroup.v1`.)
public enum RGPhotoWatermarkSettings {
    public static let enabled = RGSetting<Bool>("cameraMasks.outgoingWatermark.enabled", default: false, scope: .appGroup, flags: [.extensions])
    public static let text = RGSetting<String>("cameraMasks.outgoingWatermark.text", default: "", scope: .appGroup, flags: [.extensions])
    /// `RGPhotoWatermarkPosition.rawValue`.
    public static let position = RGSetting<String>("cameraMasks.outgoingWatermark.position", default: "bottomRight", scope: .appGroup, flags: [.extensions])
    /// `RGWatermarkFont.rawValue`.
    public static let font = RGSetting<String>("cameraMasks.outgoingWatermark.font", default: "bold", scope: .appGroup, flags: [.extensions])
    /// % of the short side, 2…12.
    public static let size = RGSetting<Double>("cameraMasks.outgoingWatermark.size", default: 4.0, scope: .appGroup, flags: [.extensions])
    /// %, 10…100.
    public static let opacity = RGSetting<Double>("cameraMasks.outgoingWatermark.opacity", default: 55.0, scope: .appGroup, flags: [.extensions])
    /// `RGWatermarkColor.rawValue`.
    public static let color = RGSetting<String>("cameraMasks.outgoingWatermark.color", default: "white", scope: .appGroup, flags: [.extensions])
    public static let tiled = RGSetting<Bool>("cameraMasks.outgoingWatermark.tiled", default: false, scope: .appGroup, flags: [.extensions])

    /// Also from the share extension's launch: the extension reads these.
    public static func declare() {
        let _ = RGPhotoWatermarkSettings.enabled
        let _ = RGPhotoWatermarkSettings.text
        let _ = RGPhotoWatermarkSettings.position
        let _ = RGPhotoWatermarkSettings.font
        let _ = RGPhotoWatermarkSettings.size
        let _ = RGPhotoWatermarkSettings.opacity
        let _ = RGPhotoWatermarkSettings.color
        let _ = RGPhotoWatermarkSettings.tiled
    }
}

public enum RGRoundVideoCodec: String, CaseIterable {
    case h264
    case hevc
}

public enum RGRoundVideoStabilization: String, CaseIterable {
    case standard
    case off
    case cinematic
}

/// 0.5× is not a start zoom: it is «0,5× на задней камере» (`RGRoundVideoSettings.rearHalfZoom`).
public enum RGRoundVideoStartZoom: String, CaseIterable {
    case one
    case two
    case last

    /// Fixed multiplier of the camera's neutral (1×) zoom; `last` is resolved by the config.
    public var multiplier: Double? {
        switch self {
        case .one:
            return 1.0
        case .two:
            return 2.0
        case .last:
            return nil
        }
    }
}

public enum RGRoundVideoMicrophoneMode: String, CaseIterable {
    /// The audio session as Telegram configures it.
    case standard = "default"
    /// `AVAudioSession.Mode.videoRecording`: no voice processing.
    case videoRecording
    /// `AVAudioSession.Mode.voiceChat`: the system's noise and echo cancellation.
    case voiceChat
}

public enum RGWatermarkFont: String, CaseIterable {
    case regular
    case bold
    case mono
    case italic
}

public enum RGWatermarkColor: String, CaseIterable {
    case white
    case black
    case red
    case yellow
}

/// Positions inside the circle: only horizontally centred ones, corners would be cut by the mask.
public enum RGRoundWatermarkPosition: String, CaseIterable {
    case bottom
    case top
    case center
}

public enum RGPhotoWatermarkPosition: String, CaseIterable {
    case bottomRight
    case bottomLeft
    case topRight
    case topLeft
    case center
}

public enum RGCameraPipelineSettings {
    /// Touches every declaration of this module (called from `RGCameraMasksModule.register()`).
    public static func declare() {
        RGRoundVideoSettings.declare()
        RGGalleryCameraSettings.declare()
        RGPhotoWatermarkSettings.declare()
    }
}
