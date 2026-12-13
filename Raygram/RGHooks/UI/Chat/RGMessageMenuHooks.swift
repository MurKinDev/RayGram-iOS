// The message context menu: features add items («Прочитать», «История», «Изменить локально»,
// «Закладка», «Скопировать без защиты»…) and filter Telegram's own (SG-G1). One call site:
// the end of `contextMenuForChatPresentationInterfaceState` (ChatInterfaceStateContextMenus.swift).

import Foundation
import UIKit
import Display
import Postbox
import TelegramCore
import TelegramPresentationData
import AccountContext
import ContextUI
import RGCore

public struct RGMessageMenuContext {
    public let context: AccountContext
    public let chatLocation: ChatLocation
    /// The displayed chat can differ from the message peer after a group migration.
    public let chatPeer: EngineRawPeer?
    /// The long-pressed message group (one message unless it is an album).
    public let messages: [Message]
    /// The pressed item or the whole album, according to the bubble's hit test.
    public let selectedMessages: [Message]
    public let presentationData: PresentationData
    /// The chat forbids copying and forwarding (the chat's own protection, with features applied —
    /// `ChatPresentationInterfaceState.copyProtectionEnabled`); a message's own flag is
    /// `Message.isCopyProtected()`.
    public let isCopyProtectionEnabled: Bool

    public init(context: AccountContext, chatLocation: ChatLocation, messages: [Message], presentationData: PresentationData, isCopyProtectionEnabled: Bool = false, chatPeer: EngineRawPeer? = nil, selectAll: Bool = true) {
        self.context = context
        self.chatLocation = chatLocation
        self.chatPeer = chatPeer
        self.messages = messages
        self.selectedMessages = selectAll ? messages : Array(messages.prefix(1))
        self.presentationData = presentationData
        self.isCopyProtectionEnabled = isCopyProtectionEnabled
    }
}

public struct RGMessageMenuEntry {
    public enum Position {
        /// Before Telegram's first item.
        case top
        /// After Telegram's items, before nothing.
        case bottom
        /// Inside the «RayGram» submenu, next to «JSON» (the builder collects these
        /// into `sgActions` before the submenu is assembled).
        case submenu
    }

    public let position: Position
    public let item: ContextMenuItem

    public init(position: Position, item: ContextMenuItem) {
        self.position = position
        self.item = item
    }
}

public enum RGMessageMenuHooks {
    /// Providers of extra items. Actions dismiss the menu through the action's `f(.default)`.
    public static let items = RGHookPoint<(RGMessageMenuContext) -> [RGMessageMenuEntry]>("messageMenu.items")

    /// Transformer over the final list (hide Telegram's items, reorder).
    public static let filter = RGHookPoint<([ContextMenuItem], RGMessageMenuContext) -> [ContextMenuItem]>("messageMenu.filter")

    public static var isEmpty: Bool {
        return RGMessageMenuHooks.items.isEmpty && RGMessageMenuHooks.filter.isEmpty
    }

    /// The `.submenu` entries from every `items` handler. The menu builder appends these to the
    /// «RayGram» submenu (`sgActions`) before assembling it; `apply` skips them in the main list.
    public static func submenuItems(context: RGMessageMenuContext) -> [ContextMenuItem] {
        var result: [ContextMenuItem] = []
        for handler in RGMessageMenuHooks.items.handlers {
            for entry in handler(context) {
                if case .submenu = entry.position {
                    result.append(entry.item)
                }
            }
        }
        return result
    }

    public static func apply(_ actions: [ContextMenuItem], context: RGMessageMenuContext) -> [ContextMenuItem] {
        var top: [ContextMenuItem] = []
        var bottom: [ContextMenuItem] = []
        for handler in RGMessageMenuHooks.items.handlers {
            for entry in handler(context) {
                switch entry.position {
                case .top:
                    top.append(entry.item)
                case .bottom:
                    bottom.append(entry.item)
                case .submenu:
                    break
                }
            }
        }
        var result = actions
        if !top.isEmpty {
            result = top + [.separator] + result
        }
        if !bottom.isEmpty {
            result = result + [.separator] + bottom
        }
        for handler in RGMessageMenuHooks.filter.handlers {
            result = handler(result, context)
        }
        return result
    }
}
