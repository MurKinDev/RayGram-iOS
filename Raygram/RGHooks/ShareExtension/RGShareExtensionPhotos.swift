// Compiled into ShareExtensionContext (filegroup //RayGram/RGHooks:ShareExtensionHookSources):
// photos sent from other apps through the share extension get the same size, JPEG quality and
// watermark as photos sent from the app (MEDIA-12). The settings are App Group ones
// (`RGOutgoingPhotoSettings`, `RGPhotoWatermarkSettings`); the handlers are the app's own.

import Foundation
import UIKit
import ImageCompression
import RGCore
import RGFeaturesShared
import RGCameraPipeline

/// From `rgShareExtensionDidStart`, before `RGHookRegistry.freeze()`.
func rgShareExtensionRegisterPhotoHandlers() {
    RGPhotoWatermarkSettings.declare()
    RGOutgoingImageHooks.parameters.register({ parameters in
        RGOutgoingPhotoSettings.apply(maxSide: &parameters.maxSide, jpegQuality: &parameters.jpegQuality, isHd: parameters.isHd)
    })
    RGOutgoingImageHooks.image.register({ image, _ in
        return RGPhotoWatermarkConfig.applyCurrent(to: image)
    }, order: 500)
}

/// RAY hook target, before the shared items are read (`TGItemProviderSignals.setRGPhotoMaxPixelSize`):
/// the long side a shared photo is decoded to when RayGram changes something about it, 0 when
/// nothing changes (the item provider then compresses it itself, as upstream does).
func rgShareExtensionPhotoMaxPixelSize() -> CGFloat {
    let maxSide = RGOutgoingImageHooks.maxSide(1280.0, hd: false)
    let quality = RGOutgoingImageHooks.jpegQuality(0.52, hd: false)
    if maxSide == 1280.0 && quality == 0.52 && RGPhotoWatermarkConfig.current() == nil {
        return 0.0
    }
    return maxSide
}
