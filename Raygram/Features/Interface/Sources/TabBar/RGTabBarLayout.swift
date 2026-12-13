import Foundation
import UIKit
import Display
import SwiftSignalKit
import AccountContext
import TelegramPresentationData
import TabBarComponent
import RGCore
import RGHooks

/// The one model of the main tab bar (tabbar_tweaks, SG-A1…A4): order, own labels, hidden tabs,
/// look (labels, wide, hidden bar, height). Applied in two places only — `RGRootHooks.tabControllers`
/// (which controllers, in which order) and `RGTabBarHooks` (how the bar draws them) — and both
/// re-apply live on a change: no restart.
enum RGTabBarLayout {
    static let contacts = "contacts"
    static let calls = "calls"
    static let news = "news"
    static let chats = "chats"
    static let settings = "settings"

    static let allIds: [String] = [contacts, calls, news, chats, settings]
    static let defaultOrder: [String] = [contacts, calls, news, chats, settings]
    /// The chat list and Settings always stay in the bar.
    static let hideableIds: Set<String> = [contacts, calls, news]

    static let heightOffsetRange: ClosedRange<Double> = 0.0 ... 24.0
    static let bottomOffsetRange: ClosedRange<Double> = 0.0 ... 40.0

    static func showsNews(defaultVisibility: Bool?, override: Bool?, hiddenTabs: [String]) -> Bool {
        guard let defaultVisibility else {
            return false
        }
        return override ?? (defaultVisibility && !hiddenTabs.contains(RGTabBarLayout.news))
    }

    static func clampHeightOffset(_ value: Double) -> Double {
        return min(RGTabBarLayout.heightOffsetRange.upperBound, max(RGTabBarLayout.heightOffsetRange.lowerBound, value))
    }

    static func clampBottomOffset(_ value: Double) -> Double {
        return min(RGTabBarLayout.bottomOffsetRange.upperBound, max(RGTabBarLayout.bottomOffsetRange.lowerBound, value))
    }

    /// Known ids once each, missing ones inserted at Telegram's position (a stored order from before
    /// the News tab existed keeps it between Calls and Chats, not at the end).
    static func normalizedOrder(_ order: [String]) -> [String] {
        var result: [String] = []
        for id in order where RGTabBarLayout.allIds.contains(id) && !result.contains(id) {
            result.append(id)
        }
        for id in RGTabBarLayout.defaultOrder where !result.contains(id) {
            let following = RGTabBarLayout.defaultOrder.drop(while: { $0 != id }).dropFirst()
            if let next = following.first(where: { result.contains($0) }), let index = result.firstIndex(of: next) {
                result.insert(id, at: index)
            } else {
                result.append(id)
            }
        }
        return result
    }
}

/// One account's root: the tab bar and Telegram's tab controllers, held weakly.
final class RGRootEntry {
    weak var context: AccountContext?
    weak var navigationController: NavigationController?
    weak var contacts: ViewController?
    weak var calls: ViewController?
    weak var news: ViewController?
    /// Nil when Telegram does not allow access to the feed for this account.
    var newsDefaultVisibility: Bool? {
        didSet {
            self.newsDefaultVisibilityChanges.set(self.newsDefaultVisibility)
        }
    }
    let newsDefaultVisibilityChanges = ValuePromise<Bool?>(nil, ignoreRepeated: true)
    weak var chatList: ViewController?
    weak var settings: ViewController?
    /// Tab id of each tab bar item (own labels are looked up by the item).
    var itemIds: [ObjectIdentifier: String] = [:]

    init(context: AccountContext) {
        self.context = context
    }

    var tabBarController: TabBarController? {
        guard let navigationController = self.navigationController else {
            return nil
        }
        for controller in navigationController.viewControllers {
            if let tabBarController = controller as? TabBarController {
                return tabBarController
            }
        }
        return nil
    }

    func controller(for id: String) -> ViewController? {
        switch id {
        case RGTabBarLayout.contacts:
            return self.contacts
        case RGTabBarLayout.calls:
            return self.calls
        case RGTabBarLayout.news:
            return self.news
        case RGTabBarLayout.chats:
            return self.chatList
        case RGTabBarLayout.settings:
            return self.settings
        default:
            return nil
        }
    }
}

/// The roots of all accounts that built their tab bar (main thread).
final class RGRootRegistry {
    static let shared = RGRootRegistry()

    private var entries: [RGRootEntry] = []

    private init() {
    }

    func entry(for context: AccountContext) -> RGRootEntry {
        self.entries.removeAll(where: { $0.context == nil })
        if let entry = self.entries.first(where: { $0.context === context }) {
            return entry
        }
        let entry = RGRootEntry(context: context)
        self.entries.append(entry)
        return entry
    }

    var allEntries: [RGRootEntry] {
        self.entries.removeAll(where: { $0.context == nil })
        return self.entries
    }

    /// The root chat list of an account (the tab), if built.
    func rootChatList(context: AccountContext) -> ChatListController? {
        return self.entries.first(where: { $0.context === context })?.chatList as? ChatListController
    }

    /// The tab id of a tab bar item of any account.
    func tabId(for item: UITabBarItem) -> String? {
        let id = ObjectIdentifier(item)
        for entry in self.entries {
            if let value = entry.itemIds[id] {
                return value
            }
        }
        return nil
    }
}

enum RGTabBarFeature {
    static func register() {
        // Which controllers, in which order. Called by TelegramRootController when it builds or
        // updates the tabs, and by `rearrangeAll()` on a change of the organizer.
        RGRootHooks.tabControllers.register({ controllers, rootContext in
            let entry = RGRootRegistry.shared.entry(for: rootContext.context)
            entry.contacts = rootContext.contacts
            entry.calls = rootContext.calls
            entry.news = rootContext.news
            entry.newsDefaultVisibility = rootContext.newsDefaultVisibility
            entry.chatList = rootContext.chatList
            entry.settings = rootContext.settings
            controllers = RGTabBarFeature.arranged(controllers, entry: entry)
            RGTabBarFeature.applySearch(entry: entry, transition: .immediate)
        })

        RGLifecycleHooks.rootControllersDidLoad.register({ context, navigationController in
            let entry = RGRootRegistry.shared.entry(for: context)
            entry.navigationController = navigationController
        })

        RGTabBarHooks.style.register({
            return InterfaceSnapshots.shared.current.tabBarStyle
        })

        RGTabBarHooks.itemTitle.register({ item in
            guard let id = RGRootRegistry.shared.tabId(for: item) else {
                return nil
            }
            let titles = InterfaceSettings.tabTitles.value
            if let title = titles[id], !title.isEmpty {
                return title
            }
            return nil
        })

        InterfaceSnapshots.shared.tabBarStyleChanged = {
            let hidesBar = InterfaceSnapshots.shared.current.tabBarStyle.hidesBar
            for entry in RGRootRegistry.shared.allEntries {
                guard let tabBarController = entry.tabBarController else {
                    continue
                }
                // With the bar gone the chat list's «Settings» button is the only way between tabs:
                // the bar is usually hidden from Settings, which would otherwise stay selected with
                // no way back to the chats.
                if hidesBar, let chatList = entry.chatList, let index = tabBarController.controllers.firstIndex(where: { $0 === chatList }), tabBarController.selectedIndex != index {
                    tabBarController.selectedIndex = index
                }
                tabBarController.updateLayout(transition: .animated(duration: 0.3, curve: .easeInOut))
            }
        }
        InterfaceSnapshots.shared.tabArrangementChanged = {
            RGTabBarFeature.rearrangeAll()
        }
        // «Поиск в таббаре»: applied to every built bar on a change, without a restart.
        RGTabBarFeature.searchDisposable.set((InterfaceSettings.tabBarSearch.signal
        |> distinctUntilChanged
        |> deliverOnMainQueue).start(next: { _ in
            for entry in RGRootRegistry.shared.allEntries {
                RGTabBarFeature.applySearch(entry: entry, transition: .animated(duration: 0.3, curve: .easeInOut))
            }
        }))
    }

    private static let searchDisposable = MetaDisposable()

    /// «Поиск в таббаре». Telegram keeps the bar's search button (`TabBarComponent.Search`) but no tab
    /// turns it on any more. The tabs with a search of their own get it here: a tap calls
    /// `tabBarActivateSearch()` — the chat list's search of chats, the contacts' and Settings' own
    /// searches, which hide the bar while they are open. Off = `nil`, Telegram's bar.
    static func applySearch(entry: RGRootEntry, transition: ContainedViewLayoutTransition) {
        let enabled = InterfaceSettings.tabBarSearch.value
        for controller in [entry.chatList, entry.contacts, entry.settings] {
            guard let controller else {
                continue
            }
            let state: ViewController.TabBarSearchState? = enabled ? ViewController.TabBarSearchState(isActive: controller.tabBarSearchState?.isActive ?? false) : nil
            guard controller.tabBarSearchState != state else {
                continue
            }
            controller.updateTabBarSearchState(state, transition: transition)
        }
    }

    /// Telegram's controllers (contacts, calls if shown, chats, settings + whatever another
    /// feature appended) in the organizer's order, hidden tabs removed.
    static func arranged(_ controllers: [ViewController], entry: RGRootEntry) -> [ViewController] {
        let snapshot = InterfaceSnapshots.shared.current
        entry.itemIds = [:]
        for id in RGTabBarLayout.allIds {
            if let controller = entry.controller(for: id) {
                entry.itemIds[ObjectIdentifier(controller.tabBarItem)] = id
            }
        }
        var known: [String: ViewController] = [:]
        var others: [ViewController] = []
        for controller in controllers {
            if let id = RGTabBarLayout.allIds.first(where: { entry.controller(for: $0) === controller }) {
                known[id] = controller
            } else {
                others.append(controller)
            }
        }
        known[RGTabBarLayout.news] = entry.news
        var result: [ViewController] = []
        for id in snapshot.tabOrder {
            guard let controller = known[id] else {
                continue
            }
            if id == RGTabBarLayout.news {
                guard RGTabBarLayout.showsNews(defaultVisibility: entry.newsDefaultVisibility, override: snapshot.newsTabVisibility, hiddenTabs: snapshot.hiddenTabs) else {
                    continue
                }
            } else if snapshot.hiddenTabs.contains(id) {
                continue
            }
            result.append(controller)
        }
        result.append(contentsOf: others)
        return result
    }

    /// Re-applies the organizer to every built tab bar (main thread).
    static func rearrangeAll() {
        for entry in RGRootRegistry.shared.allEntries {
            guard let tabBarController = entry.tabBarController else {
                continue
            }
            // Rebuild from Telegram's full set: a tab hidden before must be able to come back.
            var base: [ViewController] = []
            if let contacts = entry.contacts {
                base.append(contacts)
            }
            if let calls = entry.calls {
                base.append(calls)
            }
            if let news = entry.news {
                base.append(news)
            }
            if let chatList = entry.chatList {
                base.append(chatList)
            }
            if let settings = entry.settings {
                base.append(settings)
            }
            let known = Set(base.map { ObjectIdentifier($0) })
            for controller in tabBarController.controllers where !known.contains(ObjectIdentifier(controller)) {
                base.append(controller)
            }
            let arranged = RGTabBarFeature.arranged(base, entry: entry)
            if arranged.map({ ObjectIdentifier($0) }) != tabBarController.controllers.map({ ObjectIdentifier($0) }) {
                let selectedIndex: Int?
                if let current = tabBarController.currentController, !arranged.contains(where: { $0 === current }) {
                    selectedIndex = arranged.firstIndex(where: { $0 === entry.chatList })
                } else {
                    selectedIndex = nil
                }
                tabBarController.setControllers(arranged, selectedIndex: selectedIndex)
            }
        }
    }
}
