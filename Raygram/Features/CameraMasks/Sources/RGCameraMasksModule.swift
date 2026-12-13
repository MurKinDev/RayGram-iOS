import Foundation
import TelegramCore
import AccountContext
import RGCore
import RGSimpleSettings
import RGHooks
import RGCameraPipeline
import RGCallCameraHooks
import RGCallsMediaHooks
import RGFeaturesShared

/// Entry point of the RGCameraMasks feature module. Owner: W3-2.
public enum RGCameraMasksModule {
    /// Declares settings, menu rows, hook handlers and migrations. Called once on the main
    /// thread from `RGFeatures.registerAll()`, before `RGHookRegistry.freeze()`.
    public static func register() {
        assert(Thread.isMainThread)
        RGCameraPipelineSettings.declare()
        RGMaskSettings.declare()
        RGVirtualCameraSettings.declare()
        RGCameraMasksMigrations.register()
        RGMigrations.registerLegacyMirror(RGRoundVideoSettings.startWithRearCamera) {
            SGSimpleSettings.shared.startTelescopeWithRearCam = $0
        }

        // Round videos: the masks button, panel and processor exist only while masks are on (or
        // the anonymous mode of this account is). Otherwise the camera screen is upstream's.
        RGCameraHooks.roundVideoCamera.register({ context in
            guard RGMaskEngine.isActive(for: context.accountId) else {
                return nil
            }
            return RGRoundVideoMasksExtension(accountId: context.accountId)
        }, order: 100)

        // Calls: one processor in the capturer's frame hook (returns at once while masks are off),
        // the virtual camera's capturer, and two buttons in the call screen's column.
        RGCallMasks.install()
        RGCallCameraHooks.cameraCapturer.register({
            return RGVirtualCameraFeeder.makeCapturer()
        }, order: 100)
        RGCallCameraHooks.cameraSwitch.register({ capturer, isFront in
            return RGVirtualCameraFeeder.switchCamera(capturer: capturer, isFront: isFront)
        }, order: 100)
        RGCallsMediaHooks.overlayItems.register({ screen in
            let accountId = screen.context.account.id.rg
            RGCallMasks.shared.currentAccount = accountId
            // Only the buttons of features that are on: with both off the call screen gets no overlay.
            var items: [RGCallOverlayItem] = []
            if RGMaskSettings.inCalls.value || RGAnonymousMode.isActive.value(for: accountId) {
                items.append(RGCallMasksOverlayItem(accountId: accountId))
            }
            if RGVirtualCameraSettings.enabled.value {
                items.append(RGVirtualCameraOverlayItem(call: screen.call, groupCall: screen.groupCall))
            }
            return items
        }, order: 200)

        // Outgoing media: the photo watermark and «video as a round video».
        RGPhotoWatermarkHandler.register()
        RGRoundVideoImportHandler.register()

        // Telegram's size limit of a round video, known before any round video is encoded (the
        // gallery ones too, which never open the round camera); the camera re-reads it.
        RGLifecycleHooks.rootControllersDidLoad.register({ context, _ in
            RGRoundVideoServerLimits.update(encoding: context.getAppConfigValue("round_video_encoding") as? [String: Any])
            // The calls' account and own video for masks and the virtual camera, also without a call screen.
            RGCameraCallsMonitor.shared.start(sharedContext: context.sharedContext)
        }, order: 300)

        RGCameraMasksMenu.register()

        // Files of the old app (own masks, virtual camera media): moved once, off the launch
        // thread; each is a single existence check when there is nothing to move.
        RGMaskStore.migrateLegacyMasksIfNeeded()
        RGVirtualCameraLibrary.migrateLegacyFilesIfNeeded()
    }
}
