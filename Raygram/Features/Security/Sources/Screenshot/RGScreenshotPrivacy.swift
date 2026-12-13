import Foundation
import UIKit
import AsyncDisplayKit
import Display
import TelegramCore
import AccountContext
import UIKitRuntimeUtils
import RGCore
import RGHooks
import RGFeaturesShared

/// «Скрывать чат на скриншотах»: one setting (`security.screenshotPrivacy`), one point that applies
/// it (`RGChatScreenHooks.hidesChromeFromCapture` → header, input panel, the panels over it,
/// navigation buttons, quick buttons come out empty on screenshots and screen recordings; the
/// messages stay; no send animation). The menu row and the chat's quick button write the same
/// setting — the button no longer flips any master switch. «И список чатов» does the same for the
/// whole chat list screen (rows, header, folder tabs).
enum RGScreenshotPrivacy {
    private static var chatListKey: UInt8 = 0

    static func register() {
        RGChatScreenHooks.hidesChromeFromCapture.register({ _, _ in
            return RGSecuritySettings.screenshotPrivacy.value
        })
        RGQuickActions.actions.register(RGQuickAction(
            id: RGQuickActionIds.screenshotPrivacy,
            order: 700,
            title: { RGAppStrings.Security.Screenshot.quickAction },
            iconName: "Chat/Context Menu/Lock",
            isOn: { _ in
                return RGSecuritySettings.screenshotPrivacy.value
            },
            perform: { context in
                RGSecuritySettings.screenshotPrivacy.set(!RGSecuritySettings.screenshotPrivacy.value)
                // The chat applies it on its next layout: ask for one now.
                (context.chatController as? ViewController)?.requestLayout(transition: .immediate)
            }
        ))
        RGChatListChromeHooks.containerDidLayout.register({ layout in
            let hides = RGSecuritySettings.screenshotPrivacy.value && RGSecuritySettings.screenshotPrivacyChatList.value
            let node = layout.node
            let applied = (objc_getAssociatedObject(node, &RGScreenshotPrivacy.chatListKey) as? NSNumber)?.boolValue ?? false
            if hides == applied {
                return
            }
            objc_setAssociatedObject(node, &RGScreenshotPrivacy.chatListKey, NSNumber(value: hides), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            setLayerDisableScreenshots(node.layer, hides)
        })
    }
}
