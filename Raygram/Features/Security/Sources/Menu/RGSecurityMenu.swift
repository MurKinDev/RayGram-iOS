import Foundation
import UIKit
import SwiftSignalKit
import Postbox
import Display
import TelegramCore
import TelegramPresentationData
import AccountContext
import ItemListUI
import ItemListPeerItem
import LocalizedPeerData
import RGCore
import RGSettingsMenu
import RGFeaturesShared

/// «Безопасность»: «Защита чатов», «Код-пароль», «Аккаунты». «Двойное дно» registers nothing (not
/// ported, owner 2026-10-22), so that tab is not shown. The category, and the export / import / reset
/// of the settings, ask the common check while any protection is on — switching a protection off is
/// what an intruder with an unlocked phone would do.
enum RGSecurityMenu {
    static let chatsSection = RGMenuSectionID("security.chatProtection.chats")
    static let folderSection = RGMenuSectionID("security.chatProtection.folder")
    static let folderListSection = RGMenuSectionID("security.chatProtection.folderList")
    static let moreSection = RGMenuSectionID("security.chatProtection.more")
    static let passcodeOptionsSection = RGMenuSectionID("security.passcode.options")
    static let accountSettingsSection = RGMenuSectionID("security.accounts.settings")

    static func register() {
        RGSecurityMenu.registerAccessGate()
        RGSecurityMenu.registerChatProtection()
        RGSecurityMenu.registerPasscode()
        RGSecurityMenu.registerAccounts()
    }

    // MARK: Access

    /// A protection is on: entering «Безопасность» or exporting / importing / resetting needs the check.
    static func isAnyProtectionOn(account: RGAccountID) -> Bool {
        if RGSecuritySharedSettings.chatLockEnabled.value || RGSecuritySettings.accountSwitchAuth.value || RGSecuritySettings.passcodeLockOnLaunch.value {
            return true
        }
        return RGSecuritySettings.secretFolderId.value(for: account) != 0
    }

    private static let guardedActions: Set<String> = ["menu.export", "menu.import", "menu.reset"]

    private static func registerAccessGate() {
        RGMenuAccessGates.gate.register({ request, proceed in
            let isSecurity = request.path.contains(.category(.security)) && !request.unlocked.contains(.category(.security))
            var isGuardedAction = false
            if case let .action(rowId) = request.target {
                isGuardedAction = RGSecurityMenu.guardedActions.contains(rowId)
            }
            guard isSecurity || isGuardedAction else {
                return false
            }
            if !RGSecurityMenu.isAnyProtectionOn(account: request.context.account.id.rg) {
                return false
            }
            RGLocalAuthGate.shared.authenticate(context: request.context, reason: RGAppStrings.Security.Auth.reasonSettings, completion: { granted in
                if granted {
                    proceed()
                }
            })
            return true
        }, order: 100)
    }

    // MARK: Защита чатов

    private static func registerChatProtection() {
        let tab = RGMenuTabID.securityChatProtection
        let main = RGMenuSectionID.main(of: tab)
        let enabled: (RGMenuContext) -> Bool = { _ in RGSecuritySharedSettings.chatLockEnabled.value }

        RGMenuRegistry.register(section: RGMenuSectionDescriptor(
            id: RGSecurityMenu.chatsSection,
            screen: .tab(tab),
            order: 250,
            footer: { _ in RGAppStrings.Security.ChatLock.footer },
            isVisible: enabled
        ))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGSecurityMenu.folderSection, screen: .tab(tab), order: 300, header: { RGAppStrings.Security.Folder.header }, footer: { _ in RGAppStrings.Security.Folder.footer }))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGSecurityMenu.folderListSection, screen: .tab(tab), order: 350, header: { RGAppStrings.Security.Folder.chooseHeader }))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGSecurityMenu.moreSection, screen: .tab(tab), order: 400, footer: { _ in RGAppStrings.Security.Screenshot.footer }))

        RGMenuRegistry.register(RGMenuRow(
            id: "security.chatLock.enabled",
            section: main,
            order: 100,
            title: { RGAppStrings.Security.ChatLock.toggle },
            subtitle: { RGAppStrings.Security.ChatLock.toggleInfo },
            kind: .toggle(.global(RGSecuritySharedSettings.chatLockEnabled)),
            searchKeywords: { [RGAppStrings.Security.ChatLock.keywords] }
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "security.chatLock.allChats",
            section: main,
            order: 200,
            title: { RGAppStrings.Security.ChatLock.allChats },
            subtitle: { RGAppStrings.Security.ChatLock.allChatsInfo },
            kind: .toggle(.global(RGSecuritySharedSettings.chatLockAllChats)),
            isVisible: enabled
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "security.chatLock.autolock",
            section: main,
            order: 300,
            title: { RGAppStrings.Security.ChatLock.autolock },
            subtitle: { RGAppStrings.Security.ChatLock.autolockInfo },
            kind: .toggle(.global(RGSecuritySettings.chatLockAutolock)),
            isVisible: enabled
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "security.chatLock.autolockTimeout",
            section: main,
            order: 400,
            title: { RGAppStrings.Security.ChatLock.timeout },
            kind: .choice(.global(RGSecuritySettings.chatLockAutolockTimeout), options: [
                RGMenuChoiceOption(value: "0", title: { RGAppStrings.Security.ChatLock.timeoutImmediately }),
                RGMenuChoiceOption(value: "15", title: { RGAppStrings.Security.ChatLock.timeoutSeconds(count: 15) }),
                RGMenuChoiceOption(value: "30", title: { RGAppStrings.Security.ChatLock.timeoutSeconds(count: 30) }),
                RGMenuChoiceOption(value: "60", title: { RGAppStrings.Security.ChatLock.timeoutMinutes(count: 1) }),
                RGMenuChoiceOption(value: "300", title: { RGAppStrings.Security.ChatLock.timeoutMinutes(count: 5) })
            ]),
            isVisible: { _ in RGSecuritySharedSettings.chatLockEnabled.value && RGSecuritySettings.chatLockAutolock.value }
        ))

        // The chosen chats of the account.
        RGMenuRegistry.register(RGMenuRow(
            id: "security.chatLock.choose",
            section: RGSecurityMenu.chatsSection,
            order: 100,
            title: { RGAppStrings.Security.ChatLock.choose },
            icon: .bundle("Chat/Context Menu/AddUser"),
            kind: .action({ context in
                RGSecurityMenu.presentChatPicker(context)
            }),
            isVisible: { _ in !RGSecuritySharedSettings.chatLockAllChats.value },
            label: { context in
                let count = RGSecuritySharedSettings.chatLockPeers.value(for: context.accountID).count
                return count > 0 ? "\(count)" : nil
            }
        ))
        RGMenuRegistry.register(dynamicRowsIn: RGSecurityMenu.chatsSection, { context in
            return RGSecurityMenu.chatRows(context)
        })

        // Secret folder.
        RGMenuRegistry.register(RGMenuRow(
            id: "security.secretFolder.open",
            section: RGSecurityMenu.folderSection,
            order: 100,
            title: { RGAppStrings.Security.Folder.open },
            icon: .bundle("Chat/Context Menu/Lock"),
            kind: .action({ context in
                RGSecretFolder.shared.open(context)
            }),
            isVisible: { context in RGSecuritySettings.secretFolderId.value(for: context.accountID) != 0 },
            searchKeywords: { [RGAppStrings.Security.Folder.keywords] }
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "security.secretFolder.protectChats",
            section: RGSecurityMenu.folderSection,
            order: 200,
            title: { RGAppStrings.Security.Folder.protectChats },
            subtitle: { RGAppStrings.Security.Folder.protectChatsInfo },
            kind: .toggle(.account(RGSecuritySettings.secretFolderProtectChats)),
            isVisible: { context in RGSecuritySettings.secretFolderId.value(for: context.accountID) != 0 }
        ))
        RGMenuRegistry.register(dynamicRowsIn: RGSecurityMenu.folderListSection, { context in
            return RGSecurityMenu.folderRows(context)
        })

        // Accounts and screenshots.
        RGMenuRegistry.register(RGMenuRow(
            id: "security.accountSwitchAuth",
            section: RGSecurityMenu.moreSection,
            order: 100,
            title: { RGAppStrings.Security.Accounts.switchAuth },
            subtitle: { RGAppStrings.Security.Accounts.switchAuthInfo },
            kind: .toggle(.global(RGSecuritySettings.accountSwitchAuth))
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "security.screenshotPrivacy",
            section: RGSecurityMenu.moreSection,
            order: 200,
            title: { RGAppStrings.Security.Screenshot.toggle },
            subtitle: { RGAppStrings.Security.Screenshot.toggleInfo },
            kind: .toggle(.global(RGSecuritySettings.screenshotPrivacy)),
            searchKeywords: { [RGAppStrings.Security.Screenshot.keywords] }
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "security.screenshotPrivacyChatList",
            section: RGSecurityMenu.moreSection,
            order: 300,
            title: { RGAppStrings.Security.Screenshot.chatList },
            kind: .toggle(.global(RGSecuritySettings.screenshotPrivacyChatList)),
            isVisible: { _ in RGSecuritySettings.screenshotPrivacy.value }
        ))
    }

    /// «Выбрать чаты»: Telegram's chat picker over the chats protected so far.
    private static func presentChatPicker(_ menuContext: RGMenuContext) {
        let context = menuContext.context
        let account = context.account.id.rg
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        var selected = Set<EnginePeer.Id>()
        for key in RGSecuritySharedSettings.chatLockPeers.value(for: account) {
            selected.insert(PeerId(rgKey: key))
        }
        let controller = context.sharedContext.makeContactMultiselectionController(ContactMultiselectionControllerParams(context: context, mode: .chatSelection(ContactMultiselectionControllerMode.ChatSelection(
            title: RGAppStrings.Security.ChatLock.choose,
            searchPlaceholder: presentationData.strings.Common_Search,
            selectedChats: selected,
            additionalCategories: nil,
            chatListFilters: nil
        )), alwaysEnabled: true))
        let _ = (controller.result
        |> take(1)
        |> deliverOnMainQueue).start(next: { [weak controller] result in
            guard case let .result(peerIds, _) = result else {
                controller?.dismiss()
                return
            }
            var keys = Set<RGPeerKey>()
            for peerId in peerIds {
                if case let .peer(value) = peerId {
                    keys.insert(value.rgKey)
                }
            }
            RGSecuritySharedSettings.chatLockPeers.set(keys, for: account)
            controller?.dismiss()
        })
        menuContext.present(controller, arguments: ViewControllerPresentationArguments(presentationAnimation: .modalSheet))
    }

    /// The protected chats of the account, sorted by name; swipe to remove.
    private static func chatRows(_ providerContext: RGMenuContext) -> Signal<[RGMenuRow], NoError> {
        let context = providerContext.context
        let account = context.account.id.rg
        let revealed = ValuePromise<EnginePeer.Id?>(nil, ignoreRepeated: true)
        let peers: Signal<[EnginePeer], NoError> = RGSecuritySharedSettings.chatLockPeers.signal(for: account)
        |> map { keys -> [EnginePeer.Id] in
            return keys.map { PeerId(rgKey: $0) }
        }
        |> mapToSignal { peerIds -> Signal<[EnginePeer], NoError> in
            return context.engine.data.subscribe(EngineDataMap(peerIds.map(TelegramEngine.EngineData.Item.Peer.Peer.init)))
            |> map { map -> [EnginePeer] in
                return map.values.compactMap { $0 }
            }
        }
        return combineLatest(peers, revealed.get(), context.sharedContext.presentationData, RGSecuritySharedSettings.chatLockAllChats.signal)
        |> map { peers, revealedPeerId, presentationData, allChats -> [RGMenuRow] in
            if allChats {
                return []
            }
            let sorted = peers.sorted(by: { lhs, rhs in
                let lhsTitle = lhs.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
                let rhsTitle = rhs.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
                return lhsTitle.localizedCaseInsensitiveCompare(rhsTitle) == .orderedAscending
            })
            var rows: [RGMenuRow] = []
            for (index, peer) in sorted.enumerated() {
                let peerId = peer.id
                let isRevealed = revealedPeerId == peerId
                rows.append(RGMenuRow(id: "security.chatLock.peer.\(peerId.rgKey.stringValue)", section: RGSecurityMenu.chatsSection, order: 1000 + index, title: { "" }, kind: .custom({ rowContext in
                    let presentationData = rowContext.presentationData
                    let remove: (EnginePeer.Id) -> Void = { peerId in
                        var keys = RGSecuritySharedSettings.chatLockPeers.value(for: account)
                        keys.remove(peerId.rgKey)
                        RGSecuritySharedSettings.chatLockPeers.set(keys, for: account)
                    }
                    return ItemListPeerItem(presentationData: rowContext.itemListPresentationData, systemStyle: .glass, dateTimeFormat: presentationData.dateTimeFormat, nameDisplayOrder: presentationData.nameDisplayOrder, context: rowContext.context, peer: peer, presence: nil, text: .none, label: .none, editing: ItemListPeerItemEditing(editable: true, editing: false, revealed: isRevealed), revealOptions: ItemListPeerItemRevealOptions(options: [ItemListPeerItemRevealOption(type: .destructive, title: RGAppStrings.Security.ChatLock.remove, action: {
                        remove(peerId)
                    })]), switchValue: nil, enabled: true, selectable: false, sectionId: rowContext.sectionId, action: nil, setPeerIdWithRevealedOptions: { peerId, fromPeerId in
                        if peerId != nil || fromPeerId != nil {
                            revealed.set(peerId)
                        }
                    }, removePeer: { peerId in
                        remove(peerId)
                    })
                })))
            }
            return rows
        }
    }

    /// The account's folders as a single choice («Нет» first).
    private static func folderRows(_ providerContext: RGMenuContext) -> Signal<[RGMenuRow], NoError> {
        let context = providerContext.context
        let account = context.account.id.rg
        return combineLatest(RGSecretFolder.folderChoices(context: context), RGSecuritySettings.secretFolderId.signal(for: account))
        |> map { folders, selectedId -> [RGMenuRow] in
            var choices: [(Int32, String?)] = [(0, nil)]
            for (id, title) in folders {
                choices.append((id, title))
            }
            var rows: [RGMenuRow] = []
            for (index, choice) in choices.enumerated() {
                let id = choice.0
                let title = choice.1
                let checked = id == selectedId
                rows.append(RGMenuRow(id: "security.secretFolder.choice.\(id)", section: RGSecurityMenu.folderListSection, order: 1000 + index, title: { title ?? RGAppStrings.Security.Folder.none }, kind: .custom({ rowContext in
                    return ItemListCheckboxItem(presentationData: rowContext.itemListPresentationData, systemStyle: .glass, title: title ?? RGAppStrings.Security.Folder.none, style: .left, checked: checked, zeroSeparatorInsets: false, sectionId: rowContext.sectionId, action: {
                        if RGSecuritySettings.secretFolderId.value(for: account) != id {
                            RGSecuritySettings.secretFolderId.set(id, for: account)
                            // A newly chosen folder starts locked.
                            RGSecretFolder.shared.lockAll()
                        }
                    })
                })))
            }
            if folders.isEmpty {
                rows.append(RGMenuRow(id: "security.secretFolder.empty", section: RGSecurityMenu.folderListSection, order: 5000, title: { "" }, kind: .custom({ rowContext in
                    return ItemListTextItem(presentationData: rowContext.itemListPresentationData, text: .plain(RGAppStrings.Security.Folder.noFolders), sectionId: rowContext.sectionId)
                })))
            }
            return rows
        }
    }

    // MARK: Код-пароль

    private static func registerPasscode() {
        let tab = RGMenuTabID.securityPasscode
        let main = RGMenuSectionID.main(of: tab)
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGSecurityMenu.passcodeOptionsSection, screen: .tab(tab), order: 300, footer: { _ in RGAppStrings.Security.Passcode.footer }))

        RGMenuRegistry.register(RGMenuRow(
            id: "security.passcode.open",
            section: main,
            order: 100,
            title: { RGAppStrings.Security.Passcode.open },
            icon: .bundle("Chat/Context Menu/Lock"),
            kind: .action({ context in
                RGPasscodeExtras.openTelegramPasscode(context)
            }),
            searchKeywords: { [RGAppStrings.Security.Passcode.keywords] }
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "security.passcode.lockNow",
            section: main,
            order: 200,
            title: { RGAppStrings.Security.Passcode.lockNow },
            subtitle: { RGAppStrings.Security.Passcode.lockNowInfo },
            kind: .action({ context in
                RGPasscodeExtras.lockNow(context)
            })
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "security.passcode.lockOnLaunch",
            section: RGSecurityMenu.passcodeOptionsSection,
            order: 100,
            title: { RGAppStrings.Security.Passcode.lockOnLaunch },
            subtitle: { RGAppStrings.Security.Passcode.lockOnLaunchInfo },
            kind: .toggle(.global(RGSecuritySettings.passcodeLockOnLaunch))
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "security.passcode.moreAutolockOptions",
            section: RGSecurityMenu.passcodeOptionsSection,
            order: 200,
            title: { RGAppStrings.Security.Passcode.moreAutolock },
            subtitle: { RGAppStrings.Security.Passcode.moreAutolockInfo },
            kind: .toggle(.global(RGSecuritySettings.passcodeMoreAutolockOptions))
        ))
    }

    // MARK: Аккаунты

    private static func registerAccounts() {
        let tab = RGMenuTabID.securityAccounts
        let main = RGMenuSectionID.main(of: tab)
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGSecurityMenu.accountSettingsSection, screen: .tab(tab), order: 300, header: { RGAppStrings.Security.AccountSettings.header }, footer: { _ in RGAppStrings.Security.AccountSettings.footer }))

        RGMenuRegistry.register(RGMenuRow(
            id: "security.accounts.headerButton",
            section: main,
            order: 100,
            title: { RGAppStrings.Security.Accounts.headerButton },
            subtitle: { RGAppStrings.Security.Accounts.headerButtonInfo },
            kind: .toggle(.global(RGSecuritySettings.accountsHeaderButton))
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "security.accounts.copySettings",
            section: RGSecurityMenu.accountSettingsSection,
            order: 100,
            title: { RGAppStrings.Security.AccountSettings.copy },
            icon: .bundle("Chat/Context Menu/Copy"),
            kind: .action({ context in
                RGAccountSettingsCopy.present(context)
            }),
            searchKeywords: { [RGAppStrings.Security.AccountSettings.keywords] }
        ))
    }
}
