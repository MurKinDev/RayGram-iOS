import Foundation
import UIKit
import Display
import TelegramCore
import TelegramPresentationData
import AccountContext
import UndoUI
import RGCore
import RGHooks
import RGFeaturesShared
import RGAppearanceSettings

/// Profile rows of Local Premium: the estimated registration date, the datacenter location and the
/// per-chat Ray Mode switch. Registered into `RGPeerInfoHooks.infoRows` (the same section the
/// appearance rows use, after them).
enum RGLocalPremiumProfile {
    static func register() {
        RGPeerInfoHooks.infoRows.register({ info in
            return RGLocalPremiumProfile.rows(info)
        }, order: 200)
    }

    private static func rows(_ info: RGPeerInfoContext) -> [RGPeerInfoRow] {
        let context = info.context
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let languageCode = presentationData.strings.baseLanguageCode
        var result: [RGPeerInfoRow] = []

        if RGLocalPremiumSettings.showsAccountAge, case .user = info.peer, info.peer.id != context.account.peerId || !info.isSettings {
            let rawId = info.peer.id.id._internalGetInt64Value()
            if let value = RGAccountAge.value(userId: rawId, languageCode: languageCode) {
                result.append(RGPeerInfoRow(id: "localPremium.registrationDate", label: RGAppStrings.LocalPremium.Profile.registrationDate, text: value, longTapAction: { [weak controller = info.controller] in
                    RGLocalPremiumProfile.copy(value, context: context, controller: controller)
                }))
            }
        }

        let showsLocalPremiumDataCenter = RGLocalPremiumSettings.showsDataCenter
        if showsLocalPremiumDataCenter || RGAppearanceSettings.profileShowDataCenter.value,
           let datacenterId = RGDataCenterLocation.datacenterId(context: context, peer: info.peer, allowAccountFallback: showsLocalPremiumDataCenter) {
            let datacenter = RGAppStrings.Appearance.Profile.dataCenterValue(number: "\(datacenterId)")
            let city = RGDataCenterLocation.location(for: datacenterId)
            let label = city == nil ? RGAppStrings.Appearance.Profile.dataCenterLabel : datacenter
            let value = city ?? datacenter
            result.append(RGPeerInfoRow(id: "localPremium.dataCenter", label: label, text: value, longTapAction: { [weak controller = info.controller] in
                RGLocalPremiumProfile.copy(value, context: context, controller: controller)
            }))
        }

        if !info.isSettings, info.peer.id != context.account.peerId {
            let peerId = info.peer.id
            let current = RGLocalPremiumSettings.rayOverride(for: peerId)
            let statusText: String
            switch current {
            case .default:
                statusText = RGAppStrings.LocalPremium.RayMode.statusDefault
            case .enabled:
                statusText = RGAppStrings.LocalPremium.RayMode.statusEnabled
            case .disabled:
                statusText = RGAppStrings.LocalPremium.RayMode.statusDisabled
            }
            result.append(RGPeerInfoRow(id: "localPremium.rayMode", label: RGAppStrings.LocalPremium.Profile.rayMode, text: statusText, action: { [weak controller = info.controller] in
                RGLocalPremiumProfile.presentRayMode(states: current, peerId: peerId, context: context, controller: controller)
            }))
        }

        return result
    }

    private static func presentRayMode(states current: RGLocalPremiumSettings.RayOverride, peerId: EnginePeer.Id, context: AccountContext, controller: ViewController?) {
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let actionSheet = ActionSheetController(presentationData: presentationData)
        let options: [(RGLocalPremiumSettings.RayOverride, String)] = [
            (.default, RGAppStrings.LocalPremium.RayMode.statusDefault),
            (.enabled, RGAppStrings.LocalPremium.RayMode.statusEnabled),
            (.disabled, RGAppStrings.LocalPremium.RayMode.statusDisabled)
        ]
        var items: [ActionSheetItem] = [ActionSheetTextItem(title: RGAppStrings.LocalPremium.RayMode.header)]
        for (value, title) in options {
            let prefix = value == current ? "✓ " : ""
            items.append(ActionSheetButtonItem(title: prefix + title, action: { [weak actionSheet] in
                actionSheet?.dismissAnimated()
                RGLocalPremiumSettings.setRayOverride(value, for: peerId)
                RGRayPresence.shared.exceptionsDidChange()
                // The profile behind the sheet shows this row's new status: the v2 page draws its rows from the
                // component's value, so the provider's answer reaches it only through the rows' revision.
                RGPeerInfoHooks.invalidateRows()
                let toastText = RGAppStrings.LocalPremium.RayMode.changed(status: title)
                controller?.present(UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: toastText, timeout: nil, customUndoText: nil), elevatedLayout: false, action: { _ in return false }), in: .current)
            }))
        }
        items.append(ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, action: { [weak actionSheet] in
            actionSheet?.dismissAnimated()
        }))
        actionSheet.setItemGroups([ActionSheetItemGroup(items: items)])
        controller?.present(actionSheet, in: .window(.root))
    }

    private static func copy(_ text: String, context: AccountContext, controller: ViewController?) {
        UIPasteboard.general.string = text
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        controller?.present(UndoOverlayController(presentationData: presentationData, content: .copy(text: presentationData.strings.Conversation_TextCopied), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
    }
}