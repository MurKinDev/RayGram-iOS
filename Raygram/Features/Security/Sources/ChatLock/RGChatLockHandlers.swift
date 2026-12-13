import Foundation
import UIKit
import SwiftSignalKit
import Postbox
import Display
import TelegramCore
import TelegramPresentationData
import AccountContext
import ContextUI
import AppBundle
import ChatListUI
import RGCore
import RGHooks
import RGFeaturesShared

/// Where «Пароль на чаты» (and the chats of a locked secret folder) reach into Telegram — through the
/// points, not through eleven edits of the chat screen:
/// - opening a chat (`openChat`) asks first; a peek or a chat screen reached any other way is covered
///   (`lifecycle`) and asks when it appears; reading stops while the cover is up;
/// - the chat list row shows «Чат защищён» instead of the text, no thumbnails, no author line;
/// - the search leaves the chat's messages out (every tab);
/// - pushes, banners, the widget and Siri — `RGChatProtection` in RGFeaturesShared;
/// - the profile's «…» menu protects / unprotects one chat (unprotecting asks first).
enum RGChatLockHandlers {
    static func register() {
        let lock = RGChatLock.shared

        RGChatScreenHooks.openChat.register({ params, proceed in
            return lock.interceptOpen(params, proceed: proceed)
        }, order: -100)
        RGChatScreenHooks.lifecycle.register({ event, screen in
            lock.screenEvent(event, screen: screen)
        })

        // Lists: first, so that no other preview handler shows the text of a protected chat.
        RGChatListHooks.previewText.register({ row in
            guard RGChatLockHandlers.hidesRow(row) else {
                return nil
            }
            let fontSize = row.context.sharedContext.currentPresentationData.with { $0 }.listsFontSize.itemListBaseFontSize
            return NSAttributedString(string: RGAppStrings.Security.ChatLock.previewText, font: Font.regular(floor(fontSize * 15.0 / 17.0)), textColor: row.theme.chatList.messageTextColor)
        }, order: -1000)
        RGChatListHooks.hidesMediaPreview.register({ row in
            return RGChatLockHandlers.hidesRow(row)
        })
        RGChatListHooks.hidesLastMessageAuthor.register({ row in
            return RGChatLockHandlers.hidesRow(row)
        })
        RGChatListHooks.hidesSearchMessages.register({ context, message in
            return lock.hidesContentInLists(account: context.account.id.rg, peerId: message.id.peerId)
        })
        // Rows of chats whose protection or folder lock changed are laid out again (the set changes
        // rarely: a chat added to / removed from the list, the folder opened / locked).
        RGChatListHooks.accessoryPeers.register({ context in
            return RGChatLockHandlers.relayoutPeers(context: context)
        })

        RGPeerInfoHooks.menuItems.register({ info in
            return RGChatLockHandlers.profileMenuItems(info)
        })
        // A profile opened outside the chat: its shared media stay covered until the check.
        RGProfileMediaLock.register()
    }

    private static func hidesRow(_ row: RGChatListRowContext) -> Bool {
        guard let peer = row.peer else {
            return false
        }
        let lock = RGChatLock.shared
        lock.notePeer(peer)
        return lock.hidesContentInLists(account: row.context.account.id.rg, peerId: peer.id)
    }

    private static func relayoutPeers(context: AccountContext) -> Signal<Set<EnginePeer.Id>, NoError> {
        let account = context.account.id.rg
        return combineLatest(
            RGSecuritySharedSettings.chatLockEnabled.signal,
            RGSecuritySharedSettings.chatLockPeers.signal(for: account),
            RGSecuritySharedSettings.secretFolderPeers.signal(for: account),
            RGSecretFolder.shared.unlockedSignal(account: account)
        )
        |> map { enabled, peers, folderPeers, folderUnlocked -> Set<EnginePeer.Id> in
            var result = Set<EnginePeer.Id>()
            if enabled {
                for key in peers {
                    result.insert(PeerId(rgKey: key))
                }
            }
            if !folderUnlocked {
                for key in folderPeers {
                    result.insert(PeerId(rgKey: key))
                }
            }
            return result
        }
        |> distinctUntilChanged
    }

    // MARK: Profile menu

    private static func profileMenuItems(_ info: RGPeerInfoContext) -> [ContextMenuItem] {
        guard !info.isSettings, RGSecuritySharedSettings.chatLockEnabled.value, !RGSecuritySharedSettings.chatLockAllChats.value else {
            return []
        }
        let peerId = info.chatPeer?.id ?? info.peer.id
        if peerId == info.context.account.peerId || !RGChatProtection.isLockable(peerId) {
            return []
        }
        let context = info.context
        let account = context.account.id.rg
        let key = peerId.rgKey
        let isProtected = RGSecuritySharedSettings.chatLockPeers.value(for: account).contains(key)
        let title = isProtected ? RGAppStrings.Security.ChatLock.unprotectChat : RGAppStrings.Security.ChatLock.protectChat
        return [.action(ContextMenuActionItem(text: title, icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Lock"), color: theme.contextMenu.primaryColor)
        }, action: { _, f in
            f(.default)
            let apply: () -> Void = {
                var peers = RGSecuritySharedSettings.chatLockPeers.value(for: account)
                if isProtected {
                    peers.remove(key)
                } else {
                    peers.insert(key)
                }
                RGSecuritySharedSettings.chatLockPeers.set(peers, for: account)
            }
            if isProtected {
                // Taking a chat out of the protection is what an intruder would do: ask first.
                RGLocalAuthGate.shared.authenticate(context: context, reason: RGAppStrings.Security.Auth.reasonSettings, completion: { granted in
                    if granted {
                        apply()
                    }
                })
            } else {
                apply()
            }
        }))]
    }
}
