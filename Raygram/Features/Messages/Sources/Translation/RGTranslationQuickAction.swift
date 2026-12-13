import Foundation
import RGCore
import RGFeaturesShared

/// The zone's button of «Кнопки быстрого доступа» in a chat (W2-5's `RGQuickActions`):
/// «Переводить перед отправкой» as a switch.
enum RGTranslationQuickAction {
    static func register() {
        RGQuickActions.actions.register(RGQuickAction(
            id: RGQuickActionIds.translateBeforeSend,
            order: 600,
            title: { RGAppStrings.Translation.Menu.beforeSending },
            iconName: "Chat/Context Menu/Translate",
            isOn: { _ in
                return RGMessagesSettings.translateBeforeSending.value
            },
            perform: { _ in
                RGMessagesSettings.translateBeforeSending.set(!RGMessagesSettings.translateBeforeSending.value)
            }
        ))
    }
}
