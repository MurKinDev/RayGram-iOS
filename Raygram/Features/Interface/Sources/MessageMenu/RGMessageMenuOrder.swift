import Foundation
import UIKit
import Display
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramPresentationData
import AccountContext
import ContextUI
import RGCore
import RGHooks
import RGSettingsMenu
import RGFeaturesShared

/// «Пункты меню» of the message menu (OWN1108-B item 12): every item of the long-press menu of a message
/// — Telegram's and RayGram's — in a list ordered by its grip ≡, with show / hide for the ones that can
/// be hidden. The screen lives here because this zone owns the reorderable list; the hiding itself stays
/// RGMessages' filter (`RGMessageMenuCustomization`), this file only orders.
///
/// Items are told apart by stable ids («tg.reply», «gg.saveToCloud»…), never by stored text: a menu item
/// carries no id, so its id is found by the text it is built with, in the current language, at the moment
/// the menu is built. An item no id is known for (Telegram's rare ones, counters like «История (3)») keeps
/// its own relative order next to the ordered block.
struct RGMessageMenuCatalogItem {
    let id: String
    /// The row's title on the screen.
    let title: (PresentationStrings) -> String
    /// Every text the item can have in a menu of these messages.
    let texts: (PresentationStrings, [Message]) -> [String]
    /// The switch that hides the item (with «Своё меню сообщения» on); nil = it can only be moved.
    let visibility: RGSetting<Bool>?

    init(id: String, title: @escaping (PresentationStrings) -> String, texts: ((PresentationStrings, [Message]) -> [String])? = nil, visibility: RGSetting<Bool>? = nil) {
        self.id = id
        self.title = title
        if let texts {
            self.texts = texts
        } else {
            self.texts = { strings, _ in
                return [title(strings)]
            }
        }
        self.visibility = visibility
    }
}

enum RGMessageMenuOrder {
    /// Telegram's order, RayGram's items where they appear by default (top ones first, bottom ones last).
    static let catalog: [RGMessageMenuCatalogItem] = [
        RGMessageMenuCatalogItem(id: "rg.read", title: { _ in RGAppStrings.RayMode.Action.read }),
        RGMessageMenuCatalogItem(id: "rg.markOpened", title: { _ in RGAppStrings.Restrictions.KeptMedia.markOpened }),
        RGMessageMenuCatalogItem(id: "tg.reply", title: { _ in RGAppStrings.MessageMenu.Menu.reply }, texts: { strings, _ in
            return [strings.Conversation_ContextMenuReply]
        }, visibility: RGMessagesSettings.menuShowReply),
        RGMessageMenuCatalogItem(id: "tg.copy", title: { $0.Conversation_ContextMenuCopy }),
        RGMessageMenuCatalogItem(id: "tg.translate", title: { $0.Conversation_ContextMenuTranslate }),
        RGMessageMenuCatalogItem(id: "tg.speak", title: { $0.Conversation_ContextMenuSpeak }),
        RGMessageMenuCatalogItem(id: "tg.saveMedia", title: { _ in RGAppStrings.MessageMenu.Menu.saveMedia }, texts: { strings, _ in
            return [strings.Gallery_SaveImage, strings.Gallery_SaveVideo]
        }, visibility: RGMessagesSettings.menuShowSaveMedia),
        RGMessageMenuCatalogItem(id: "tg.saveToFiles", title: { $0.Conversation_SaveToFiles }),
        RGMessageMenuCatalogItem(id: "tg.replies", title: { _ in RGAppStrings.MessageMenu.Menu.replies }, texts: { strings, messages in
            var result = [strings.Conversation_ContextViewThread]
            for message in messages {
                for attribute in message.attributes {
                    if let attribute = attribute as? ReplyThreadMessageAttribute, attribute.count > 0 {
                        result.append(strings.Conversation_ContextViewReplies(attribute.count))
                    }
                }
            }
            return result
        }, visibility: RGMessagesSettings.menuShowReplies),
        RGMessageMenuCatalogItem(id: "tg.edit", title: { $0.Conversation_MessageDialogEdit }),
        RGMessageMenuCatalogItem(id: "tg.pin", title: { _ in RGAppStrings.MessageMenu.Menu.pin }, texts: { strings, _ in
            return [strings.Conversation_Pin, strings.Conversation_Unpin]
        }, visibility: RGMessagesSettings.menuShowPin),
        RGMessageMenuCatalogItem(id: "tg.copyLink", title: { $0.Conversation_ContextMenuCopyLink }),
        RGMessageMenuCatalogItem(id: "tg.saveGif", title: { $0.Conversation_SaveGif }),
        RGMessageMenuCatalogItem(id: "tg.forward", title: { $0.Conversation_ContextMenuForward }),
        RGMessageMenuCatalogItem(id: "tg.report", title: { _ in RGAppStrings.MessageMenu.Menu.report }, texts: { strings, _ in
            return [strings.Conversation_ContextMenuReport]
        }, visibility: RGMessagesSettings.menuShowReport),
        RGMessageMenuCatalogItem(id: "tg.stats", title: { $0.Conversation_ContextViewStats }),
        RGMessageMenuCatalogItem(id: "tg.delete", title: { $0.Conversation_ContextMenuDelete }),
        RGMessageMenuCatalogItem(id: "tg.select", title: { $0.Conversation_ContextMenuSelect }, texts: { strings, messages in
            return [strings.Conversation_ContextMenuSelect, strings.Conversation_ContextMenuSelectAll(Int32(messages.count))]
        }),
        RGMessageMenuCatalogItem(id: "rg.localEdit", title: { _ in RGAppStrings.AntiDelete.MessageMenu.localEdit }, texts: { _, _ in
            return [RGAppStrings.AntiDelete.MessageMenu.localEdit, RGAppStrings.AntiDelete.MessageMenu.resetLocalEdit]
        }),
        RGMessageMenuCatalogItem(id: "rg.bookmark", title: { _ in RGAppStrings.Bookmarks.MessageMenu.add }, texts: { _, _ in
            return [RGAppStrings.Bookmarks.MessageMenu.add, RGAppStrings.Bookmarks.MessageMenu.remove]
        }),
        RGMessageMenuCatalogItem(id: "rg.deleteForMe", title: { _ in RGAppStrings.AntiDelete.MessageMenu.deleteForMe }),
        RGMessageMenuCatalogItem(id: "rg.saveToCloud", title: { _ in RGAppStrings.MessageMenu.Menu.saveToCloud }, visibility: RGMessagesSettings.menuSaveToCloud),
        RGMessageMenuCatalogItem(id: "rg.forwardWithoutAuthor", title: { _ in RGAppStrings.MessageMenu.Menu.forwardWithoutAuthor }, visibility: RGMessagesSettings.menuForwardWithoutAuthor),
        RGMessageMenuCatalogItem(id: "rg.restrict", title: { _ in RGAppStrings.MessageMenu.Menu.restrict }, visibility: RGMessagesSettings.menuShowRestrict)
    ]

    static func item(_ id: String) -> RGMessageMenuCatalogItem? {
        return RGMessageMenuOrder.catalog.first(where: { $0.id == id })
    }

    /// The stored order with the ids it does not know yet (new items of a later version) where the
    /// catalog has them: after the known item that precedes them there.
    static func effectiveOrder(_ stored: [String]) -> [String] {
        let known = Set(RGMessageMenuOrder.catalog.map { $0.id })
        var result: [String] = []
        for id in stored where known.contains(id) && !result.contains(id) {
            result.append(id)
        }
        var previous: String?
        for item in RGMessageMenuOrder.catalog {
            if !result.contains(item.id) {
                if let previous, let index = result.firstIndex(of: previous) {
                    result.insert(item.id, at: index + 1)
                } else {
                    result.insert(item.id, at: 0)
                }
            }
            previous = item.id
        }
        return result
    }

    static func register() {
        // After the hiding (RGMessages, order 300) and every feature's items.
        RGMessageMenuHooks.filter.register({ items, context in
            return RGMessageMenuOrder.apply(items, context: context)
        }, order: 400)

        RGMenuRegistry.register(RGMenuRow(id: "messageMenu.items", section: RGMenuSectionID.main(of: .messagesMenuGestures), order: 150, title: { RGAppStrings.MessageMenu.Menu.items }, subtitle: { RGAppStrings.MessageMenu.Menu.itemsInfo }, kind: .action({ menu in
            menu.push(RGMessageMenuOrder.makeScreen(context: menu.context))
        }), isVisible: { _ in RGMessagesSettings.customMessageMenu.value }, label: { _ in
            return RGMessageMenuOrder.isChanged ? RGAppStrings.Interface.Menu.changedLabel : nil
        }))
    }

    static var isChanged: Bool {
        if !RGMessagesSettings.menuOrder.isDefault {
            return true
        }
        return RGMessageMenuOrder.catalog.contains(where: { item in
            return !(item.visibility?.isDefault ?? true)
        })
    }

    // MARK: The menu

    /// The menu with its known items in the user's order, as one block where the first of them stood:
    /// what comes before it (Telegram's read-receipt header, an item no id is known for) stays before it,
    /// unknown items after it follow the block in their own order, past one separator. No stored order or
    /// the custom menu off = the menu as it is.
    static func apply(_ items: [ContextMenuItem], context: RGMessageMenuContext) -> [ContextMenuItem] {
        guard RGMessagesSettings.customMessageMenu.value else {
            return items
        }
        let stored = RGMessagesSettings.menuOrder.value
        if stored.isEmpty {
            return items
        }
        var rank: [String: Int] = [:]
        for (index, id) in RGMessageMenuOrder.effectiveOrder(stored).enumerated() {
            rank[id] = index
        }
        let strings = context.presentationData.strings
        var idByText: [String: String] = [:]
        for item in RGMessageMenuOrder.catalog {
            for text in item.texts(strings, context.messages) where idByText[text] == nil {
                idByText[text] = item.id
            }
        }
        var ids: [String?] = []
        for item in items {
            guard case let .action(action) = item else {
                ids.append(nil)
                continue
            }
            // RayGram's own items carry their id; Telegram's are known by their text.
            if let ownId = action.id?.base as? String, rank[ownId] != nil {
                ids.append(ownId)
            } else {
                ids.append(idByText[action.text])
            }
        }
        let slots = ids.indices.filter { ids[$0] != nil }
        guard slots.count >= 2, let firstSlot = slots.first else {
            return items
        }
        let ordered = slots.sorted(by: { lhs, rhs in
            let lhsRank = rank[ids[lhs] ?? ""] ?? Int.max
            let rhsRank = rank[ids[rhs] ?? ""] ?? Int.max
            if lhsRank != rhsRank {
                return lhsRank < rhsRank
            }
            return lhs < rhs
        })
        var assembled: [ContextMenuItem] = Array(items[..<firstSlot])
        assembled.append(contentsOf: ordered.map { items[$0] })
        assembled.append(.separator)
        for index in items.indices where index > firstSlot && ids[index] == nil {
            assembled.append(items[index])
        }
        var result: [ContextMenuItem] = []
        for item in assembled {
            if case .separator = item {
                if result.isEmpty {
                    continue
                }
                if case .separator? = result.last {
                    continue
                }
            }
            result.append(item)
        }
        while case .separator? = result.last {
            result.removeLast()
        }
        return result
    }

    // MARK: The screen

    static func makeScreen(context: AccountContext) -> ViewController {
        weak var controllerRef: ViewController?
        let actions = RGListActions(select: { id in
            if id == "reset" {
                rgConfirmDestructive(context: context, from: controllerRef, title: RGAppStrings.Interface.Common.resetTitle, text: RGAppStrings.MessageMenu.Items.resetText, confirm: RGAppStrings.Interface.Common.reset, action: {
                    RGMessagesSettings.menuOrder.reset()
                    for item in RGMessageMenuOrder.catalog {
                        item.visibility?.reset()
                    }
                })
                return
            }
            guard let item = RGMessageMenuOrder.item(id), let visibility = item.visibility else {
                return
            }
            let strings = context.sharedContext.currentPresentationData.with { $0 }.strings
            let isShown = visibility.value
            var buttons: [(title: String, isDestructive: Bool, action: () -> Void)] = []
            buttons.append((isShown ? RGAppStrings.Interface.Common.hide : RGAppStrings.Interface.Common.show, isShown, {
                visibility.set(!isShown)
            }))
            rgPresentActionSheet(context: context, from: controllerRef, title: item.title(strings), buttons: buttons)
        }, reorder: { ids in
            RGMessagesSettings.menuOrder.set(ids)
        })
        let controller = rgMakeInterfaceList(context: context, title: { RGAppStrings.MessageMenu.Menu.items }, sections: { presentationData in
            var rows: [RGListRow] = [.header(RGAppStrings.MessageMenu.Items.header)]
            for id in RGMessageMenuOrder.effectiveOrder(RGMessagesSettings.menuOrder.value) {
                guard let item = RGMessageMenuOrder.item(id) else {
                    continue
                }
                let isHidden = item.visibility.map { !$0.value } ?? false
                rows.append(.reorderable(id: id, title: item.title(presentationData.strings), label: isHidden ? RGAppStrings.Interface.Common.hiddenLabel : ""))
            }
            rows.append(.footer(RGAppStrings.MessageMenu.Items.footer))
            var sections = [RGListSection(rows)]
            if RGMessageMenuOrder.isChanged {
                sections.append(RGListSection([.action(id: "reset", title: RGAppStrings.Interface.Common.reset, isDestructive: true)]))
            }
            return sections
        }, actions: actions)
        controllerRef = controller
        return controller
    }
}
