import Foundation
import PresentationDataUtils
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import ItemListUI
import TelegramUIPreferences
import RGCore

// MARK: - Tab bar organizer (tabbar_tweaks)

enum RGTabBarScreens {
    /// Telegram's own title of a tab.
    static func defaultTitle(_ id: String, strings: PresentationStrings) -> String {
        switch id {
        case RGTabBarLayout.contacts:
            return strings.Contacts_Title
        case RGTabBarLayout.calls:
            return strings.Calls_TabTitle
        case RGTabBarLayout.news:
            return strings.News_Title
        case RGTabBarLayout.chats:
            return strings.DialogList_Title
        default:
            return strings.Settings_Title
        }
    }

    static func title(_ id: String, strings: PresentationStrings) -> String {
        if let custom = InterfaceSettings.tabTitles.value[id], !custom.isEmpty {
            return custom
        }
        return RGTabBarScreens.defaultTitle(id, strings: strings)
    }

    /// Telegram's own «Calls» tab switch (Recent Calls › Show Calls Tab). The organizer hides
    /// Calls through it, so there is one setting for it, not two.
    static func showsCallsTab(context: AccountContext) -> Signal<Bool, NoError> {
        return context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.callListSettings])
        |> map { sharedData -> Bool in
            return sharedData.entries[ApplicationSpecificSharedDataKeys.callListSettings]?.get(CallListSettings.self)?.showTab ?? CallListSettings.defaultSettings.showTab
        }
        |> distinctUntilChanged
    }

    /// One place for the order, the names and the hidden tabs. Applies at once (the tab bar is
    /// re-arranged from the settings snapshot), no restart.
    static func makeOrganizer(context: AccountContext) -> ViewController {
        weak var controllerRef: ViewController?
        let box = RGTabOrganizerBox()
        let entry = RGRootRegistry.shared.entry(for: context)
        let update = combineLatest(RGTabBarScreens.showsCallsTab(context: context), entry.newsDefaultVisibilityChanges.get())
        |> deliverOnMainQueue
        |> map { showsCallsTab, _ -> Void in
            box.showsCallsTab = showsCallsTab
            return Void()
        }
        let actions = RGListActions(select: { id in
            if id == "reset" {
                rgConfirmDestructive(context: context, from: controllerRef, title: RGAppStrings.Interface.Common.resetTitle, text: RGAppStrings.Interface.TabBar.resetText, confirm: RGAppStrings.Interface.Common.reset, action: {
                    InterfaceSettings.tabOrder.reset()
                    InterfaceSettings.tabTitles.reset()
                    InterfaceSettings.hiddenTabs.reset()
                    InterfaceSettings.newsTabVisibility.reset()
                    RGTabBarScreens.setShowsCallsTab(CallListSettings.defaultSettings.showTab, context: context)
                })
                return
            }
            RGTabBarScreens.presentTabActions(id: id, context: context, controller: controllerRef, showsCallsTab: box.showsCallsTab, newsDefaultVisibility: entry.newsDefaultVisibility)
        }, reorder: { ids in
            var updated = ids
            if entry.newsDefaultVisibility == nil, !updated.contains(RGTabBarLayout.news) {
                let current = RGTabBarLayout.normalizedOrder(InterfaceSettings.tabOrder.value)
                if let newsIndex = current.firstIndex(of: RGTabBarLayout.news) {
                    updated.insert(RGTabBarLayout.news, at: min(newsIndex, updated.count))
                }
            }
            InterfaceSettings.tabOrder.set(RGTabBarLayout.normalizedOrder(updated))
        })
        let controller = rgMakeInterfaceList(context: context, title: { RGAppStrings.Interface.TabBar.organizerTitle }, update: update, sections: { presentationData in
            let order = RGTabBarLayout.normalizedOrder(InterfaceSettings.tabOrder.value)
            var rows: [RGListRow] = [.header(RGAppStrings.Interface.TabBar.tabsHeader)]
            for id in order {
                // The News tab exists only for accounts Telegram shows it to: no dead switch otherwise.
                if id == RGTabBarLayout.news && entry.newsDefaultVisibility == nil {
                    continue
                }
                let label = RGTabBarScreens.isHidden(id, showsCallsTab: box.showsCallsTab, newsDefaultVisibility: entry.newsDefaultVisibility) ? RGAppStrings.Interface.Common.hiddenLabel : ""
                rows.append(.reorderable(id: id, title: RGTabBarScreens.title(id, strings: presentationData.strings), label: label))
            }
            rows.append(.footer(RGAppStrings.Interface.TabBar.tabsFooter))
            var sections = [RGListSection(rows)]
            if !InterfaceSettings.tabOrder.isDefault || !InterfaceSettings.tabTitles.isDefault || !InterfaceSettings.hiddenTabs.isDefault || !InterfaceSettings.newsTabVisibility.isDefault || box.showsCallsTab != CallListSettings.defaultSettings.showTab {
                sections.append(RGListSection([.action(id: "reset", title: RGAppStrings.Interface.Common.reset, isDestructive: true)]))
            }
            return sections
        }, actions: actions)
        controllerRef = controller
        return controller
    }

    private static func isHidden(_ id: String, showsCallsTab: Bool, newsDefaultVisibility: Bool?) -> Bool {
        if id == RGTabBarLayout.news {
            return !RGTabBarLayout.showsNews(defaultVisibility: newsDefaultVisibility, override: InterfaceSettings.newsTabVisibility.value, hiddenTabs: InterfaceSettings.hiddenTabs.value)
        }
        if id == RGTabBarLayout.calls && !showsCallsTab {
            return true
        }
        return InterfaceSettings.hiddenTabs.value.contains(id)
    }

    private static func setShowsCallsTab(_ value: Bool, context: AccountContext) {
        let _ = updateCallListSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
            return settings.withUpdatedShowTab(value)
        }).start()
    }

    private static func presentTabActions(id: String, context: AccountContext, controller: ViewController?, showsCallsTab: Bool, newsDefaultVisibility: Bool?) {
        let strings = context.sharedContext.currentPresentationData.with { $0 }.strings
        guard RGTabBarLayout.normalizedOrder(InterfaceSettings.tabOrder.value).contains(id) else {
            return
        }
        var buttons: [(title: String, isDestructive: Bool, action: () -> Void)] = []
        buttons.append((RGAppStrings.Interface.Common.rename, false, {
            rgPresentTextPrompt(from: controller, title: RGAppStrings.Interface.TabBar.renameTitle, text: InterfaceSettings.tabTitles.value[id] ?? "", placeholder: RGTabBarScreens.defaultTitle(id, strings: strings), cancel: strings.Common_Cancel, done: strings.Common_Done, completion: { text in
                let trimmed = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(24))
                var titles = InterfaceSettings.tabTitles.value
                titles[id] = trimmed.isEmpty ? nil : trimmed
                InterfaceSettings.tabTitles.set(titles)
            })
        }))
        if InterfaceSettings.tabTitles.value[id] != nil {
            buttons.append((RGAppStrings.Interface.Common.restoreName, false, {
                var titles = InterfaceSettings.tabTitles.value
                titles.removeValue(forKey: id)
                InterfaceSettings.tabTitles.set(titles)
            }))
        }
        if id == RGTabBarLayout.news, newsDefaultVisibility != nil {
            let isHidden = RGTabBarScreens.isHidden(id, showsCallsTab: showsCallsTab, newsDefaultVisibility: newsDefaultVisibility)
            buttons.append((isHidden ? RGAppStrings.Interface.Common.show : RGAppStrings.Interface.Common.hide, !isHidden, {
                InterfaceSettings.newsTabVisibility.set(isHidden)
            }))
        } else if id != RGTabBarLayout.news, RGTabBarLayout.hideableIds.contains(id) {
            let hidden = InterfaceSettings.hiddenTabs.value
            if RGTabBarScreens.isHidden(id, showsCallsTab: showsCallsTab, newsDefaultVisibility: newsDefaultVisibility) {
                buttons.append((RGAppStrings.Interface.Common.show, false, {
                    InterfaceSettings.hiddenTabs.set(hidden.filter { $0 != id })
                    if id == RGTabBarLayout.calls {
                        RGTabBarScreens.setShowsCallsTab(true, context: context)
                    }
                }))
            } else {
                buttons.append((RGAppStrings.Interface.Common.hide, true, {
                    if id == RGTabBarLayout.calls {
                        RGTabBarScreens.setShowsCallsTab(false, context: context)
                    } else {
                        InterfaceSettings.hiddenTabs.set(hidden + [id])
                    }
                }))
            }
        }
        rgPresentActionSheet(context: context, from: controller, title: RGTabBarScreens.title(id, strings: strings), buttons: buttons)
    }
}

private final class RGTabOrganizerBox {
    var showsCallsTab = CallListSettings.defaultSettings.showTab
}

// MARK: - Settings tab rows (settings_structure: hide and order)

enum RGSettingsTabScreens {
    private static let sectionOrder = ["edit", "myProfile", "wallet", "proxy", "apps", "shortcuts", "advanced", "payment", "extra", "support"]

    /// A section's items in display order: the user's order first, then Telegram's.
    static func items(section: String) -> [RGSettingsTabItem] {
        let ordered = RGSettingsTabLayout.orderedItems(section: section, order: InterfaceSettings.settingsItemsOrder.value)
        var result = ordered
        for item in RGSettingsTabItem.allCases where item.section == section && !result.contains(item) {
            result.append(item)
        }
        return result
    }

    static func makeScreen(context: AccountContext) -> ViewController {
        weak var controllerRef: ViewController?
        let actions = RGListActions(select: { id in
            if id == "reset" {
                rgConfirmDestructive(context: context, from: controllerRef, title: RGAppStrings.Interface.Common.resetTitle, text: RGAppStrings.Interface.SettingsTab.resetText, confirm: RGAppStrings.Interface.Common.reset, action: {
                    InterfaceSettings.hiddenSettingsItems.reset()
                    InterfaceSettings.settingsItemsOrder.reset()
                })
                return
            }
            guard let item = RGSettingsTabItem(rawValue: id) else {
                return
            }
            RGSettingsTabScreens.presentItemActions(item, context: context, controller: controllerRef)
        }, reorder: { ids in
            let items = ids.compactMap(RGSettingsTabItem.init(rawValue:))
            if let section = items.first?.section {
                RGSettingsTabScreens.storeOrder(section: section, items: items)
            }
        })
        let controller = rgMakeInterfaceList(context: context, title: { RGAppStrings.Interface.SettingsTab.itemsTitle }, sections: { presentationData in
            let hidden = Set(InterfaceSettings.hiddenSettingsItems.value)
            var sections: [RGListSection] = []
            for section in RGSettingsTabScreens.sectionOrder {
                let items = RGSettingsTabScreens.items(section: section)
                if items.isEmpty {
                    continue
                }
                // A row is dragged only among the movable rows of its own block, so a block with one
                // of them has no grip.
                let movable = items.filter { $0.itemId != nil }.count > 1
                var rows: [RGListRow] = []
                for item in items {
                    let title = item.title(strings: presentationData.strings)
                    let label = hidden.contains(item.rawValue) ? RGAppStrings.Interface.Common.hiddenLabel : ""
                    if movable && item.itemId != nil {
                        rows.append(.reorderable(id: item.rawValue, title: title, label: label))
                    } else {
                        rows.append(.disclosure(id: item.rawValue, title: title, label: label, icon: nil))
                    }
                }
                sections.append(RGListSection(rows))
            }
            if var first = sections.first {
                first.rows.insert(.header(RGAppStrings.Interface.SettingsTab.itemsHeader), at: 0)
                sections[0] = first
            }
            sections.append(RGListSection([.footer(RGAppStrings.Interface.SettingsTab.itemsFooter)]))
            if !InterfaceSettings.hiddenSettingsItems.isDefault || !InterfaceSettings.settingsItemsOrder.isDefault {
                sections.append(RGListSection([.action(id: "reset", title: RGAppStrings.Interface.Common.reset, isDestructive: true)]))
            }
            return sections
        }, actions: actions)
        controllerRef = controller
        return controller
    }

    private static func presentItemActions(_ item: RGSettingsTabItem, context: AccountContext, controller: ViewController?) {
        let strings = context.sharedContext.currentPresentationData.with { $0 }.strings
        var buttons: [(title: String, isDestructive: Bool, action: () -> Void)] = []
        var hidden = InterfaceSettings.hiddenSettingsItems.value
        if let hiddenIndex = hidden.firstIndex(of: item.rawValue) {
            buttons.append((RGAppStrings.Interface.Common.show, false, {
                hidden.remove(at: hiddenIndex)
                InterfaceSettings.hiddenSettingsItems.set(hidden)
            }))
        } else {
            buttons.append((RGAppStrings.Interface.Common.hide, true, {
                hidden.append(item.rawValue)
                InterfaceSettings.hiddenSettingsItems.set(hidden)
            }))
        }
        rgPresentActionSheet(context: context, from: controller, title: item.title(strings: strings), buttons: buttons)
    }

    /// Replaces one section's part of the stored order.
    private static func storeOrder(section: String, items: [RGSettingsTabItem]) {
        var order = RGSettingsTabLayout.normalizedOrder(InterfaceSettings.settingsItemsOrder.value).filter { RGSettingsTabItem(rawValue: $0)?.section != section }
        order.append(contentsOf: items.map { $0.rawValue })
        InterfaceSettings.settingsItemsOrder.set(order)
    }
}

// MARK: - Shortcuts (settings_structure: «Добавить в настройки»)

enum RGShortcutScreens {
    static let maxCount = 12

    static func makeScreen(context: AccountContext) -> ViewController {
        let account = context.account.id.rg
        let peers = Promise<[EnginePeer.Id: EnginePeer]>([:])
        let peerIds: Signal<[EnginePeer.Id], NoError> = InterfaceSettings.settingsShortcuts.signal(for: account)
        |> map { shortcuts -> [EnginePeer.Id] in
            return shortcuts.compactMap { $0.peer.flatMap { EnginePeer.Id(rgKey: $0) } }
        }
        |> distinctUntilChanged
        peers.set(peerIds
        |> mapToSignal { ids -> Signal<[EnginePeer.Id: EnginePeer], NoError> in
            if ids.isEmpty {
                return .single([:])
            }
            return context.engine.data.subscribe(EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:))))
            |> map { result -> [EnginePeer.Id: EnginePeer] in
                var mapped: [EnginePeer.Id: EnginePeer] = [:]
                for (id, peer) in result {
                    if let peer {
                        mapped[id] = peer
                    }
                }
                return mapped
            }
        })
        let favicons = Promise<[String: UIImage]>([:])
        favicons.set(InterfaceSettings.settingsShortcuts.signal(for: account)
        |> map { shortcuts -> [String] in
            return shortcuts.compactMap { $0.kind == .site ? $0.url : nil }
        }
        |> distinctUntilChanged
        |> mapToSignal { urls -> Signal<[String: UIImage], NoError> in
            if urls.isEmpty {
                return .single([:])
            }
            return combineLatest(urls.map { url in
                return RGFaviconStore.shared.icon(url: url, size: 29.0) |> map { (url, $0) }
            })
            |> map { pairs -> [String: UIImage] in
                var result: [String: UIImage] = [:]
                for (url, image) in pairs {
                    if let image {
                        result[url] = image
                    }
                }
                return result
            }
        })

        // Resolved peers and favicons are copied into the box on the main queue right before the
        // list is rebuilt from them.
        let box = RGShortcutScreenBox()
        let state = combineLatest(peers.get(), favicons.get())
        |> deliverOnMainQueue
        |> map { peers, icons -> Void in
            box.peers = peers
            box.favicons = icons
            return Void()
        }
        weak var controllerRef: ViewController?

        let actions = RGListActions(select: { id in
            switch id {
            case "add.chat":
                RGShortcutScreens.promptPeer(context: context, controller: controllerRef, kind: .chat)
            case "add.miniApp":
                RGShortcutScreens.promptPeer(context: context, controller: controllerRef, kind: .miniApp)
            case "add.site":
                RGShortcutScreens.promptSite(context: context, controller: controllerRef)
            default:
                RGShortcutScreens.presentShortcutActions(id: id, context: context, controller: controllerRef)
            }
        })
        let controller = rgMakeInterfaceList(context: context, title: { RGAppStrings.Interface.Shortcuts.title }, update: state, sections: { presentationData in
            let shortcuts = InterfaceSettings.settingsShortcuts.value(for: account)
            var listRows: [RGListRow] = [.header(RGAppStrings.Interface.Shortcuts.listHeader)]
            for shortcut in shortcuts {
                switch shortcut.kind {
                case .chat, .miniApp:
                    let label = shortcut.kind == .miniApp ? RGAppStrings.Interface.SettingsTab.miniAppBadge : ""
                    if let key = shortcut.peer, let peer = box.peers[EnginePeer.Id(rgKey: key)] {
                        listRows.append(.peer(id: shortcut.id, peer: peer, title: peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder), label: label))
                    } else {
                        listRows.append(.disclosure(id: shortcut.id, title: RGAppStrings.Interface.Shortcuts.unavailable, label: label, icon: nil))
                    }
                case .site:
                    let url = shortcut.url ?? ""
                    let title = (shortcut.title?.isEmpty == false ? shortcut.title : nil) ?? RGSiteShortcut.displayHost(of: url)
                    let icon = box.favicons[url] ?? RGFaviconStore.monogram(for: RGSiteShortcut.host(of: url) ?? url, size: 29.0)
                    listRows.append(.disclosure(id: shortcut.id, title: title, label: RGAppStrings.Interface.SettingsTab.siteBadge, icon: icon))
                }
            }
            if shortcuts.isEmpty {
                listRows.append(.footer(RGAppStrings.Interface.Shortcuts.empty))
            }
            var sections = [RGListSection(listRows)]
            if shortcuts.count < RGShortcutScreens.maxCount {
                sections.append(RGListSection([
                    .action(id: "add.chat", title: RGAppStrings.Interface.Shortcuts.addChat, isDestructive: false),
                    .action(id: "add.miniApp", title: RGAppStrings.Interface.Shortcuts.addMiniApp, isDestructive: false),
                    .action(id: "add.site", title: RGAppStrings.Interface.Shortcuts.addSite, isDestructive: false),
                    .footer(RGAppStrings.Interface.Shortcuts.footer)
                ]))
            }
            return sections
        }, actions: actions)
        controllerRef = controller
        return controller
    }

    private static func update(context: AccountContext, _ f: (inout [RGSettingsShortcut]) -> Void) {
        let account = context.account.id.rg
        var shortcuts = InterfaceSettings.settingsShortcuts.value(for: account)
        f(&shortcuts)
        InterfaceSettings.settingsShortcuts.set(shortcuts, for: account)
    }

    private static func presentShortcutActions(id: String, context: AccountContext, controller: ViewController?) {
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let shortcuts = InterfaceSettings.settingsShortcuts.value(for: context.account.id.rg)
        guard let index = shortcuts.firstIndex(where: { $0.id == id }) else {
            return
        }
        let shortcut = shortcuts[index]
        var buttons: [(title: String, isDestructive: Bool, action: () -> Void)] = []
        buttons.append((RGAppStrings.Interface.Common.open, false, {
            RGShortcutActions.open(shortcut, context: context, navigationController: controller?.navigationController as? NavigationController)
        }))
        if let moved = rgMoved(shortcuts, index: index, by: -1) {
            buttons.append((RGAppStrings.Interface.Common.moveUp, false, {
                RGShortcutScreens.update(context: context, { $0 = moved })
            }))
        }
        if let moved = rgMoved(shortcuts, index: index, by: 1) {
            buttons.append((RGAppStrings.Interface.Common.moveDown, false, {
                RGShortcutScreens.update(context: context, { $0 = moved })
            }))
        }
        if shortcut.kind == .site {
            buttons.append((RGAppStrings.Interface.Common.rename, false, {
                rgPresentTextPrompt(from: controller, title: RGAppStrings.Interface.Shortcuts.siteTitlePrompt, text: shortcut.title ?? "", placeholder: RGSiteShortcut.displayHost(of: shortcut.url ?? ""), cancel: presentationData.strings.Common_Cancel, done: presentationData.strings.Common_Done, completion: { text in
                    let trimmed = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
                    RGShortcutScreens.update(context: context, { list in
                        if let i = list.firstIndex(where: { $0.id == id }) {
                            list[i].title = trimmed.isEmpty ? nil : trimmed
                        }
                    })
                })
            }))
        }
        buttons.append((presentationData.strings.Common_Delete, true, {
            RGShortcutScreens.update(context: context, { list in
                list.removeAll(where: { $0.id == id })
            })
        }))
        rgPresentActionSheet(context: context, from: controller, buttons: buttons)
    }

    /// `@username`, `t.me/username` or a numeric ID (as the chat list search by ID reads it).
    private static func promptPeer(context: AccountContext, controller: ViewController?, kind: RGSettingsShortcut.Kind) {
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let title = kind == .miniApp ? RGAppStrings.Interface.Shortcuts.miniAppPrompt : RGAppStrings.Interface.Shortcuts.chatPrompt
        rgPresentTextPrompt(from: controller, title: title, message: RGAppStrings.Interface.Shortcuts.peerPromptText, text: "", placeholder: "@username", cancel: presentationData.strings.Common_Cancel, done: presentationData.strings.Common_Done, completion: { text in
            var query = text.trimmingCharacters(in: .whitespacesAndNewlines)
            for prefix in ["https://", "http://", "t.me/", "telegram.me/", "@"] where query.lowercased().hasPrefix(prefix) {
                query = String(query.dropFirst(prefix.count))
            }
            if let slash = query.firstIndex(of: "/") {
                query = String(query[..<slash])
            }
            if query.isEmpty {
                return
            }
            let resolve: Signal<EnginePeer?, NoError>
            let candidates = RGChatListFeature.peerIdCandidates(query)
            if !candidates.isEmpty {
                resolve = context.engine.data.get(EngineDataMap(candidates.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:))))
                |> map { result -> EnginePeer? in
                    for id in candidates {
                        if let peer = result[id] ?? nil {
                            return peer
                        }
                    }
                    return nil
                }
            } else {
                resolve = context.engine.peers.resolvePeerByName(name: query, referrer: nil)
                |> mapToSignal { result -> Signal<EnginePeer?, NoError> in
                    guard case let .result(peer) = result else {
                        return .complete()
                    }
                    return .single(peer)
                }
                |> take(1)
            }
            let _ = (resolve |> deliverOnMainQueue).start(next: { peer in
                guard let peer else {
                    controller?.present(textAlertController(context: context, title: nil, text: RGAppStrings.Interface.Shortcuts.notFound, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), in: .window(.root))
                    return
                }
                if kind == .miniApp {
                    guard case let .user(user) = peer, let botInfo = user.botInfo, botInfo.flags.contains(.hasWebApp) else {
                        controller?.present(textAlertController(context: context, title: nil, text: RGAppStrings.Interface.Shortcuts.notMiniApp, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), in: .window(.root))
                        return
                    }
                }
                let key = peer.id.rgKey
                let id = (kind == .miniApp ? "miniApp:" : "chat:") + "\(key)"
                RGShortcutScreens.update(context: context, { list in
                    if !list.contains(where: { $0.id == id }) && list.count < RGShortcutScreens.maxCount {
                        list.append(RGSettingsShortcut(id: id, kind: kind, peer: key, url: nil, title: nil))
                    }
                })
            })
        })
    }

    private static func promptSite(context: AccountContext, controller: ViewController?) {
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        rgPresentTextPrompt(from: controller, title: RGAppStrings.Interface.Shortcuts.sitePrompt, text: "", placeholder: "https://", keyboard: .URL, cancel: presentationData.strings.Common_Cancel, done: presentationData.strings.Common_Done, completion: { text in
            guard let url = RGSiteShortcut.normalizedURL(text) else {
                controller?.present(textAlertController(context: context, title: nil, text: RGAppStrings.Interface.Shortcuts.invalidUrl, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), in: .window(.root))
                return
            }
            let id = "site:" + url
            RGShortcutScreens.update(context: context, { list in
                if !list.contains(where: { $0.id == id }) && list.count < RGShortcutScreens.maxCount {
                    list.append(RGSettingsShortcut(id: id, kind: .site, peer: nil, url: url, title: nil))
                }
            })
        })
    }
}

private final class RGShortcutScreenBox {
    var peers: [EnginePeer.Id: EnginePeer] = [:]
    var favicons: [String: UIImage] = [:]
}
