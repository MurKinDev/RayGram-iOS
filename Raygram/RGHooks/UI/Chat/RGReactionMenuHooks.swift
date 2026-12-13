// The menu of a long press on a reaction under a message (who reacted, the emoji pack): features add
// their actions («Добавить в мой набор» of «Набор реакций»). One call site: the end of
// `ChatControllerImpl.openMessageReactionContextMenu` (ChatControllerOpenMessageReactionContextMenu.swift),
// through `rgAppendReactionMenuActions` (RGHooks/TelegramUI).

import Foundation
import TelegramCore
import AccountContext
import RGCore

public struct RGReactionMenuAction {
    public let title: String
    /// Bundle image of the icon ("Chat/Context Menu/…").
    public let iconName: String
    /// Runs after the menu is dismissed.
    public let perform: () -> Void

    public init(title: String, iconName: String, perform: @escaping () -> Void) {
        self.title = title
        self.iconName = iconName
        self.perform = perform
    }
}

public enum RGReactionMenuHooks {
    /// Providers (all, in order): actions for the long-pressed reaction of a message. Main thread.
    public static let actions = RGHookPoint<(AccountContext, MessageReaction.Reaction) -> [RGReactionMenuAction]>("reactionMenu.actions")

    public static func collect(context: AccountContext, reaction: MessageReaction.Reaction) -> [RGReactionMenuAction] {
        var result: [RGReactionMenuAction] = []
        for handler in RGReactionMenuHooks.actions.handlers {
            result.append(contentsOf: handler(context, reaction))
        }
        return result
    }
}
