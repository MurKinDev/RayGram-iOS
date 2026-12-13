import Foundation
import UIKit
import Display
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramPresentationData
import AccountContext
import AlertUI
import PresentationDataUtils
import LocalizedPeerData
import RGCore

// Screens of «Подмены»: phone number, profile substitution. A typed number stays in the screen until
// «Готово»: nothing is written per keystroke.

func rgSpoofMakePhoneController(context: AccountContext) -> ViewController {
    let account = context.account.id.rg
    weak var weakController: ViewController?
    let draft = ValuePromise<String?>(nil, ignoreRepeated: true)
    let draftValue = Atomic<String?>(value: nil)

    let model = combineLatest(queue: .mainQueue(), RGNetworkSpoofSettings.fakePhoneEnabled.signal(for: account), RGNetworkSpoofSettings.fakePhone.signal(for: account), draft.get(), RGLocalization.shared.languageCodeSignal)
    |> map { enabled, number, draftText, _ -> RGSpoofScreenModel in
        var model = RGSpoofScreenModel(title: RGAppStrings.NetworkSpoof.Phone.title)
        model.sections.append([
            RGSpoofRow(id: "enabled", kind: .toggle(title: RGAppStrings.NetworkSpoof.Phone.enable, value: enabled, enabled: !number.isEmpty || enabled)),
            RGSpoofRow(id: "number.header", kind: .header(RGAppStrings.NetworkSpoof.Phone.numberHeader)),
            RGSpoofRow(id: "number", kind: .numberInput(title: "+", text: draftText ?? number, placeholder: "79991234567")),
            RGSpoofRow(id: "footer", kind: .footer(RGAppStrings.NetworkSpoof.Phone.footer))
        ])
        model.toggle["enabled"] = { value in
            RGNetworkSpoofSettings.fakePhoneEnabled.set(value, for: account)
        }
        model.text["number"] = { value in
            let digits = String(value.filter { $0.isASCII && $0.isNumber }.prefix(15))
            let _ = draftValue.swap(digits)
            draft.set(digits)
        }
        if draftText != nil {
            model.rightButton = (RGAppStrings.NetworkSpoof.done, {
                if let digits = draftValue.swap(nil) {
                    RGNetworkSpoofSettings.fakePhone.set(digits, for: account)
                    if digits.isEmpty {
                        RGNetworkSpoofSettings.fakePhoneEnabled.set(false, for: account)
                    }
                }
                draft.set(nil)
                weakController?.view.endEditing(true)
            })
        }
        return model
    }
    let controller = rgSpoofMakeListController(context: context, model: model)
    weakController = controller
    return controller
}

func rgSpoofMakeProfilesController(context: AccountContext) -> ViewController {
    let account = context.account.id.rg
    weak var weakController: ViewController?
    let push: (ViewController) -> Void = { controller in
        (weakController?.navigationController as? NavigationController)?.pushViewController(controller)
    }

    let redirects = RGNetworkSpoofSettings.profileRedirects.signal(for: account)
    let peers = redirects
    |> mapToSignal { redirects -> Signal<[EnginePeer.Id: EnginePeer], NoError> in
        var ids: [EnginePeer.Id] = []
        for (source, target) in redirects {
            if let key = RGPeerKey(string: source) {
                ids.append(PeerId(rgKey: key))
            }
            ids.append(PeerId(rgKey: target))
        }
        return context.engine.data.get(EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Peer.Peer.init)))
        |> map { result -> [EnginePeer.Id: EnginePeer] in
            var peers: [EnginePeer.Id: EnginePeer] = [:]
            for (id, peer) in result {
                if let peer {
                    peers[id] = peer
                }
            }
            return peers
        }
    }

    let model = combineLatest(queue: .mainQueue(), RGNetworkSpoofSettings.profileRedirectEnabled.signal(for: account), redirects, peers, RGLocalization.shared.languageCodeSignal)
    |> map { enabled, redirects, peers, _ -> RGSpoofScreenModel in
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let name: (EnginePeer.Id) -> String = { id in
            return peers[id]?.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder) ?? RGAppStrings.NetworkSpoof.Profiles.unknownPeer
        }
        var model = RGSpoofScreenModel(title: RGAppStrings.NetworkSpoof.Profiles.title)
        model.sections.append([
            RGSpoofRow(id: "enabled", kind: .toggle(title: RGAppStrings.NetworkSpoof.Profiles.enable, value: enabled, enabled: true)),
            RGSpoofRow(id: "enabled.footer", kind: .footer(RGAppStrings.NetworkSpoof.Profiles.footer))
        ])
        model.toggle["enabled"] = { value in
            RGNetworkSpoofSettings.profileRedirectEnabled.set(value, for: account)
        }

        var rows: [RGSpoofRow] = [RGSpoofRow(id: "pairs.header", kind: .header(RGAppStrings.NetworkSpoof.Profiles.pairsHeader))]
        for source in redirects.keys.sorted() {
            guard let sourceKey = RGPeerKey(string: source), let target = redirects[source] else {
                continue
            }
            let rowId = "pair.\(source)"
            rows.append(RGSpoofRow(id: rowId, kind: .disclosure(title: RGAppStrings.NetworkSpoof.Profiles.pair(source: name(PeerId(rgKey: sourceKey)), target: name(PeerId(rgKey: target))), label: "")))
            model.tap[rowId] = {
                let alert = textAlertController(context: context, title: nil, text: RGAppStrings.NetworkSpoof.Profiles.removeConfirm, actions: [
                    TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
                    TextAlertAction(type: .destructiveAction, title: RGAppStrings.NetworkSpoof.Profiles.remove, action: {
                        var current = RGNetworkSpoofSettings.profileRedirects.value(for: account)
                        current.removeValue(forKey: source)
                        RGNetworkSpoofSettings.profileRedirects.set(current, for: account)
                    })
                ])
                weakController?.present(alert, in: .window(.root))
            }
        }
        rows.append(RGSpoofRow(id: "pairs.add", kind: .action(title: RGAppStrings.NetworkSpoof.Profiles.add, destructive: false, enabled: true)))
        model.tap["pairs.add"] = {
            let sourcePicker = context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: context, filter: [.excludeSavedMessages, .excludeSecretChats, .doNotSearchMessages], hasContactSelector: false, title: RGAppStrings.NetworkSpoof.Profiles.pickSource))
            sourcePicker.peerSelected = { [weak sourcePicker] sourcePeer, _ in
                let targetPicker = context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: context, filter: [.excludeSavedMessages, .excludeSecretChats, .doNotSearchMessages], hasContactSelector: false, title: RGAppStrings.NetworkSpoof.Profiles.pickTarget))
                targetPicker.peerSelected = { [weak targetPicker] targetPeer, _ in
                    if targetPeer.id != sourcePeer.id {
                        var current = RGNetworkSpoofSettings.profileRedirects.value(for: account)
                        current[sourcePeer.id.rgKey.stringValue] = targetPeer.id.rgKey
                        RGNetworkSpoofSettings.profileRedirects.set(current, for: account)
                        if !RGNetworkSpoofSettings.profileRedirectEnabled.value(for: account) {
                            RGNetworkSpoofSettings.profileRedirectEnabled.set(true, for: account)
                        }
                    }
                    targetPicker?.dismiss()
                }
                sourcePicker?.dismiss()
                push(targetPicker)
            }
            push(sourcePicker)
        }
        model.sections.append(rows)
        return model
    }
    let controller = rgSpoofMakeListController(context: context, model: model)
    weakController = controller
    return controller
}
