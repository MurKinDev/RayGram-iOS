import Foundation
import UIKit
import Display
import SwiftSignalKit
import Postbox
import TelegramCore
import AccountContext
import LocalizedPeerData
import ItemListUI
import RGCore
import RGSettingsMenu

// More › Fake gifts: the switch, the account's list, "Delete all". One editor for a gift
// (sender — a chat, anonymous or none; caption; date; shown / pinned; delete), reached from the list
// and from the gift's own «…».

enum RGFakeGiftsMenu {
    static func register() {
        RGMenuRegistry.register(RGMenuRow(
            id: "fakeGifts.isEnabled",
            section: .main(of: .moreFakeGifts),
            order: 100,
            title: { RGAppStrings.FakeGifts.Menu.enable },
            subtitle: { RGAppStrings.FakeGifts.Menu.enableInfo },
            kind: .toggle(.global(RGFakeGiftsSettings.isEnabled)),
            searchKeywords: { [RGAppStrings.FakeGifts.Menu.keywords] }
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "fakeGifts.list",
            section: .main(of: .moreFakeGifts),
            order: 200,
            title: { RGAppStrings.FakeGifts.Menu.list },
            subtitle: { RGAppStrings.FakeGifts.Menu.listInfo },
            icon: .bundle("Chat/Context Menu/Gift"),
            kind: .action({ context in
                // Tiles like the profile's «Gifts» tab, with the catalog behind «Добавить».
                context.push(RGFakeGiftsGridController(context: context.context))
            }),
            isVisible: { _ in RGFakeGiftsSettings.isEnabled.value },
            searchKeywords: { [RGAppStrings.FakeGifts.Menu.keywords] },
            label: { context in
                let count = RGFakeGiftsStore.shared.records(accountPeerId: context.context.account.peerId).count
                return count == 0 ? nil : "\(count)"
            }
        ))
    }
}

func rgFakeGiftTitle(_ gift: StarGift, number: Int32?) -> String {
    switch gift {
    case let .unique(uniqueGift):
        return "\(uniqueGift.title) #\(uniqueGift.number)"
    case let .generic(generic):
        let title = generic.title ?? RGAppStrings.FakeGifts.List.giftTitle
        if let number = number {
            return "\(title) #\(number)"
        }
        return title
    }
}

private let rgFakeGiftDateFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateStyle = .medium
    formatter.timeStyle = .short
    return formatter
}()

/// Main thread only (the formatter is shared by the screens).
func rgFakeGiftDateString(_ date: Int32) -> String {
    assert(Thread.isMainThread)
    rgFakeGiftDateFormatter.locale = Locale(identifier: RGLocalization.shared.languageCode)
    return rgFakeGiftDateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(date)))
}

func rgMakeFakeGiftsListScreen(context: AccountContext) -> ViewController {
    let accountPeerId = context.account.peerId
    weak var controllerRef: ItemListController?

    let model = combineLatest(queue: .mainQueue(), RGFakeGiftsStore.shared.recordsSignal(accountPeerId: accountPeerId), RGLocalization.shared.languageCodeSignal)
    |> map { records, _ -> RGPEScreenModel in
        var model = RGPEScreenModel(title: RGAppStrings.FakeGifts.List.title)
        var rows: [RGPERow] = [RGPERow(id: "header", kind: .header(RGAppStrings.FakeGifts.List.header))]
        if records.isEmpty {
            rows.append(RGPERow(id: "empty", kind: .info(RGAppStrings.FakeGifts.List.empty)))
        }
        for record in records {
            var label = rgFakeGiftDateString(record.date)
            if record.pinnedToTop {
                label = RGAppStrings.FakeGifts.List.pinned + " · " + label
            } else if !record.savedToProfile {
                label = RGAppStrings.FakeGifts.List.hidden + " · " + label
            }
            let id = "gift\(record.localId)"
            rows.append(RGPERow(id: id, kind: .disclosure(title: rgFakeGiftTitle(record.gift, number: record.number), label: label, icon: nil, enabled: true)))
            let localId = record.localId
            model.tap[id] = {
                controllerRef?.push(rgMakeFakeGiftEditor(context: context, localId: localId))
            }
        }
        rows.append(RGPERow(id: "footer", kind: .footer(RGAppStrings.FakeGifts.List.footer)))
        model.sections.append(rows)
        if !records.isEmpty {
            model.sections.append([RGPERow(id: "deleteAll", kind: .action(title: RGAppStrings.FakeGifts.List.deleteAll, destructive: true, enabled: true))])
            model.tap["deleteAll"] = {
                rgPEConfirmDestructive(context: context, from: controllerRef, title: RGAppStrings.FakeGifts.List.deleteAllTitle, text: RGAppStrings.FakeGifts.List.deleteAllText, confirm: RGAppStrings.FakeGifts.List.deleteAllConfirm, action: {
                    RGFakeGiftsStore.shared.removeAll(accountPeerId: accountPeerId)
                })
            }
        }
        return model
    }
    let controller = rgPEMakeListController(context: context, model: model)
    controllerRef = controller
    return controller
}

/// The editor works on a draft; "Done" writes it once.
func rgMakeFakeGiftEditor(context: AccountContext, localId: Int64) -> ViewController {
    let accountPeerId = context.account.peerId
    weak var controllerRef: ItemListController?

    guard let initial = RGFakeGiftsStore.shared.records(accountPeerId: accountPeerId).first(where: { $0.localId == localId }) else {
        return rgMakeFakeGiftsListScreen(context: context)
    }
    let draft = ValuePromise<RGFakeGiftRecord>(initial, ignoreRepeated: true)
    let draftValue = Atomic<RGFakeGiftRecord>(value: initial)
    let updateDraft: ((inout RGFakeGiftRecord) -> Void) -> Void = { transform in
        var value = draftValue.with { $0 }
        transform(&value)
        let _ = draftValue.swap(value)
        draft.set(value)
    }

    let sender: Signal<EnginePeer?, NoError> = draft.get()
    |> map { record -> EnginePeer.Id? in
        return record.fromPeer.map(PeerId.init(rgKey:))
    }
    |> distinctUntilChanged
    |> mapToSignal { peerId -> Signal<EnginePeer?, NoError> in
        guard let peerId = peerId else {
            return .single(nil)
        }
        return context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
    }

    let model = combineLatest(queue: .mainQueue(), draft.get(), sender, RGLocalization.shared.languageCodeSignal)
    |> map { record, senderPeer, _ -> RGPEScreenModel in
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        var model = RGPEScreenModel(title: rgFakeGiftTitle(record.gift, number: record.number))

        let senderLabel: String
        if record.nameHidden {
            senderLabel = RGAppStrings.FakeGifts.Editor.anonymous
        } else if let senderPeer = senderPeer {
            senderLabel = senderPeer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
        } else {
            senderLabel = RGAppStrings.FakeGifts.Editor.noSender
        }
        model.sections.append([
            RGPERow(id: "senderHeader", kind: .header(RGAppStrings.FakeGifts.Editor.senderHeader)),
            RGPERow(id: "sender", kind: .peer(title: RGAppStrings.FakeGifts.Editor.sender, label: senderLabel, peer: record.nameHidden ? nil : senderPeer))
        ])
        model.tap["sender"] = {
            rgPEPresentActionSheet(context: context, from: controllerRef, buttons: [
                (title: RGAppStrings.FakeGifts.Editor.chooseSender, isDestructive: false, action: {
                    let picker = context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: context, filter: [.excludeSecretChats, .doNotSearchMessages], hasContactSelector: true, title: RGAppStrings.FakeGifts.Editor.chooseSender))
                    picker.peerSelected = { [weak picker] peer, _ in
                        updateDraft { record in
                            record.fromPeer = peer.id.rgKey
                            record.nameHidden = false
                        }
                        picker?.dismiss()
                    }
                    controllerRef?.push(picker)
                }),
                (title: RGAppStrings.FakeGifts.Editor.anonymous, isDestructive: false, action: {
                    updateDraft { record in
                        record.nameHidden = true
                    }
                }),
                (title: RGAppStrings.FakeGifts.Editor.noSender, isDestructive: false, action: {
                    updateDraft { record in
                        record.fromPeer = nil
                        record.nameHidden = false
                    }
                })
            ])
        }

        model.sections.append([
            RGPERow(id: "captionHeader", kind: .header(RGAppStrings.FakeGifts.Editor.captionHeader)),
            RGPERow(id: "caption", kind: .multilineInput(text: record.text ?? "", placeholder: RGAppStrings.FakeGifts.Editor.captionPlaceholder))
        ])
        model.text["caption"] = { text in
            updateDraft { record in
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if record.text != text {
                    // A typed caption has no entities of its own.
                    record.entities = nil
                }
                record.text = trimmed.isEmpty ? nil : text
            }
        }

        model.sections.append([
            RGPERow(id: "dateHeader", kind: .header(RGAppStrings.FakeGifts.Editor.dateHeader)),
            RGPERow(id: "date", kind: .disclosure(title: RGAppStrings.FakeGifts.Editor.date, label: rgFakeGiftDateString(record.date), icon: nil, enabled: true))
        ])
        model.tap["date"] = {
            let now = Int32(Date().timeIntervalSince1970)
            let day: Int32 = 24 * 60 * 60
            let presets: [(String, Int32)] = [
                (RGAppStrings.FakeGifts.Editor.dateNow, now),
                (RGAppStrings.FakeGifts.Editor.dateYesterday, now - day),
                (RGAppStrings.FakeGifts.Editor.dateWeek, now - 7 * day),
                (RGAppStrings.FakeGifts.Editor.dateMonth, now - 30 * day),
                (RGAppStrings.FakeGifts.Editor.dateYear, now - 365 * day)
            ]
            rgPEPresentActionSheet(context: context, from: controllerRef, buttons: presets.map { preset in
                return (title: preset.0, isDestructive: false, action: {
                    updateDraft { record in
                        record.date = preset.1
                    }
                })
            })
        }

        model.sections.append([
            RGPERow(id: "shown", kind: .toggle(title: RGAppStrings.FakeGifts.Editor.shown, value: record.savedToProfile, enabled: true)),
            RGPERow(id: "pinned", kind: .toggle(title: RGAppStrings.FakeGifts.Editor.pinned, value: record.pinnedToTop, enabled: true)),
            RGPERow(id: "flagsFooter", kind: .footer(RGAppStrings.FakeGifts.Editor.flagsFooter))
        ])
        model.toggle["shown"] = { value in
            updateDraft { record in
                record.savedToProfile = value
                if !value {
                    record.pinnedToTop = false
                }
            }
        }
        model.toggle["pinned"] = { value in
            updateDraft { record in
                record.pinnedToTop = value
                if value {
                    record.savedToProfile = true
                }
            }
        }

        model.sections.append([RGPERow(id: "delete", kind: .action(title: RGAppStrings.FakeGifts.Editor.delete, destructive: true, enabled: true))])
        model.tap["delete"] = {
            rgPEConfirmDestructive(context: context, from: controllerRef, title: RGAppStrings.FakeGifts.Editor.deleteTitle, text: RGAppStrings.FakeGifts.Editor.deleteText, confirm: RGAppStrings.FakeGifts.Editor.delete, action: {
                RGFakeGiftsStore.shared.remove(accountPeerId: accountPeerId, localId: localId)
                controllerRef?.dismiss()
            })
        }

        model.rightButton = (title: presentationData.strings.Common_Done, enabled: true, action: {
            let value = draftValue.with { $0 }
            RGFakeGiftsStore.shared.update(accountPeerId: accountPeerId, localId: localId, { record in
                record = value
            })
            controllerRef?.dismiss()
        })
        return model
    }
    let controller = rgPEMakeListController(context: context, model: model)
    controllerRef = controller
    return controller
}
