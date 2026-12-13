// Home-screen quick actions of the app icon: features add their own items to Telegram's (Search,
// New Message, Saved Messages, Switch Account / App Icon) and handle their taps.
// Call sites: `AppDelegate` (the `quickActionsDisposable` signal and `handleShortcutItem`).

import Foundation
import SwiftSignalKit
import AccountContext
import RGCore

/// One quick action of a feature. `type` is the `UIApplicationShortcutItem.type` it comes back with:
/// "raygram.<feature>.<action>", never one of Telegram's raw values.
public struct RGAppShortcutItem: Equatable {
    public let type: String
    public let title: String
    public let subtitle: String?
    /// SF Symbol of the icon.
    public let systemImageName: String

    public init(type: String, title: String, subtitle: String? = nil, systemImageName: String) {
        self.type = type
        self.title = title
        self.subtitle = subtitle
        self.systemImageName = systemImageName
    }
}

public enum RGAppShortcutHooks {
    /// Providers: the feature's quick actions for the active account. The signal re-emits whenever they
    /// change (the list of the icon is rebuilt each time). Items come first on the icon's menu.
    public static let items = RGHookPoint<(AccountContext) -> Signal<[RGAppShortcutItem], NoError>>("appShortcuts.items")

    /// Observers: a quick action of type `type` was tapped. Called at once, before any account context
    /// exists on a cold launch (main thread) — the place to hold back what must not happen before
    /// `perform` (e.g. going online before ghost mode is on).
    public static let willPerform = RGHookPoint<(String) -> Void>("appShortcuts.willPerform")

    /// Policy: perform a feature's quick action for the active account; `true` = handled. Main thread,
    /// once the authorized context exists; not delayed by the passcode lock.
    public static let perform = RGHookPoint<(String, AccountContext) -> Bool>("appShortcuts.perform")

    /// The features' items of an account; `[]` without providers.
    public static func itemsSignal(context: AccountContext) -> Signal<[RGAppShortcutItem], NoError> {
        if RGAppShortcutHooks.items.isEmpty {
            return .single([])
        }
        return combineLatest(RGAppShortcutHooks.items.handlers.map { $0(context) })
        |> map { lists -> [RGAppShortcutItem] in
            return lists.flatMap { $0 }
        }
    }

    /// True when `type` is a feature's quick action (not one of Telegram's).
    public static func isFeatureShortcut(_ type: String) -> Bool {
        return type.hasPrefix("raygram.")
    }

    public static func notifyWillPerform(_ type: String) {
        for handler in RGAppShortcutHooks.willPerform.handlers {
            handler(type)
        }
    }

    public static func performFeatureShortcut(_ type: String, context: AccountContext) -> Bool {
        for handler in RGAppShortcutHooks.perform.handlers {
            if handler(type, context) {
                return true
            }
        }
        return false
    }
}
