import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import AvatarNode
import RGCore
import RGHooks

// Uses `RGSettingsTabDynamicRow`, `RGSettingsTabHooks.dynamicRows`, `.itemOrder`, `.invalidate()`
// (RGHooks/UI/Settings).

/// Shortcuts in Telegram's Settings tab (chats, mini apps, sites) and the order of its rows.
/// The tab is rebuilt from cached values only: peers, avatars and favicons arrive through one
/// subscription per account and call `invalidate()` when something visible changed.
enum RGSettingsTabPending {
    private static var peerCaches: [RGAccountID: [EnginePeer.Id: EnginePeer]] = [:]
    private static var iconCache: [String: UIImage] = [:]
    private static var iconDisposables: [String: Disposable] = [:]
    private static var peerDisposables: [RGAccountID: Disposable] = [:]
    private static var listDisposables: [RGAccountID: Disposable] = [:]
    /// The avatar shape the cached peer icons were drawn with; a change drops them.
    private static var iconShape: RGAvatarShape?

    static func register() {
        RGSettingsTabHooks.dynamicRows.register({ context, presentationData in
            return RGSettingsTabPending.rows(context: context, presentationData: presentationData)
        })

        // A logged-out account's subscriptions, peers and icons go with it: nothing here may keep its
        // `Account` (Postbox, network) alive until the process ends.
        RGAccountHooks.accountWillBeRemoved.register({ id in
            let accountID = id.rg
            Queue.mainQueue().async {
                RGSettingsTabPending.dropAccount(accountID)
            }
        })

        RGSettingsTabHooks.itemOrder.register({ section, ids, _ in
            let order = InterfaceSnapshots.shared.current.settingsItemsOrder
            if order.isEmpty {
                return ids
            }
            let ordered = RGSettingsTabLayout.orderedItems(section: section, order: order)
            if ordered.isEmpty {
                return ids
            }
            var result: [AnyHashable] = []
            for item in ordered {
                if let itemId = item.itemId, ids.contains(AnyHashable(itemId)) {
                    result.append(AnyHashable(itemId))
                }
            }
            for id in ids where !result.contains(id) {
                result.append(id)
            }
            return result
        })

        InterfaceSnapshots.shared.settingsTabChanged = {
            RGSettingsTabHooks.invalidate()
        }
    }

    private static func rows(context: AccountContext, presentationData: PresentationData) -> [RGSettingsTabDynamicRow] {
        assert(Thread.isMainThread)
        let accountID = context.account.id.rg
        RGSettingsTabPending.ensureSubscriptions(context: context)
        let shortcuts = InterfaceSettings.settingsShortcuts.value(for: accountID)
        if shortcuts.isEmpty {
            return []
        }
        let peers = RGSettingsTabPending.peerCaches[accountID] ?? [:]
        // «Скругление углов» changes how the icons are drawn: drop the ones drawn with another shape.
        let shape = RGAvatarHooks.currentShape()
        if RGSettingsTabPending.iconShape != shape {
            if RGSettingsTabPending.iconShape != nil {
                RGSettingsTabPending.dropIcons(prefix: "peer:")
            }
            RGSettingsTabPending.iconShape = shape
        }
        var result: [RGSettingsTabDynamicRow] = []
        for shortcut in shortcuts {
            let action: (AccountContext, NavigationController?) -> Void = { context, navigationController in
                RGShortcutActions.open(shortcut, context: context, navigationController: navigationController)
            }
            switch shortcut.kind {
            case .chat, .miniApp:
                guard let peerKey = shortcut.peer, let peer = peers[EnginePeer.Id(rgKey: peerKey)] else {
                    continue
                }
                let iconKey = "peer:\(accountID)|\(peer.id.toInt64())|\(peer.smallProfileImage?.resource.id.stringRepresentation ?? "")|\(shape.squareAvatars)-\(shape.cornerFraction)-\(shape.roundForums)"
                RGSettingsTabPending.loadIcon(key: iconKey, signal: peerAvatarCompleteImage(account: context.account, peer: peer, size: CGSize(width: 30.0, height: 30.0)))
                result.append(RGSettingsTabDynamicRow(
                    id: shortcut.id,
                    title: peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder),
                    label: shortcut.kind == .miniApp ? RGAppStrings.Interface.SettingsTab.miniAppBadge : nil,
                    icon: RGSettingsTabPending.iconCache[iconKey],
                    action: action
                ))
            case .site:
                guard let url = shortcut.url else {
                    continue
                }
                let host = RGSiteShortcut.displayHost(of: url)
                let iconKey = "site:" + url
                RGSettingsTabPending.loadIcon(key: iconKey, signal: RGFaviconStore.shared.icon(url: url, size: 30.0))
                result.append(RGSettingsTabDynamicRow(
                    id: shortcut.id,
                    title: shortcut.title.flatMap { $0.isEmpty ? nil : $0 } ?? host,
                    label: RGAppStrings.Interface.SettingsTab.siteBadge,
                    icon: RGSettingsTabPending.iconCache[iconKey] ?? RGFaviconStore.monogram(for: host, size: 30.0),
                    action: action
                ))
            }
        }
        return result
    }

    /// Starts loading an icon once per key; its arrival rebuilds the tab.
    private static func loadIcon(key: String, signal: Signal<UIImage?, NoError>) {
        if RGSettingsTabPending.iconCache[key] != nil || RGSettingsTabPending.iconDisposables[key] != nil {
            return
        }
        // In place before the start, as `ensureSubscriptions`'s: a cached image arrives synchronously
        // and its rebuild calls `rows` again — a missing entry would start the load a second time.
        let disposable = MetaDisposable()
        RGSettingsTabPending.iconDisposables[key] = disposable
        disposable.set((signal
        |> deliverOnMainQueue).start(next: { image in
            RGSettingsTabPending.iconDisposables.removeValue(forKey: key)
            guard let image else {
                return
            }
            RGSettingsTabPending.iconCache[key] = image
            RGSettingsTabPending.invalidateSoon()
        }, completed: {
            RGSettingsTabPending.iconDisposables.removeValue(forKey: key)
        }))
    }

    private static func dropIcons(prefix: String) {
        for key in Array(RGSettingsTabPending.iconDisposables.keys) where key.hasPrefix(prefix) {
            RGSettingsTabPending.iconDisposables.removeValue(forKey: key)?.dispose()
        }
        for key in Array(RGSettingsTabPending.iconCache.keys) where key.hasPrefix(prefix) {
            RGSettingsTabPending.iconCache.removeValue(forKey: key)
        }
    }

    private static func dropAccount(_ accountID: RGAccountID) {
        RGSettingsTabPending.peerDisposables.removeValue(forKey: accountID)?.dispose()
        RGSettingsTabPending.listDisposables.removeValue(forKey: accountID)?.dispose()
        RGSettingsTabPending.peerCaches.removeValue(forKey: accountID)
        RGSettingsTabPending.dropIcons(prefix: "peer:\(accountID)|")
    }

    /// One subscription per account: shortcuts → their peers; the list itself rebuilds the tab.
    /// The engine is held weakly: an account without shortcuts is not kept by the subscription at all,
    /// and the peer subscription of one with shortcuts ends at its logout (`dropAccount`).
    private static func ensureSubscriptions(context: AccountContext) {
        let accountID = context.account.id.rg
        if RGSettingsTabPending.peerDisposables[accountID] != nil {
            return
        }
        // Both entries are in place before any signal starts: the first value arrives synchronously
        // on the main thread, and its rebuild calls back into `rows` — a missing entry would start a
        // second subscription inside the first one, without end.
        let peerDisposable = MetaDisposable()
        let listDisposable = MetaDisposable()
        RGSettingsTabPending.peerDisposables[accountID] = peerDisposable
        RGSettingsTabPending.listDisposables[accountID] = listDisposable
        let engine = context.engine
        let signal = InterfaceSettings.settingsShortcuts.signal(for: accountID)
        |> map { shortcuts -> [EnginePeer.Id] in
            return shortcuts.compactMap { shortcut -> EnginePeer.Id? in
                guard shortcut.kind != .site, let peerKey = shortcut.peer else {
                    return nil
                }
                return EnginePeer.Id(rgKey: peerKey)
            }
        }
        |> distinctUntilChanged
        |> mapToSignal { [weak engine] peerIds -> Signal<[EnginePeer.Id: EnginePeer], NoError> in
            guard let engine, !peerIds.isEmpty else {
                return .single([:])
            }
            return engine.data.subscribe(EngineDataMap(peerIds.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0) }))
            |> map { peers -> [EnginePeer.Id: EnginePeer] in
                var result: [EnginePeer.Id: EnginePeer] = [:]
                for (id, maybePeer) in peers {
                    if let peer = maybePeer {
                        result[id] = peer
                    }
                }
                return result
            }
        }
        |> deliverOnMainQueue
        peerDisposable.set(signal.start(next: { peers in
            let previous = RGSettingsTabPending.peerCaches[accountID]
            RGSettingsTabPending.peerCaches[accountID] = peers
            if let previous, Set(previous.keys) == Set(peers.keys), RGSettingsTabPending.sameTitles(previous, peers) {
                return
            }
            RGSettingsTabPending.invalidateSoon()
        }))
        // Shortcut list changes (add, remove, rename a site) rebuild the tab too.
        listDisposable.set((InterfaceSettings.settingsShortcuts.signal(for: accountID)
        |> distinctUntilChanged
        |> deliverOnMainQueue).start(next: { _ in
            RGSettingsTabPending.invalidateSoon()
        }))
    }

    /// A rebuild for the next runloop turn: a synchronous one would run inside the subscription's
    /// first value, which the tab's own layout started (`rows` → `ensureSubscriptions`) — the
    /// rebuild lays the tab out again and calls back into `rows` from there.
    private static func invalidateSoon() {
        Queue.mainQueue().justDispatch {
            RGSettingsTabHooks.invalidate()
        }
    }

    private static func sameTitles(_ lhs: [EnginePeer.Id: EnginePeer], _ rhs: [EnginePeer.Id: EnginePeer]) -> Bool {
        for (id, peer) in lhs {
            guard let other = rhs[id] else {
                return false
            }
            if peer != other {
                return false
            }
        }
        return true
    }
}
