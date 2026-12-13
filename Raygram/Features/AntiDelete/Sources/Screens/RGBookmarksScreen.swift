import Foundation
import UIKit
import Display
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramPresentationData
import TelegramStringFormatting
import AccountContext
import LocalizedPeerData
import RGCore
import RGFeaturesShared

/// «Все закладки» (or the bookmarks of one chat): newest first, a tap opens the message, a swipe
/// removes the bookmark. Bookmarks belong to the account (its own Postbox).
func rgMakeBookmarksController(context: AccountContext, peerId: PeerId?) -> ViewController {
    let postbox = context.account.postbox
    weak var weakController: ViewController?

    let _ = RGAntiDeleteOperations.reconcileBookmarks(postbox: postbox, accountId: context.account.id).start()

    let data = RGAntiDeleteIndexStore.bookmarksSignal(postbox: postbox)
    |> mapToSignal { list -> Signal<([RGBookmarkEntry], [EnginePeer.Id: EnginePeer]), NoError> in
        var entries = list.entries
        if let peerId {
            entries = entries.filter { $0.message.peer == peerId.rgKey }
        }
        let ids = Array(Set(entries.map { PeerId(rgKey: $0.message.peer) }))
        return context.engine.data.get(EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Peer.Peer.init)))
        |> map { result -> ([RGBookmarkEntry], [EnginePeer.Id: EnginePeer]) in
            var peers: [EnginePeer.Id: EnginePeer] = [:]
            for (id, peer) in result {
                if let peer {
                    peers[id] = peer
                }
            }
            return (entries, peers)
        }
    }

    let model = combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, data)
    |> map { presentationData, data -> RGADScreenModel in
        let (entries, peers) = data
        var title = RGAppStrings.Bookmarks.All.title
        if let peerId, let peer = peers[peerId] {
            title = peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
        }
        var model = RGADScreenModel(title: .text(title), sections: [])
        if entries.isEmpty {
            model.sections.append(RGADSection(id: "empty", rows: [RGADRow(id: "empty", kind: .footer(RGAppStrings.Bookmarks.All.empty))]))
            return model
        }
        var rows: [RGADRow] = []
        for entry in entries {
            let messageId = MessageId(rgKey: entry.message)
            guard let peer = peers[messageId.peerId] else {
                continue
            }
            let rowId = "bookmark.\(entry.message.stringValue)"
            let date = stringForMediumDate(timestamp: entry.messageDate, strings: presentationData.strings, dateTimeFormat: presentationData.dateTimeFormat)
            rows.append(RGADRow(id: rowId, kind: .peer(peer: peer, text: entry.title, label: date, removeTitle: RGAppStrings.Bookmarks.All.remove)))
            let threadId = entry.threadId
            model.tap[rowId] = {
                if let navigationController = weakController?.navigationController as? NavigationController {
                    rgOpenMessage(context: context, navigationController: navigationController, messageId: messageId, threadId: threadId)
                }
            }
            model.remove[rowId] = {
                RGAntiDeleteMessageMenu.setBookmark(context: context, messageId: messageId, title: nil)
            }
        }
        rows.append(RGADRow(id: "footer", kind: .footer(RGAppStrings.Bookmarks.All.footer)))
        model.sections.append(RGADSection(id: "bookmarks", rows: rows))
        return model
    }

    let controller = rgMakeADListController(context: context, model: model)
    weakController = controller
    return controller
}
