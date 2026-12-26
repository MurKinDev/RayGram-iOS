import UIKit
import AccountContext
import TelegramCore
import Postbox
import SwiftSignalKit
import NavigationBarComponent
import ChatListUI
import RGCore

enum RGRayChatListButton {
    static func register() {
        RGChatListHooks.headerAssistantVisible.register({ context in
            let account = context.account.id.rg
            return combineLatest(RGRaySettings.isEnabled.signal(for: account), RGRaySettings.showInChats.signal(for: account))
            |> map { enabled, visible in enabled && visible }
            |> distinctUntilChanged
        }, order: 100)

        RGChatListHooks.headerRightButtons.register({ buttons, header in
            let context = header.context
            let account = context.account.id.rg
            guard case .chatList(.root) = header.location,
                  RGRaySettings.isEnabled.value(for: account), RGRaySettings.showInChats.value(for: account),
                  let compose = buttons.firstIndex(where: { $0.id == AnyHashable("compose") }),
                  let icon = UIImage(systemName: "sparkles", withConfiguration: UIImage.SymbolConfiguration(pointSize: 21, weight: .medium))?.withRenderingMode(.alwaysTemplate)
            else { return buttons }
            let button = NavigationBarComponent.Button(
                id: "ray.assistant", content: .image(icon),
                overflow: .init(title: RGAppStrings.Ray.title, iconName: nil, priority: 1, image: icon),
                requiresOwnSection: true,
                action: { [weak context] _ in
                    MainActor.assumeIsolated {
                        guard let context, RGRaySettings.showInChats.value(for: account) else { return }
                        RGRayPanelController.present(context: context, scope: .global)
                    }
                }, accessibilityLabel: RGAppStrings.Ray.Entry.chatListA11y)
            var result = buttons
            if let index = buttons.firstIndex(where: { $0.id == AnyHashable("story") }) {
                result[index] = button
            } else {
                result.insert(button, at: compose + 1)
            }
            return result
        }, order: 100)
    }
}
