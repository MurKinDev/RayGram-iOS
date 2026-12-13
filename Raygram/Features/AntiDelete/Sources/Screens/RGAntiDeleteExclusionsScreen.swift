import Foundation
import UIKit
import Display
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramPresentationData
import AccountContext
import ChatListUI
import LocalizedPeerData
import RGCore
import RGFeaturesShared

// «Исключения»: kinds of chats (groups, bots, channels), chats picked by hand, folders of THIS
// account. Folder membership is computed by the app (category folders included) and kept in an
// account setting the notification service reads too; it follows folder changes while the
// account runs and is refreshed when the app comes back.

enum RGAntiDeleteFolderSync {
    private static var started: [AccountRecordId: Disposable] = [:]
    private static var activeAccountsDisposable: Disposable?

    /// Recomputes the chats of the excluded folders of one account.
    static func sync(context: AccountContext) -> Signal<Never, NoError> {
        let account = context.account.id.rg
        let folderIds = RGAntiDeleteSettings.excludedFolders.value(for: account)
        if folderIds.isEmpty {
            return Signal { subscriber in
                if !RGAntiDeleteSettings.excludedFolderPeers.value(for: account).isEmpty {
                    RGAntiDeleteSettings.excludedFolderPeers.set([], for: account)
                }
                subscriber.putCompletion()
                return EmptyDisposable
            }
        }
        let accountPeerId = context.account.peerId
        let postbox = context.account.postbox
        return context.engine.peers.currentChatListFilters()
        |> take(1)
        |> mapToSignal { filters -> Signal<Set<RGPeerKey>, NoError> in
            var selected: [ChatListFilterData] = []
            for filter in filters {
                if case let .filter(id, _, _, data) = filter, folderIds.contains(id) {
                    selected.append(data)
                }
            }
            return postbox.transaction { transaction -> Set<RGPeerKey> in
                var result = Set<RGPeerKey>()
                for var data in selected {
                    // Membership must not change on every read or mute.
                    data.excludeRead = false
                    data.excludeMuted = false
                    let predicate = chatListFilterPredicate(filter: data, accountPeerId: accountPeerId)
                    for peer in transaction.getChatListPeers(groupId: .root, filterPredicate: predicate, additionalFilter: nil) {
                        result.insert(peer.id.rgKey)
                    }
                    if !data.excludeArchived {
                        for peer in transaction.getChatListPeers(groupId: Namespaces.PeerGroup.archive, filterPredicate: predicate, additionalFilter: nil) {
                            result.insert(peer.id.rgKey)
                        }
                    }
                    for peerId in data.includePeers.peers + data.includePeers.pinnedPeers {
                        result.insert(peerId.rgKey)
                    }
                }
                return result
            }
        }
        |> deliverOn(RGAntiDeleteAccounts.shared.queue)
        |> map { peers -> Void in
            if RGAntiDeleteSettings.excludedFolderPeers.value(for: account) != peers {
                RGAntiDeleteSettings.excludedFolderPeers.set(peers, for: account)
            }
            return Void()
        }
        |> ignoreValues
    }

    /// Follows the folders and the excluded-folder setting of every running account (main thread).
    static func start(sharedContext: SharedAccountContext) {
        if RGAntiDeleteFolderSync.activeAccountsDisposable != nil {
            return
        }
        RGAntiDeleteFolderSync.activeAccountsDisposable = (sharedContext.activeAccountContexts
        |> deliverOnMainQueue).start(next: { accounts in
            var alive = Set<AccountRecordId>()
            for (id, context, _) in accounts.accounts {
                alive.insert(id)
                if RGAntiDeleteFolderSync.started[id] != nil {
                    continue
                }
                let trigger = combineLatest(context.engine.peers.updatedChatListFilters(), RGAntiDeleteSettings.excludedFolders.signal(for: id.rg))
                // A burst of folder updates becomes one recomputation (the previous wait is dropped).
                RGAntiDeleteFolderSync.started[id] = (trigger
                |> mapToSignal { _ -> Signal<Never, NoError> in
                    return Signal<Void, NoError>.single(Void())
                    |> delay(1.0, queue: RGAntiDeleteAccounts.shared.queue)
                    |> mapToSignal { _ -> Signal<Never, NoError> in
                        return RGAntiDeleteFolderSync.sync(context: context)
                    }
                }).start()
            }
            for (id, disposable) in RGAntiDeleteFolderSync.started where !alive.contains(id) {
                disposable.dispose()
                RGAntiDeleteFolderSync.started.removeValue(forKey: id)
            }
        })
    }

    /// Foreground refresh: chats move between category folders without a folder change.
    static func refreshAll(sharedContext: SharedAccountContext) -> Signal<Never, NoError> {
        return sharedContext.activeAccountContexts
        |> take(1)
        |> mapToSignal { accounts -> Signal<Never, NoError> in
            var signal: Signal<Never, NoError> = .complete()
            for (_, context, _) in accounts.accounts {
                signal = signal |> then(RGAntiDeleteFolderSync.sync(context: context))
            }
            return signal
        }
    }
}

func rgMakeAntiDeleteExclusionsController(context: AccountContext) -> ViewController {
    let account = context.account.id.rg
    weak var weakController: ViewController?

    let peers = RGAntiDeleteSettings.excludedPeers.signal(for: account)
    |> mapToSignal { keys -> Signal<[EnginePeer], NoError> in
        let ids = keys.sorted().map { PeerId(rgKey: $0) }
        return context.engine.data.get(EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Peer.Peer.init)))
        |> map { result -> [EnginePeer] in
            return ids.compactMap { id in
                return result[id] ?? nil
            }
        }
    }

    // A folder hidden from the app (a locked secret folder) is not listed; an exclusion already set
    // on it stays in force (the folder sync reads every folder).
    let model = combineLatest(queue: .mainQueue(), RGSettingsStore.shared.revision, peers, rgChatListFolders(context.engine.peers.updatedChatListFilters(), context: context))
    |> map { _, peers, filters -> RGADScreenModel in
        var model = RGADScreenModel(title: .text(RGAppStrings.AntiDelete.Exclusions.title), sections: [])

        let kinds: [(id: String, title: String, setting: RGSetting<Bool>)] = [
            ("groups", RGAppStrings.AntiDelete.Exclusions.groups, RGAntiDeleteSettings.excludeGroups),
            ("bots", RGAppStrings.AntiDelete.Exclusions.bots, RGAntiDeleteSettings.excludeBots),
            ("channels", RGAppStrings.AntiDelete.Exclusions.channels, RGAntiDeleteSettings.excludeChannels)
        ]
        var kindRows: [RGADRow] = [RGADRow(id: "kinds.header", kind: .header(RGAppStrings.AntiDelete.Exclusions.kindsHeader))]
        for item in kinds {
            kindRows.append(RGADRow(id: "kind.\(item.id)", kind: .toggle(title: item.title, value: item.setting.value)))
            let setting = item.setting
            model.toggle["kind.\(item.id)"] = { value in
                setting.set(value)
            }
        }
        kindRows.append(RGADRow(id: "kind.edits", kind: .toggle(title: RGAppStrings.AntiDelete.Exclusions.editsInExclusions, value: RGAntiDeleteSettings.editsInExclusions.value)))
        model.toggle["kind.edits"] = { value in
            RGAntiDeleteSettings.editsInExclusions.set(value)
        }
        kindRows.append(RGADRow(id: "kinds.footer", kind: .footer(RGAppStrings.AntiDelete.Exclusions.kindsFooter)))
        model.sections.append(RGADSection(id: "kinds", rows: kindRows))

        var chatRows: [RGADRow] = [RGADRow(id: "chats.header", kind: .header(RGAppStrings.AntiDelete.Exclusions.chatsHeader))]
        chatRows.append(RGADRow(id: "chats.add", kind: .action(title: RGAppStrings.AntiDelete.Exclusions.addChat, destructive: false)))
        model.tap["chats.add"] = {
            let controller = context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: context, filter: [.excludeSavedMessages, .doNotSearchMessages], hasContactSelector: false, title: RGAppStrings.AntiDelete.Exclusions.addChat))
            controller.peerSelected = { [weak controller] peer, _ in
                var current = RGAntiDeleteSettings.excludedPeers.value(for: account)
                current.insert(peer.id.rgKey)
                RGAntiDeleteSettings.excludedPeers.set(current, for: account)
                controller?.dismiss()
            }
            (weakController?.navigationController as? NavigationController)?.pushViewController(controller)
        }
        for peer in peers {
            let rowId = "chat.\(peer.id.rgKey.stringValue)"
            chatRows.append(RGADRow(id: rowId, kind: .peer(peer: peer, text: "", label: "", removeTitle: RGAppStrings.AntiDelete.Exclusions.remove)))
            let key = peer.id.rgKey
            model.remove[rowId] = {
                var current = RGAntiDeleteSettings.excludedPeers.value(for: account)
                current.remove(key)
                RGAntiDeleteSettings.excludedPeers.set(current, for: account)
            }
        }
        chatRows.append(RGADRow(id: "chats.footer", kind: .footer(RGAppStrings.AntiDelete.Exclusions.chatsFooter)))
        model.sections.append(RGADSection(id: "chats", rows: chatRows))

        var folderRows: [RGADRow] = [RGADRow(id: "folders.header", kind: .header(RGAppStrings.AntiDelete.Exclusions.foldersHeader))]
        let excludedFolders = RGAntiDeleteSettings.excludedFolders.value(for: account)
        var hasFolders = false
        for filter in filters {
            guard case let .filter(id, title, emoticon, _) = filter else {
                continue
            }
            hasFolders = true
            let rowId = "folder.\(id)"
            folderRows.append(RGADRow(id: rowId, kind: .toggle(title: (emoticon.map { $0 + " " } ?? "") + title.text, value: excludedFolders.contains(id))))
            model.toggle[rowId] = { value in
                var current = RGAntiDeleteSettings.excludedFolders.value(for: account)
                if value {
                    current.insert(id)
                } else {
                    current.remove(id)
                }
                RGAntiDeleteSettings.excludedFolders.set(current, for: account)
                let _ = RGAntiDeleteFolderSync.sync(context: context).start()
            }
        }
        folderRows.append(RGADRow(id: "folders.footer", kind: .footer(hasFolders ? RGAppStrings.AntiDelete.Exclusions.foldersFooter : RGAppStrings.AntiDelete.Exclusions.foldersEmpty)))
        model.sections.append(RGADSection(id: "folders", rows: folderRows))
        return model
    }

    let controller = rgMakeADListController(context: context, model: model)
    weakController = controller
    return controller
}
