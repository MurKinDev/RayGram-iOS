import Foundation
import UIKit
import Display
import TelegramCore
import AccountContext
import RGCore

/// One searchable place in the menu: a category, a tab or a row.
struct RGMenuSearchEntry: RGMenuSearchable {
    let id: String
    let title: String
    /// «Категория › Вкладка» (without «RayGram» and without the title itself).
    let path: [String]
    let keywords: [String]
    let subtitle: String?
    let icon: RGMenuIcon?
    let target: RGMenuScreenID
    let focusRowId: String?
}

/// For Telegram's own settings search (`SettingsUI/Sources/Search`): the same places as the
/// RayGram search, with breadcrumbs that start at «RayGram».
public struct RGMenuSearchItem {
    public let id: String
    public let title: String
    public let breadcrumbs: [String]
    public let keywords: [String]
    /// Opens the screen (it scrolls to the row and highlights it) through the access gates
    /// (`RGMenuAccessGates`): `push` may be called later, after the code was entered, or never.
    public let open: (AccountContext, @escaping (ViewController) -> Void) -> Void
}

public func rgSettingsSearchItems(context: AccountContext) -> [RGMenuSearchItem] {
    assert(Thread.isMainThread)
    let menuContext = rgDetachedMenuContext(context: context)
    let appName = RGAppStrings.Menu.title
    return rgMenuSearchIndex(menuContext: menuContext).map { entry in
        let target = entry.target
        let focusRowId = entry.focusRowId
        return RGMenuSearchItem(
            id: "raygram." + entry.id,
            title: entry.title,
            breadcrumbs: [appName] + entry.path,
            keywords: entry.keywords + [entry.subtitle].compactMap { $0 },
            open: { context, push in
                rgMenuWithAccess(.screen(target), path: rgMenuScreenPathIds(target), context: context, perform: {
                    guard let controller = rgMakeMenuScreen(context: context, screen: target, focusRowId: focusRowId) else {
                        return nil
                    }
                    push(controller)
                    return controller
                })
            }
        )
    }
}

/// A context for code that runs outside a menu screen (search from Telegram's settings).
func rgDetachedMenuContext(context: AccountContext) -> RGMenuContext {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    return RGMenuContext(context: context, presentationData: presentationData, accountPeer: nil, drafts: [:], handle: RGMenuScreenHandle(context: context))
}

private func rgMenuScreenPath(_ screen: RGMenuScreenID, depth: Int = 0) -> [String] {
    if depth > 8 {
        return []
    }
    switch screen {
    case .root:
        return []
    case let .category(category):
        return [category.title]
    case let .tab(tabId):
        guard let tab = RGMenuStorage.shared.tabs[tabId] else {
            return []
        }
        return rgMenuScreenPath(tab.parent, depth: depth + 1) + [tab.title()]
    }
}

/// Every visible place, in menu order. Rows hidden by their own condition (or living on a screen
/// that is not reachable) are left out: a result must open something that is really there.
func rgMenuSearchIndex(menuContext: RGMenuContext) -> [RGMenuSearchEntry] {
    let storage = RGMenuStorage.shared
    var result: [RGMenuSearchEntry] = []
    var visitedScreens = Set<RGMenuScreenID>()

    func visit(screen: RGMenuScreenID, depth: Int) {
        if depth > 8 || visitedScreens.contains(screen) {
            return
        }
        visitedScreens.insert(screen)
        let screenPath = rgMenuScreenPath(screen)
        var segments: [RGMenuSegment] = []
        if case let .tab(tabId) = screen, let tab = storage.tabs[tabId] {
            segments = tab.segments
        }
        for section in storage.sections(for: screen) {
            if let isVisible = section.isVisible, !isVisible(menuContext) {
                continue
            }
            // A row of a segmented tab shows its segment in the path («Исключения › Типы»).
            var path = screenPath
            if let segmentId = section.segment, let segment = segments.first(where: { $0.id == segmentId }) {
                path.append(segment.title())
            }
            for row in storage.rows(in: section.id) {
                if !rgMenuRowIsVisible(row, menuContext: menuContext) {
                    continue
                }
                switch row.kind {
                case let .tab(tabId):
                    guard let tab = storage.tabs[tabId] else {
                        continue
                    }
                    let subtitle = row.subtitle?()
                    // The built-in tabs also register their description as a keyword.
                    let keywords = (row.searchKeywords() + tab.searchKeywords()).filter { $0 != subtitle }
                    result.append(RGMenuSearchEntry(id: "tab." + tabId.rawValue, title: tab.title(), path: path, keywords: keywords, subtitle: subtitle, icon: row.icon, target: .tab(tabId), focusRowId: nil))
                    visit(screen: .tab(tabId), depth: depth + 1)
                case .preview:
                    continue
                case let .expandableGroup(_, children), let .expandableList(children, _):
                    let title = row.title()
                    result.append(RGMenuSearchEntry(id: row.id, title: title, path: path, keywords: row.searchKeywords(), subtitle: row.subtitle?(), icon: row.icon, target: screen, focusRowId: row.id))
                    for child in children {
                        if let isVisible = child.isVisible, !isVisible(menuContext) {
                            continue
                        }
                        result.append(RGMenuSearchEntry(id: child.id, title: child.title(), path: path + [title], keywords: child.searchKeywords(), subtitle: child.subtitle?(), icon: row.icon, target: screen, focusRowId: child.id))
                    }
                default:
                    let title = row.title()
                    if title.isEmpty {
                        continue
                    }
                    result.append(RGMenuSearchEntry(id: row.id, title: title, path: path, keywords: row.searchKeywords(), subtitle: row.subtitle?(), icon: row.icon, target: screen, focusRowId: row.id))
                }
            }
        }
    }

    for category in RGMenuCategory.allCases {
        if !rgMenuScreenHasContent(.category(category), menuContext: menuContext) {
            continue
        }
        result.append(RGMenuSearchEntry(id: "category." + category.rawValue, title: category.title, path: [], keywords: [], subtitle: category.subtitle, icon: category.icon, target: .category(category), focusRowId: nil))
        visit(screen: .category(category), depth: 0)
    }
    return result
}

func rgMenuSearch(query: String, menuContext: RGMenuContext) -> [RGMenuSearchEntry] {
    return rgRankMenuSearch(query: query, entries: rgMenuSearchIndex(menuContext: menuContext))
}
