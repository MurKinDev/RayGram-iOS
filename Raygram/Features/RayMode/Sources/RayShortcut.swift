import Foundation
import SwiftSignalKit
import TelegramCore
import AccountContext
import RGCore
import RGHooks
import RGFeaturesShared

/// «Войти с призраком» on the app icon: offered while ghost mode of the active account is off,
/// gone as soon as it is on. A tap turns ghost mode on exactly as the master switch of the menu
/// does (`RGRaySettings.isEnabled`; everything that follows the setting follows it), and the app
/// opens as usual. On a cold launch the presence starts before the action reaches the account, so
/// "online" is held back from the tap until ghost mode is on.
enum RGRayShortcut {
    static let enterType = "raygram.rayMode.enter"

    static func register() {
        RGAppShortcutHooks.items.register({ context in
            let account = context.account.id.rg
            return combineLatest(RGRaySettings.isEnabled.signal(for: account), RGLocalization.shared.languageCodeSignal)
            |> map { isEnabled, _ -> [RGAppShortcutItem] in
                if isEnabled {
                    return []
                }
                return [RGAppShortcutItem(type: RGRayShortcut.enterType, title: RGAppStrings.RayMode.Shortcut.enter, systemImageName: "eye.slash")]
            }
        })
        RGAppShortcutHooks.willPerform.register({ type in
            if type == RGRayShortcut.enterType {
                RGRayPresence.shared.holdForLaunchShortcut()
            }
        })
        RGAppShortcutHooks.perform.register({ type, context in
            if type != RGRayShortcut.enterType {
                return false
            }
            let account = context.account.id.rg
            if !RGRaySettings.isEnabled.value(for: account) {
                RGRaySettings.isEnabled.set(true, for: account)
            }
            RGRayPresence.shared.releaseLaunchShortcutHold()
            return true
        })
    }
}
