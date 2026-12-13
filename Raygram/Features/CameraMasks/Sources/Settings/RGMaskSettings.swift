import Foundation
import RGCore

/// Settings of the masks themselves (round videos, calls, the catalog, the virtual camera). The
/// camera-pipeline settings (round video quality, watermarks, gallery camera) live in
/// RGCameraPipeline, the anonymous mode in RGFeaturesShared.
enum RGMaskSettings {
    /// Masks in round videos: the button and panel on the camera screen, and processing.
    static let enabled = RGSetting<Bool>("cameraMasks.masks.enabled", default: false)
    /// `RGMaskSelection.storage`.
    static let selection = RGSetting<String>("cameraMasks.masks.selection", default: "")
    /// The same mask in calls (front camera).
    static let inCalls = RGSetting<Bool>("cameraMasks.masks.calls", default: false)
    /// Disk limit of downloaded catalog masks, MB: "50", "100", "200", "400", "800", "1024".
    static let cacheLimit = RGSetting<String>("cameraMasks.masks.cacheLimit", default: "200")
    /// Service state of the catalog: never exported.
    static let catalogETag = RGSetting<String>("cameraMasks.masks.catalogETag", default: "", flags: [.noExport])
    static let catalogFetchedAt = RGSetting<Double>("cameraMasks.masks.catalogFetchedAt", default: 0.0, flags: [.noExport])

    static func declare() {
        let _ = RGMaskSettings.enabled
        let _ = RGMaskSettings.selection
        let _ = RGMaskSettings.inCalls
        let _ = RGMaskSettings.cacheLimit
        let _ = RGMaskSettings.catalogETag
        let _ = RGMaskSettings.catalogFetchedAt
    }
}

/// One item of the virtual camera library: metadata here, the file in the app container.
struct RGVirtualCameraItem: Codable, Equatable, RGSettingValue {
    enum Kind: String, Codable {
        case image
        case gif
        case video
    }

    var id: String
    var title: String
    /// File name only (the container path changes between installs).
    var fileName: String
    var kind: Kind
    var createdAt: Double
}

enum RGVirtualCameraSettings {
    /// Calls send a picture, GIF or video instead of the camera.
    static let enabled = RGSetting<Bool>("cameraMasks.virtualCamera.enabled", default: false)
    /// Id of the chosen item; "" = none (the real camera).
    static let selected = RGSetting<String>("cameraMasks.virtualCamera.selected", default: "")
    /// A video starts over at the end (otherwise its last frame stays).
    static let loop = RGSetting<Bool>("cameraMasks.virtualCamera.loop", default: false)
    /// The library (files stay on this device: not exported).
    static let items = RGSetting<[RGVirtualCameraItem]>("cameraMasks.virtualCamera.items", default: [], flags: [.noExport])

    static func declare() {
        let _ = RGVirtualCameraSettings.enabled
        let _ = RGVirtualCameraSettings.selected
        let _ = RGVirtualCameraSettings.loop
        let _ = RGVirtualCameraSettings.items
    }

    static var selectedItem: RGVirtualCameraItem? {
        guard RGVirtualCameraSettings.enabled.value else {
            return nil
        }
        let id = RGVirtualCameraSettings.selected.value
        if id.isEmpty {
            return nil
        }
        return RGVirtualCameraSettings.items.value.first(where: { $0.id == id })
    }
}
