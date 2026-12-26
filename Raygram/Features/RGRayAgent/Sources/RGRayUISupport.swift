import UIKit
import AccountContext
import TelegramPresentationData

@MainActor
enum RGRayUISupport {
    static func theme(_ context: AccountContext) -> PresentationTheme {
        return context.sharedContext.currentPresentationData.with { $0 }.theme
    }

    static func applyBackground(_ view: UIView, theme: PresentationTheme) {
        view.backgroundColor = theme.list.plainBackgroundColor
    }
}
