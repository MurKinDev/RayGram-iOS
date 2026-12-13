import Foundation
import RGCore
import RGFeaturesShared

/// The zone's buttons of «Кнопки быстрого доступа» in a chat (W2-5's `RGQuickActions`): ray mode
/// and delayed sending of the account, as switches. The buttons themselves are drawn by RGInterface.
enum RGRayQuickActions {
    static func register() {
        RGQuickActions.actions.register(RGQuickAction(
            id: RGQuickActionIds.rayMode,
            order: 100,
            title: { RGAppStrings.RayMode.Menu.group },
            iconName: "Chat/Context Menu/EyeLocked",
            isOn: { context in
                return RGRaySettings.isEnabled.value(for: context.accountID)
            },
            perform: { context in
                let account = context.accountID
                RGRaySettings.isEnabled.set(!RGRaySettings.isEnabled.value(for: account), for: account)
            }
        ))
        RGQuickActions.actions.register(RGQuickAction(
            id: RGQuickActionIds.sendDelay,
            order: 400,
            title: { RGAppStrings.Menu.Tab.Privacy.sendDelay },
            iconName: "Chat/Context Menu/Schedule",
            isOn: { context in
                return RGRaySettings.sendDelayEnabled.value(for: context.accountID)
            },
            perform: { context in
                let account = context.accountID
                RGRaySettings.sendDelayEnabled.set(!RGRaySettings.sendDelayEnabled.value(for: account), for: account)
            }
        ))
    }
}
