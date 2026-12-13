import Foundation
import RGCore
import RGFeaturesShared

/// Entry point of RGExtras: the Swiftgram user features RayGram did not have yet (W5-SG), written
/// as RayGram features. Settings and the TelegramCore points are in RGFeaturesShared
/// (`Sources/Extras/`, registered before this module); here — the menu and the app's handlers.
public enum RGExtrasModule {
    /// Declares menu rows and hook handlers. Called once on the main thread from
    /// `RGFeatures.registerAll()`, before `RGHookRegistry.freeze()`.
    public static func register() {
        RGExtrasMenu.register()
        RGExtrasProfileMenu.register()
        RGExtrasSelection.register()
        RGExtrasLinks.register()
        RGExtrasAutolock.register()
        RGExtrasRoutes.register()
        RGSGLegacyMenu.register()
        RGExtrasLegacyBridges.register()
        RGExtrasMigrations.register()
    }
}
