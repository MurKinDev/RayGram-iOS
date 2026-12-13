// The chat list screen's chrome: its container node after layout (search field, folder panel,
// Android-style buttons) and the navigation bar component after layout (gradient, snow, folder
// tabs placement). Here, not in ChatListUI, because ChatListNavigationBar lives in
// ChatListHeaderComponent, below ChatListUI. Row-level points: `RGChatListHooks` (ChatListUI).

import Foundation
import UIKit
import AsyncDisplayKit
import Display
import AccountContext
import RGCore

public struct RGChatListContainerLayout {
    public let context: AccountContext
    /// ChatListControllerNode.
    public let node: ASDisplayNode
    public let layout: ContainerViewLayout
    public let navigationBarHeight: CGFloat
    public let transition: ContainedViewLayoutTransition
    /// Height RayGram's own bottom chrome takes above `layout.intrinsicInsets.bottom` (the
    /// «Папки внизу» strip with its gaps); 0 = none. Floating buttons go above it.
    public let bottomAccessoryHeight: CGFloat
    /// The list itself (the container of the chat list pages), a subview of `node.view`. Decorations
    /// of the list's content belong right above it — under the folder strip, search and the rest.
    public let contentView: UIView?
}

public struct RGChatListNavigationBarLayout {
    /// ChatListNavigationBar.View.
    public let view: UIView
    public let size: CGSize
    public let isAnimated: Bool
}

public enum RGChatListChromeHooks {
    /// Observer after the chat list container's layout (main thread).
    public static let containerDidLayout = RGHookPoint<(RGChatListContainerLayout) -> Void>("chatListChrome.containerDidLayout")

    /// Observer after the chat list navigation bar's layout (main thread, scroll path).
    public static let navigationBarDidLayout = RGHookPoint<(RGChatListNavigationBarLayout) -> Void>("chatListChrome.navigationBarDidLayout")

    /// Policy: `false` turns off "swipe right to record a story" on the chat list.
    public static let storyCameraSwipe = RGHookPoint<(AccountContext) -> Bool?>("chatListChrome.storyCameraSwipe")

    /// Policy: corner radius of the glass under the header's right buttons, given the ids of the
    /// buttons on it and the glass height (the account button's avatar shape). nil = Telegram's
    /// capsule. The first answer wins; it is clamped to half the height.
    public static let rightButtonsCornerRadius = RGHookPoint<([AnyHashable], CGFloat) -> CGFloat?>("chatListChrome.rightButtonsCornerRadius")

    public static func notifyContainerDidLayout(context: AccountContext, node: ASDisplayNode, layout: ContainerViewLayout, navigationBarHeight: CGFloat, transition: ContainedViewLayoutTransition, bottomAccessoryHeight: CGFloat = 0.0, contentView: UIView? = nil) {
        if RGChatListChromeHooks.containerDidLayout.isEmpty {
            return
        }
        let value = RGChatListContainerLayout(context: context, node: node, layout: layout, navigationBarHeight: navigationBarHeight, transition: transition, bottomAccessoryHeight: bottomAccessoryHeight, contentView: contentView)
        for handler in RGChatListChromeHooks.containerDidLayout.handlers {
            handler(value)
        }
    }

    public static func notifyNavigationBarDidLayout(view: UIView, size: CGSize, isAnimated: Bool) {
        if RGChatListChromeHooks.navigationBarDidLayout.isEmpty {
            return
        }
        let value = RGChatListNavigationBarLayout(view: view, size: size, isAnimated: isAnimated)
        for handler in RGChatListChromeHooks.navigationBarDidLayout.handlers {
            handler(value)
        }
    }

    /// Corner radius of the right buttons' glass: Telegram's half height unless a feature answers.
    public static func rightButtonsGlassCornerRadius(buttonIds: [AnyHashable], height: CGFloat) -> CGFloat {
        let upstream = height * 0.5
        for handler in RGChatListChromeHooks.rightButtonsCornerRadius.handlers {
            if let value = handler(buttonIds, height) {
                return max(0.0, min(upstream, value))
            }
        }
        return upstream
    }

    public static func allowsStoryCameraSwipe(context: AccountContext) -> Bool {
        for handler in RGChatListChromeHooks.storyCameraSwipe.handlers {
            if let value = handler(context) {
                return value
            }
        }
        return true
    }
}
