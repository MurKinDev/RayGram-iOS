// Compiled into PeerInfoScreen (filegroup //RayGram/RGHooks:PeerInfoScreenHookSources):
// maps the public points (RGSettingsTabHooks, RGPeerInfoHooks) to PeerInfoScreen's internal
// item types. No feature logic.

import Foundation
import UIKit
import AsyncDisplayKit
import SwiftSignalKit
import Display
import TelegramCore
import TelegramPresentationData
import AccountContext
import PeerInfoData
import RGCore
import RGHooks

/// Sections RayGram adds to the Settings tab.
struct RGSettingsTabSections {
    /// Right below «Мой профиль» (shortcuts).
    var afterMyProfile: [(AnyHashable, [PeerInfoScreenItem])] = []
    /// At the end of the tab.
    var bottom: [(AnyHashable, [PeerInfoScreenItem])] = []
}

/// RAY hook target: `settingsItems(...)` in PeerInfoSettingsItems.swift, before the sections are
/// assembled: hides Telegram's rows features asked to hide, reorders them, adds RayGram's rows.
func rgApplySettingsTabHooks(_ items: inout [SettingsSection: [PeerInfoScreenItem]], context: AccountContext, presentationData: PresentationData) -> RGSettingsTabSections {
    var sections = RGSettingsTabSections()
    // Rows with a section of their own come first after «Мой профиль» (the «RayGram» entry).
    for row in RGSettingsTabHooks.visibleRows(placement: .ownSectionAfterMyProfile, context: context) {
        sections.afterMyProfile.append(("rg.section.\(row.id)" as AnyHashable, [PeerInfoScreenDisclosureItem(id: "rg.\(row.id)", text: row.title(), icon: row.icon(presentationData.theme), action: {
            row.action(context, context.sharedContext.mainWindow?.viewController as? NavigationController)
        })]))
    }
    if !RGSettingsTabHooks.hiddenItem.isEmpty {
        for section in SettingsSection.allCases {
            guard let sectionItems = items[section] else {
                continue
            }
            let sectionName = "\(section)"
            items[section] = sectionItems.filter { item in
                return !RGSettingsTabHooks.isItemHidden(RGSettingsTabItemKey(section: sectionName, itemId: item.id), context: context)
            }
        }
    }
    if !RGSettingsTabHooks.itemOrder.isEmpty {
        for section in SettingsSection.allCases {
            guard let sectionItems = items[section], sectionItems.count > 1 else {
                continue
            }
            var ids = sectionItems.map { $0.id }
            for handler in RGSettingsTabHooks.itemOrder.handlers {
                ids = handler("\(section)", ids, context)
            }
            var byId: [AnyHashable: PeerInfoScreenItem] = [:]
            for item in sectionItems where byId[item.id] == nil {
                byId[item.id] = item
            }
            let reordered = ids.compactMap { byId[$0] }
            if reordered.count == sectionItems.count && Set(ids).count == ids.count {
                items[section] = reordered
            }
        }
    }
    if !RGSettingsTabHooks.dynamicRows.isEmpty {
        let navigationController = context.sharedContext.mainWindow?.viewController as? NavigationController
        var dynamicItems: [PeerInfoScreenItem] = []
        for handler in RGSettingsTabHooks.dynamicRows.handlers {
            for row in handler(context, presentationData) {
                dynamicItems.append(PeerInfoScreenDisclosureItem(id: "rg.dynamic.\(row.id)", label: row.label.flatMap { .text($0) } ?? .none, text: row.title, icon: row.icon, action: {
                    row.action(context, navigationController ?? (context.sharedContext.mainWindow?.viewController as? NavigationController))
                }))
            }
        }
        if !dynamicItems.isEmpty {
            sections.afterMyProfile.append(("rg.dynamic" as AnyHashable, dynamicItems))
        }
    }
    if RGSettingsTabHooks.rows.isEmpty {
        return sections
    }
    func makeItem(_ row: RGSettingsTabRow) -> PeerInfoScreenItem {
        return PeerInfoScreenDisclosureItem(id: "rg.\(row.id)", text: row.title(), icon: row.icon(presentationData.theme), action: {
            row.action(context, context.sharedContext.mainWindow?.viewController as? NavigationController)
        })
    }
    let above = RGSettingsTabHooks.visibleRows(placement: .aboveMyProfile, context: context).map(makeItem)
    let below = RGSettingsTabHooks.visibleRows(placement: .belowMyProfile, context: context).map(makeItem)
    if !above.isEmpty || !below.isEmpty {
        items[.myProfile] = above + (items[.myProfile] ?? []) + below
    }
    let bottom = RGSettingsTabHooks.visibleRows(placement: .bottom, context: context).map(makeItem)
    if !bottom.isEmpty {
        sections.bottom.append(("rg.bottom" as AnyHashable, bottom))
    }
    return sections
}

/// RAY hook target: the end of `settingsItems(...)`: RayGram's sections go to their places.
func rgInsertSettingsTabSections(_ result: inout [(AnyHashable, [PeerInfoScreenItem])], _ sections: RGSettingsTabSections) {
    if !sections.afterMyProfile.isEmpty {
        var index = 0
        for (offset, entry) in result.enumerated() {
            if let section = entry.0.base as? SettingsSection, section.rawValue <= SettingsSection.myProfile.rawValue {
                index = offset + 1
            }
        }
        result.insert(contentsOf: sections.afterMyProfile, at: index)
    }
    result.append(contentsOf: sections.bottom)
}

/// RAY hook target: PeerInfoScreen — the Settings tab is rebuilt when a feature changed what it
/// shows (`RGSettingsTabHooks.invalidate()`), not only when Telegram's data changes.
func rgSettingsTabRefreshing<T>(_ signal: Signal<T, NoError>) -> Signal<T, NoError> {
    if !RGSettingsTabHooks.changesTab {
        return signal
    }
    return combineLatest(signal, RGSettingsTabHooks.revision)
    |> map { value, _ -> T in
        return value
    }
}

/// The group the profile was opened from (a member's profile opened from a group message).
func rgPeerInfoSourceChatPeerId(_ interaction: PeerInfoInteraction) -> EnginePeer.Id? {
    return (interaction.getController() as? PeerInfoScreenImpl)?.controllerNode.sourceMessageId?.peerId
}

/// The point context of a profile's info items; nil before the peer is known.
func rgPeerInfoContext(data: PeerInfoScreenData, context: AccountContext, interaction: PeerInfoInteraction) -> RGPeerInfoContext? {
    guard let peer = data.peer else {
        return nil
    }
    return RGPeerInfoContext(context: context, peer: peer, chatPeer: data.chatPeer, isSettings: false, controller: interaction.getController(), sourceChatPeerId: rgPeerInfoSourceChatPeerId(interaction))
}

/// RAY hook target: `infoItems(...)` in PeerInfoProfileItems.swift — Telegram's items features hide.
func rgPeerInfoHidesItem(_ kind: RGPeerInfoItemKind, data: PeerInfoScreenData, context: AccountContext, interaction: PeerInfoInteraction) -> Bool {
    return RGPeerInfoHooks.hidesItem(kind, context: rgPeerInfoContext(data: data, context: context, interaction: interaction))
}

/// RAY hook target: `infoItems(...)` in PeerInfoProfileItems.swift: feature rows (ID, DC, dates).
/// Returns whether the rows include the RayGram datacenter, so Swiftgram can avoid repeating it.
func rgAppendPeerInfoRows(_ items: inout [PeerInfoScreenItem], data: PeerInfoScreenData, context: AccountContext, interaction: PeerInfoInteraction) -> Bool {
    if RGPeerInfoHooks.infoRows.isEmpty {
        return false
    }
    guard let peerInfoContext = rgPeerInfoContext(data: data, context: context, interaction: interaction) else {
        return false
    }
    let rows = RGPeerInfoHooks.rows(context: peerInfoContext)
    for row in rows {
        var itemAction: ((ASDisplayNode, Promise<Bool>?) -> Void)?
        if let action = row.action {
            itemAction = { _, _ in
                action()
            }
        }
        var itemLongTapAction: ((ASDisplayNode) -> Void)?
        if let longTapAction = row.longTapAction {
            itemLongTapAction = { _ in
                longTapAction()
            }
        }
        items.append(PeerInfoScreenLabeledValueItem(id: "rg.\(row.id)", label: row.label, text: row.text, action: itemAction, longTapAction: itemLongTapAction, requestLayout: { animated in
            interaction.requestLayout(animated)
        }))
    }
    return rows.contains { $0.id == "localPremium.dataCenter" }
}

/// RAY hook target: `PeerInfoScreenNode`, right after `paneContainerNode.update(...)` — the shared
/// media area as features see it (RGPeerInfoHooks.paneContainerDidLayout). Without handlers: nothing.
func rgPeerInfoPaneContainerDidLayout(_ node: PeerInfoScreenNode) {
    if RGPeerInfoHooks.paneContainerDidLayout.isEmpty {
        return
    }
    let hasPanes = !node.state.isEditing && !(node.data?.availablePanes ?? []).isEmpty
    let layout = RGPeerInfoPaneLayout(context: node.context, peerId: node.peerId, isSettings: node.isSettings, hasPanes: hasPanes, paneContainer: node.paneContainerNode, controller: node.controller)
    for handler in RGPeerInfoHooks.paneContainerDidLayout.handlers {
        handler(layout)
    }
}
