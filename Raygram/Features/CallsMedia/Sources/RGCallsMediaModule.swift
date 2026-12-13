import Foundation
import SwiftSignalKit
import TelegramCore

/// Entry point of the RGCallsMedia feature module. Owner: W3-3.
public enum RGCallsMediaModule {
    /// Declares settings, menu rows, hook handlers and migrations. Called once on the main
    /// thread from `RGFeatures.registerAll()`, before `RGHookRegistry.freeze()`.
    public static func register() {
        assert(Thread.isMainThread)
        RGCallsMediaSettings.declare()
        RGCallsMediaMigrations.register()
        RGCallsMediaLegacyBridges.register()

        RGAccountHooks.accountWillBeRemoved.register({ id in
            RGDownloadStatusService.dropAccount(id)
        })

        RGTransferTuning.register()
        RGGalleryTweaks.register()
        RGSubtitlesFeature.register()
        RGDownloadStatusViews.register()
        RGCallFeatures.register()
        RGCallsMediaMenu.register()

        // Handlers of the points that requests R1 and R2 add to RGHooks (Sources/Pending).
        RGCallsMediaPending.register()
    }
}
