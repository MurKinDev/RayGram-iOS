import Foundation
import Darwin
import RGCore

/// Which Liquid Glass the app's glass views are made with (OWN1108, «Стекло: Системное / Telegram»).
///
/// A glass view picks its implementation once, when it is made (`GlassBackgroundView.init`), and the
/// containers that merge glass shapes must agree with the views inside them. So the app keeps the kind
/// it was launched with: a change in the menu applies after a restart (the setting carries
/// `.requiresRestart`). Only the menu's preview makes views of the chosen kind at once, inside
/// `withPreviewKind` (main thread).
public enum RGGlassRuntime {
    /// The system's Liquid Glass exists (iOS 26+). Below it every glass is Telegram's own.
    public static var systemGlassIsAvailable: Bool {
        if #available(iOS 26.0, *) {
            return true
        }
        return false
    }

    /// The kind of this launch: read once, the first time a glass view is made.
    private static let launchUsesTelegramGlass: Bool = {
        return RGGlassRuntime.systemGlassIsAvailable && RGGlassKind(rawValue: RGAppearanceSettings.glassKind.value) == .telegram
    }()

    /// Written and read on the main thread only.
    private static var mainThreadPreviewKind: Bool?

    /// Telegram's own glass instead of the system's for glass views made now. Any thread; the main
    /// thread inside `withPreviewKind` answers the preview's kind.
    public static var usesTelegramGlass: Bool {
        if pthread_main_np() != 0, let preview = RGGlassRuntime.mainThreadPreviewKind {
            return preview
        }
        return RGGlassRuntime.launchUsesTelegramGlass
    }

    /// Runs `body` (main thread, synchronously) with glass views made inside it of the given kind:
    /// the menu's preview shows the chosen glass before the restart.
    public static func withPreviewKind(_ usesTelegramGlass: Bool, _ body: () -> Void) {
        assert(pthread_main_np() != 0)
        let previous = RGGlassRuntime.mainThreadPreviewKind
        RGGlassRuntime.mainThreadPreviewKind = usesTelegramGlass
        body()
        RGGlassRuntime.mainThreadPreviewKind = previous
    }
}
