import Foundation
import TelegramCore
import RGCore

/// The part of RGInterface that the extensions (notification service, share) also link: settings with
/// `.extensions`, NSE handlers, attribute declarations. Owner: W2-5.
///
/// Shared by the RayGram menu and the older Pro and Debug controllers.
public enum RGInterfaceShared {
    public static let formattingToolbar = RGSetting<Bool>("interface.inputBar.formattingToolbar", default: false)

    /// Called from `RGFeaturesShared.registerForApp()` and `.registerForExtension()`; check
    /// `RGCore.environment?.process` for what only one of them needs.
    public static func register() {
        if RGCore.environment?.process == .app {
            let _ = RGInterfaceShared.formattingToolbar
        }
    }
}

/// Where a quick action is performed.
public struct RGQuickActionContext {
    public let account: Account
    /// The chat the button was tapped in.
    public let peerId: EnginePeer.Id
    /// The chat screen (`ChatController`), for actions that act on it (scroll, input).
    public weak var chatController: AnyObject?
    /// The chat's `AccountContext` (this module can not name the type: cast with `as? AccountContext`),
    /// for actions that open a screen.
    public let accountContext: AnyObject?

    public init(account: Account, peerId: EnginePeer.Id, chatController: AnyObject?, accountContext: AnyObject? = nil) {
        self.account = account
        self.peerId = peerId
        self.chatController = chatController
        self.accountContext = accountContext
    }

    public var accountID: RGAccountID {
        return self.account.id.rg
    }
}

/// One button of «Кнопки быстрого доступа» in a chat. Registered by the feature that owns the
/// action (ray mode — W2-1, deleted / edited messages — W2-2, translation — W2-3, screenshot
/// protection — W3-4, scroll to top — W2-5). The buttons themselves are drawn by RGInterface.
public struct RGQuickAction {
    public let id: String
    /// Sparse, step 100; the order of the buttons.
    public let order: Int
    /// RGAppStrings accessor, evaluated when shown.
    public let title: () -> String
    /// A template glyph of the app's asset catalog («Chat/Context Menu/…»).
    public let iconName: String
    /// For switch-like actions: whether it is on for the account (the button is highlighted).
    /// Called on every layout of the buttons: answer from a setting read.
    public let isOn: ((RGQuickActionContext) -> Bool)?
    /// Hidden in chats where it makes no sense (nil = always available).
    public let isAvailable: ((RGQuickActionContext) -> Bool)?
    /// Main thread.
    public let perform: (RGQuickActionContext) -> Void

    public init(id: String, order: Int, title: @escaping () -> String, iconName: String, isOn: ((RGQuickActionContext) -> Bool)? = nil, isAvailable: ((RGQuickActionContext) -> Bool)? = nil, perform: @escaping (RGQuickActionContext) -> Void) {
        self.id = id
        self.order = order
        self.title = title
        self.iconName = iconName
        self.isOn = isOn
        self.isAvailable = isAvailable
        self.perform = perform
    }
}

public enum RGQuickActions {
    /// Register from `register()` of the owning module (main thread, before freeze).
    public static let actions = RGHookPoint<RGQuickAction>("quickActions.actions")

    /// The registered actions in their order.
    public static var all: [RGQuickAction] {
        return RGQuickActions.actions.handlers.sorted(by: { lhs, rhs in
            if lhs.order != rhs.order {
                return lhs.order < rhs.order
            }
            return lhs.id < rhs.id
        })
    }
}

/// Ids of the actions the old client had (the migration of its per-button switches uses them).
public enum RGQuickActionIds {
    public static let rayMode = "rayMode"
    public static let deletedMessages = "antiDelete.deleted"
    public static let editedMessages = "antiDelete.edited"
    public static let sendDelay = "sendDelay"
    public static let scrollToTop = "interface.scrollToTop"
    public static let translateBeforeSend = "translation.beforeSend"
    public static let screenshotPrivacy = "security.screenshotPrivacy"
}
