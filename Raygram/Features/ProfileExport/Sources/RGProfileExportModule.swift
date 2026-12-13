import Foundation
import SwiftSignalKit
import RGCore

/// Entry point of the RGProfileExport feature module (W4-1): fake gifts and chat export.
public enum RGProfileExportModule {
    private static var fakeGiftsDisposable: Disposable?

    /// Declares settings, menu rows, hook handlers and migrations. Called once on the main
    /// thread from `RGFeatures.registerAll()`, before `RGHookRegistry.freeze()`.
    public static func register() {
        assert(Thread.isMainThread)
        RGFakeGiftsSettings.declare()
        RGLocalStars.declare()
        RGChatExportSettings.declare()
        RGFakeGiftsLegacy.registerMigrations()

        // Fake gifts: the profile's list, the gift screen's menu, the store per account.
        RGFakeGiftsHooks.register()
        RGFakeGiftsMenu.register()
        RGProfileExportModule.fakeGiftsDisposable = (RGFakeGiftsSettings.isEnabled.signal
        |> distinctUntilChanged).start(next: { enabled in
            RGFakeGiftsStore.shared.setEnabled(enabled)
        })
        // Local stars: the Stars balance shown on this device (same tab, own section).
        RGLocalStars.register()

        // Chat export: entry points; temporary trees of old jobs are removed off the main thread.
        RGChatExportMenu.register()
        RGChatExportManager.shared.removeStaleJobs()
    }
}
