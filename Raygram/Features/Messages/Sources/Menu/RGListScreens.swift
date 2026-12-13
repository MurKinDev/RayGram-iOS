import Foundation
import UIKit
import Display
import Postbox
import SwiftSignalKit
import TelegramCore
import AccountContext
import PresentationDataUtils
import PromptUI
import RGCore
import RGSettingsMenu
import RGFeaturesShared

// MARK: - Replacement rules

/// One rule set (the old visible and hidden systems are merged). A rule is added or edited with
/// two prompts; the setting is written once per completed edit, never per keystroke.
func rgMakeReplacementRulesScreen(menuContext: RGMenuContext) -> ViewController {
    let context = menuContext.context
    func edit(index: Int?) {
        let rules = RGOutgoingPipeline.replacementRules.value
        let current = index.flatMap { $0 < rules.count ? rules[$0] : nil }
        menuContext.present(promptController(context: context, text: RGAppStrings.Sending.Rules.sourcePrompt, value: current?.source, characterLimit: 128, apply: { source in
            guard let source = source?.trimmingCharacters(in: .whitespacesAndNewlines), !source.isEmpty else {
                return
            }
            menuContext.present(promptController(context: context, text: RGAppStrings.Sending.Rules.replacementPrompt, value: current?.replacement, characterLimit: 512, apply: { replacement in
                guard let replacement else {
                    return
                }
                var updated = RGOutgoingPipeline.replacementRules.value
                let rule = RGTextReplacementRule(source: source, replacement: replacement)
                if let index, index < updated.count {
                    updated[index] = rule
                } else {
                    updated.removeAll(where: { $0.source.lowercased() == source.lowercased() })
                    updated.append(rule)
                }
                RGOutgoingPipeline.replacementRules.set(updated)
            }))
        }))
    }
    return rgMakeEditableListScreen(context: context, content: {
        let items = RGOutgoingPipeline.replacementRules.value.enumerated().map { index, rule in
            return RGEditableListItem(id: "\(index)", title: rule.source + " → " + rule.replacement)
        }
        return RGEditableListContent(title: RGAppStrings.Sending.Rules.title, addTitle: RGAppStrings.Sending.Rules.add, emptyText: RGAppStrings.Sending.Rules.empty, footer: RGAppStrings.Sending.Rules.footer, items: items)
    }, add: {
        edit(index: nil)
    }, select: { id in
        guard let index = Int(id) else {
            return
        }
        rgPresentActionSheet(context: context, title: nil, actions: [
            (RGAppStrings.Sending.Rules.edit, false, {
                edit(index: index)
            }),
            (RGAppStrings.Sending.Rules.delete, true, {
                var updated = RGOutgoingPipeline.replacementRules.value
                if index < updated.count {
                    updated.remove(at: index)
                    RGOutgoingPipeline.replacementRules.set(updated)
                }
            })
        ], present: { menuContext.present($0) })
    })
}

// MARK: - Keyword filter

func rgMakeKeywordsScreen(menuContext: RGMenuContext) -> ViewController {
    let context = menuContext.context
    return rgMakeEditableListScreen(context: context, content: {
        let items = RGMessagesSettings.keywords.value.enumerated().map { index, word in
            return RGEditableListItem(id: "\(index)", title: word)
        }
        return RGEditableListContent(title: RGAppStrings.Chats.Keywords.title, addTitle: RGAppStrings.Chats.Keywords.add, emptyText: RGAppStrings.Chats.Keywords.empty, footer: RGAppStrings.Chats.Keywords.footer, items: items)
    }, add: {
        menuContext.present(promptController(context: context, text: RGAppStrings.Chats.Keywords.prompt, value: nil, characterLimit: 128, apply: { value in
            guard let word = value?.trimmingCharacters(in: .whitespacesAndNewlines), !word.isEmpty else {
                return
            }
            var words = RGMessagesSettings.keywords.value
            if !words.contains(where: { $0.caseInsensitiveCompare(word) == .orderedSame }) {
                words.append(word)
                RGMessagesSettings.keywords.set(words)
            }
        }))
    }, select: { id in
        guard let index = Int(id) else {
            return
        }
        rgPresentActionSheet(context: context, title: nil, actions: [
            (RGAppStrings.Chats.Keywords.delete, true, {
                var words = RGMessagesSettings.keywords.value
                if index < words.count {
                    words.remove(at: index)
                    RGMessagesSettings.keywords.set(words)
                }
            })
        ], present: { menuContext.present($0) })
    })
}

// MARK: - Peers of the account (local creator mode, notification exceptions)

/// Peers for a list screen: loaded once per set of keys, the list rebuilds when they arrive.
private final class RGPeerTitles {
    private(set) var peers: [RGPeerKey: EnginePeer] = [:]
    private let updated = ValuePromise<Int>(0, ignoreRepeated: false)
    private var counter = 0
    private var requested = Set<RGPeerKey>()

    var signal: Signal<Void, NoError> {
        return self.updated.get() |> map { _ in Void() }
    }

    func load(_ keys: [RGPeerKey], context: AccountContext) {
        let missing = keys.filter { !self.requested.contains($0) }
        if missing.isEmpty {
            return
        }
        for key in missing {
            self.requested.insert(key)
        }
        let _ = (context.engine.data.get(EngineDataMap(missing.map { TelegramEngine.EngineData.Item.Peer.Peer(id: PeerId(rgKey: $0)) }))
        |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let self else {
                return
            }
            for (peerId, peer) in result {
                if let peer {
                    self.peers[peerId.rgKey] = peer
                }
            }
            self.counter += 1
            self.updated.set(self.counter)
        })
    }
}

func rgMakeLocalCreatorScreen(menuContext: RGMenuContext) -> ViewController {
    let context = menuContext.context
    let accountId = menuContext.accountID
    let titles = RGPeerTitles()
    return rgMakeEditableListScreen(context: context, extra: titles.signal, content: {
        let keys = RGMessagesSettings.localCreatorChannels.value(for: accountId).sorted()
        titles.load(keys, context: context)
        let items = keys.map { key -> RGEditableListItem in
            let peer = titles.peers[key]
            return RGEditableListItem(id: key.stringValue, title: peer?.debugDisplayTitle ?? key.stringValue, peer: peer)
        }
        return RGEditableListContent(title: RGAppStrings.Chats.LocalCreator.title, addTitle: nil, emptyText: RGAppStrings.Chats.LocalCreator.empty, footer: RGAppStrings.Chats.LocalCreator.footer, items: items)
    }, add: nil, select: { id in
        guard let key = RGPeerKey(string: id) else {
            return
        }
        rgPresentActionSheet(context: context, title: nil, actions: [
            (RGAppStrings.Chats.LocalCreator.disable, true, {
                RGLocalCreatorMode.setLocalMode(false, peerId: PeerId(rgKey: key), accountId: accountId)
            })
        ], present: { menuContext.present($0) })
    })
}

/// Per-chat exceptions of SG-H1 (the old client read them in the extension, nothing wrote them).
enum RGNotificationExceptions {
    static func peerKeys(accountId: RGAccountID) -> [RGPeerKey] {
        let pinned = RGMessagesSettings.pinnedNotificationExceptions.value(for: accountId)
        let mentions = RGMessagesSettings.mentionNotificationExceptions.value(for: accountId)
        var keys = Set<RGPeerKey>()
        for key in pinned.keys {
            if let value = RGPeerKey(string: key) {
                keys.insert(value)
            }
        }
        for key in mentions.keys {
            if let value = RGPeerKey(string: key) {
                keys.insert(value)
            }
        }
        return keys.sorted()
    }

    static func modeTitle(_ value: String?) -> String {
        guard let value, let mode = RGNotificationDeliveryMode(rawValue: value) else {
            return RGAppStrings.Notifications.Exceptions.general
        }
        switch mode {
        case .standard:
            return RGAppStrings.Notifications.Menu.modeStandard
        case .silent:
            return RGAppStrings.Notifications.Menu.modeSilent
        case .disabled:
            return RGAppStrings.Notifications.Menu.modeDisabled
        }
    }

    static func set(_ mode: RGNotificationDeliveryMode?, kind: RGNotificationFilter.Kind, peer: RGPeerKey, accountId: RGAccountID) {
        let setting: RGAccountSetting<[String: String]>
        switch kind {
        case .pinnedMessage:
            setting = RGMessagesSettings.pinnedNotificationExceptions
        case .mentionOrReply:
            setting = RGMessagesSettings.mentionNotificationExceptions
        }
        var values = setting.value(for: accountId)
        values[peer.stringValue] = mode?.rawValue
        setting.set(values, for: accountId)
    }

    static func chooseMode(kind: RGNotificationFilter.Kind, peer: RGPeerKey, accountId: RGAccountID, menuContext: RGMenuContext) {
        let title = kind == .pinnedMessage ? RGAppStrings.Notifications.Menu.pinned : RGAppStrings.Notifications.Menu.mentions
        rgPresentActionSheet(context: menuContext.context, title: title, actions: [
            (RGAppStrings.Notifications.Exceptions.general, false, {
                RGNotificationExceptions.set(nil, kind: kind, peer: peer, accountId: accountId)
            }),
            (RGAppStrings.Notifications.Menu.modeStandard, false, {
                RGNotificationExceptions.set(.standard, kind: kind, peer: peer, accountId: accountId)
            }),
            (RGAppStrings.Notifications.Menu.modeSilent, false, {
                RGNotificationExceptions.set(.silent, kind: kind, peer: peer, accountId: accountId)
            }),
            (RGAppStrings.Notifications.Menu.modeDisabled, false, {
                RGNotificationExceptions.set(.disabled, kind: kind, peer: peer, accountId: accountId)
            })
        ], present: { menuContext.present($0) })
    }
}

func rgMakeNotificationExceptionsScreen(menuContext: RGMenuContext) -> ViewController {
    let context = menuContext.context
    let accountId = menuContext.accountID
    let titles = RGPeerTitles()
    let edit: (RGPeerKey) -> Void = { key in
        rgPresentActionSheet(context: context, title: nil, actions: [
            (RGAppStrings.Notifications.Menu.pinned, false, {
                RGNotificationExceptions.chooseMode(kind: .pinnedMessage, peer: key, accountId: accountId, menuContext: menuContext)
            }),
            (RGAppStrings.Notifications.Menu.mentions, false, {
                RGNotificationExceptions.chooseMode(kind: .mentionOrReply, peer: key, accountId: accountId, menuContext: menuContext)
            }),
            (RGAppStrings.Notifications.Exceptions.remove, true, {
                RGNotificationExceptions.set(nil, kind: .pinnedMessage, peer: key, accountId: accountId)
                RGNotificationExceptions.set(nil, kind: .mentionOrReply, peer: key, accountId: accountId)
            })
        ], present: { menuContext.present($0) })
    }
    return rgMakeEditableListScreen(context: context, extra: titles.signal, content: {
        let keys = RGNotificationExceptions.peerKeys(accountId: accountId)
        titles.load(keys, context: context)
        let pinned = RGMessagesSettings.pinnedNotificationExceptions.value(for: accountId)
        let mentions = RGMessagesSettings.mentionNotificationExceptions.value(for: accountId)
        let items = keys.map { key -> RGEditableListItem in
            let peer = titles.peers[key]
            let label = RGAppStrings.Notifications.Exceptions.pinnedValue(mode: RGNotificationExceptions.modeTitle(pinned[key.stringValue])) + " · " + RGAppStrings.Notifications.Exceptions.mentionsValue(mode: RGNotificationExceptions.modeTitle(mentions[key.stringValue]))
            return RGEditableListItem(id: key.stringValue, title: peer?.debugDisplayTitle ?? key.stringValue, label: label, peer: peer)
        }
        return RGEditableListContent(title: RGAppStrings.Notifications.Exceptions.title, addTitle: RGAppStrings.Notifications.Exceptions.add, emptyText: RGAppStrings.Notifications.Exceptions.empty, footer: RGAppStrings.Notifications.Menu.footer, items: items)
    }, add: {
        guard let navigationController = menuContext.navigationController else {
            return
        }
        let controller = context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: context, filter: [.excludeSecretChats, .doNotSearchMessages], hasFilters: true, hasContactSelector: false))
        controller.peerSelected = { [weak controller] peer, _ in
            controller?.dismiss()
            edit(peer.id.rgKey)
        }
        navigationController.pushViewController(controller)
    }, select: { id in
        if let key = RGPeerKey(string: id) {
            edit(key)
        }
    })
}
