import Foundation
import SwiftSignalKit
import RGAppearanceSettings

/// Entry point of the RGAppearance feature module (owner W2-4): appearance of messages, theme and
/// backgrounds, the profile's info rows and header.
///
/// One snapshot (`RGAppearanceSnapshot`) carries everything that changes the theme or the layout of
/// messages; it rebuilds the theme once per change (RGThemeHooks.invalidate). Decorations that need
/// no relayout (animated backgrounds, snowfall, screen-edge bands) follow their own settings' signals.
public enum RGAppearanceModule {
    /// Declares settings, menu rows, hook handlers and migrations. Called once on the main
    /// thread from `RGFeatures.registerAll()`, before `RGHookRegistry.freeze()`.
    public static func register() {
        assert(Thread.isMainThread)
        RGAppearanceSettings.declare()
        RGAppearanceMigration.register()
        RGAppearanceLegacyBridges.register()

        RGFonts.register()
        RGCustomFonts.registerProvider()
        RGAppearanceTheme.register()
        RGAmoledKeyboard.register()
        RGChatMessages.register()
        RGChatDecor.register()
        RGChatListDecor.register()
        RGProfileDecor.register()
        RGAppearancePendingPoints.register()

        RGAppearanceMenu.register()
    }
}
