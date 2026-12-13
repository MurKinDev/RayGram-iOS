import Foundation
import Display
import AccountContext
import RGCore
import RGFeaturesShared

/// The zone's buttons of «Кнопки быстрого доступа» in a chat (W2-5's `RGQuickActions`): the deleted
/// and the edited messages of this chat, the same screens as the profile's «…» menu opens.
enum RGAntiDeleteQuickActions {
    static func register() {
        RGQuickActions.actions.register(RGQuickAction(
            id: RGQuickActionIds.deletedMessages,
            order: 200,
            title: { RGAppStrings.AntiDelete.QuickActions.deleted },
            iconName: "Chat/Context Menu/Delete",
            perform: { context in
                RGAntiDeleteQuickActions.open(.deleted, context: context)
            }
        ))
        RGQuickActions.actions.register(RGQuickAction(
            id: RGQuickActionIds.editedMessages,
            order: 300,
            title: { RGAppStrings.AntiDelete.QuickActions.edited },
            iconName: "Chat/Context Menu/Edit",
            perform: { context in
                RGAntiDeleteQuickActions.open(.edited, context: context)
            }
        ))
    }

    private static func open(_ kind: RGAntiDeleteLogKind, context: RGQuickActionContext) {
        guard let accountContext = context.accountContext as? AccountContext else {
            return
        }
        let screen = rgMakeAntiDeleteChatHistoryController(context: accountContext, kind: kind, peerId: context.peerId)
        if let navigationController = (context.chatController as? ViewController)?.navigationController as? NavigationController {
            navigationController.pushViewController(screen)
        } else {
            RGAntiDeleteMessageMenu.rootNavigationController(accountContext)?.pushViewController(screen)
        }
    }
}
