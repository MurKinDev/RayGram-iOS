// Compiled into TelegramUI (filegroup //Raygram/RGHooks:TelegramUIHookSources): call-site helpers
// of `RGAppShortcutHooks` (home-screen quick actions) in AppDelegate.

import Foundation
import UIKit
import SwiftSignalKit
import AccountContext
import RGHooks

/// iOS shows at most four quick actions on the icon.
private let rgQuickActionLimit = 4

/// RAY hook target: AppDelegate's quick actions — the features' items of the active account go first,
/// nearest to the icon; when the total passes four, Telegram's least needed ones make room: «App Icon»,
/// then «New Message». Re-emits whenever a feature's list changes. Without providers: Telegram's items unchanged.
func rgApplicationShortcutItems(_ items: [ApplicationShortcutItem], context: AccountContext) -> Signal<[ApplicationShortcutItem], NoError> {
    if RGAppShortcutHooks.items.isEmpty {
        return .single(items)
    }
    return RGAppShortcutHooks.itemsSignal(context: context)
    |> map { features -> [ApplicationShortcutItem] in
        if features.isEmpty {
            return items
        }
        var result: [ApplicationShortcutItem] = features.map { feature in
            return ApplicationShortcutItem(type: .rgFeature, title: feature.title, subtitle: feature.subtitle, rgFeatureItem: feature)
        }
        var rest = items
        for dropped in [ApplicationShortcutItemType.appIcon, ApplicationShortcutItemType.compose] where result.count + rest.count > rgQuickActionLimit {
            rest.removeAll(where: { $0.type == dropped })
        }
        result.append(contentsOf: rest)
        return Array(result.prefix(rgQuickActionLimit))
    }
}

/// RAY hook target: `AppDelegate.handleShortcutItem` — a feature's quick action. Announced at once (a
/// cold launch has no account yet), performed with the first authorized context and not held behind the
/// passcode lock: the actions only take away what the app reveals (ghost mode). False = Telegram's own.
func rgHandleFeatureShortcutItem(_ shortcutItem: UIApplicationShortcutItem, authorizedContext: Signal<AuthorizedApplicationContext?, NoError>, completionHandler: @escaping (Bool) -> Void) -> Bool {
    let type = shortcutItem.type
    if !RGAppShortcutHooks.isFeatureShortcut(type) {
        return false
    }
    RGAppShortcutHooks.notifyWillPerform(type)
    let _ = (authorizedContext
    |> filter { $0 != nil }
    |> take(1)
    |> timeout(5.0, queue: Queue.mainQueue(), alternate: .single(nil))
    |> deliverOnMainQueue).start(next: { authorized in
        guard let authorized else {
            completionHandler(false)
            return
        }
        completionHandler(RGAppShortcutHooks.performFeatureShortcut(type, context: authorized.context))
    })
    return true
}
