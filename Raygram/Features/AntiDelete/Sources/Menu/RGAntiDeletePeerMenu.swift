import Foundation
import UIKit
import Display
import AppBundle
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramPresentationData
import AccountContext
import ContextUI
import ChatListUI
import RGCore
import RGHooks
import RGFeaturesShared

/// The profile's «…» menu (`RGPeerInfoHooks.menuItems`): «Удалённые сообщения», «Изменённые
/// сообщения», «Закладки», and excluding this chat from anti-delete. The counts come from the
/// account's summaries in memory, the namespace from the index (secret chats included).
enum RGAntiDeletePeerMenu {
    private static func icon(_ name: String) -> (PresentationTheme) -> UIImage? {
        return { theme in
            return generateTintedImage(image: UIImage(bundleImageName: name), color: theme.contextMenu.primaryColor)
        }
    }

    static func items(_ peerInfo: RGPeerInfoContext) -> [ContextMenuItem] {
        if peerInfo.isSettings {
            return []
        }
        let context = peerInfo.context
        let chatPeerId = (peerInfo.chatPeer ?? peerInfo.peer).id
        let accountId = context.account.id
        var result: [ContextMenuItem] = []

        let push: (ViewController) -> Void = { [weak controller = peerInfo.controller] screen in
            if let navigationController = controller?.navigationController as? NavigationController {
                navigationController.pushViewController(screen)
            } else {
                RGAntiDeleteMessageMenu.rootNavigationController(context)?.pushViewController(screen)
            }
        }

        let deletedCount = RGAntiDeleteAccounts.shared.count(account: accountId, kind: .deleted, peerId: chatPeerId)
        if deletedCount > 0 {
            result.append(.action(ContextMenuActionItem(text: RGAppStrings.AntiDelete.PeerMenu.deleted(count: deletedCount), icon: RGAntiDeletePeerMenu.icon("Chat/Context Menu/Delete"), action: { _, f in
                f(.dismissWithoutContent)
                push(rgMakeAntiDeleteChatHistoryController(context: context, kind: .deleted, peerId: chatPeerId))
            })))
        }
        let editedCount = RGAntiDeleteAccounts.shared.count(account: accountId, kind: .edited, peerId: chatPeerId)
        if editedCount > 0 {
            result.append(.action(ContextMenuActionItem(text: RGAppStrings.AntiDelete.PeerMenu.edited(count: editedCount), icon: RGAntiDeletePeerMenu.icon("Chat/Context Menu/Edit"), action: { _, f in
                f(.dismissWithoutContent)
                push(rgMakeAntiDeleteChatHistoryController(context: context, kind: .edited, peerId: chatPeerId))
            })))
        }
        if RGBookmarkSettings.enabled.value && RGAntiDeleteAccounts.shared.hasBookmarks(account: accountId, peerId: chatPeerId) {
            result.append(.action(ContextMenuActionItem(text: RGAppStrings.Bookmarks.PeerMenu.title, icon: RGAntiDeletePeerMenu.icon("Chat/Context Menu/ReadingList"), action: { _, f in
                f(.dismissWithoutContent)
                push(rgMakeBookmarksController(context: context, peerId: chatPeerId))
            })))
        }

        let capturing = RGAntiDeleteSettings.enabled.value || RGAntiDeleteSettings.keepOwn.value || RGAntiDeleteSettings.keepSelfDestructing.value || RGAntiDeleteSettings.editHistory.value
        if capturing && chatPeerId != context.account.peerId {
            let key = chatPeerId.rgKey
            let excluded = RGAntiDeleteSettings.excludedPeers.value(for: accountId.rg).contains(key)
            result.append(.action(ContextMenuActionItem(text: excluded ? RGAppStrings.AntiDelete.PeerMenu.include : RGAppStrings.AntiDelete.PeerMenu.exclude, icon: RGAntiDeletePeerMenu.icon("Chat/Context Menu/Ban"), action: { _, f in
                f(.dismissWithoutContent)
                var peers = RGAntiDeleteSettings.excludedPeers.value(for: accountId.rg)
                if peers.contains(key) {
                    peers.remove(key)
                } else {
                    peers.insert(key)
                }
                RGAntiDeleteSettings.excludedPeers.set(peers, for: accountId.rg)
            })))
        }
        return result
    }
}

/// `RGChatListHooks.previewText`: the row shows the local edit of the last message, like the bubble.
enum RGAntiDeleteChatList {
    static func previewText(_ row: RGChatListRowContext) -> NSAttributedString? {
        guard let message = row.messages.first?._asMessage() else {
            return nil
        }
        var localEdit: RGLocalEditMessageAttribute?
        for attribute in message.attributes {
            if let attribute = attribute as? RGLocalEditMessageAttribute, attribute.isActive {
                localEdit = attribute
            }
        }
        guard let localEdit else {
            return nil
        }
        let presentationData = row.context.sharedContext.currentPresentationData.with { $0 }
        let font = Font.regular(floor(presentationData.listsFontSize.itemListBaseFontSize * 15.0 / 17.0))
        return NSAttributedString(string: localEdit.text.replacingOccurrences(of: "\n", with: " "), font: font, textColor: row.theme.chatList.messageTextColor)
    }
}
