import Foundation
import UIKit
import Display
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramPresentationData
import TelegramStringFormatting
import LocalizedPeerData
import AccountContext
import ContextUI
import AppBundle
import UndoUI
import RGCore
import RGHooks
import RGFeaturesShared

/// Toast at the bottom of the current screen.
func rgRayToast(context: AccountContext, text: String) {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    context.sharedContext.mainWindow?.present(UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: text, timeout: nil, customUndoText: nil), elevatedLayout: false, action: { _ in
        return false
    }), on: .root)
}

private func rgRayMenuIcon(_ name: String) -> (PresentationTheme) -> UIImage? {
    return { theme in
        return generateTintedImage(image: UIImage(bundleImageName: name), color: theme.contextMenu.primaryColor)
    }
}

/// «Прочитать» in the menus of messages, stories and media, and the ray-mode items of a profile's
/// «…» menu («Исключения», «Подглядеть онлайн»).
enum RGRayMenuItems {
    static func register() {
        RGMessageMenuHooks.items.register({ menuContext in
            return RGRayMenuItems.messageItems(menuContext)
        }, order: 100)
        RGStoryHooks.menuItems.register({ menuContext in
            return RGRayMenuItems.storyItems(menuContext)
        }, order: 100)
        RGGalleryHooks.menuItems.register({ menuContext in
            return RGRayMenuItems.galleryItems(menuContext)
        }, order: 100)
        RGPeerInfoHooks.menuItems.register({ peerInfoContext in
            return RGRayMenuItems.profileItems(peerInfoContext)
        }, order: 100)
    }

    // MARK: Message

    private static func messageItems(_ menuContext: RGMessageMenuContext) -> [RGMessageMenuEntry] {
        let context = menuContext.context
        let account = context.account.id.rg
        guard let message = menuContext.messages.max(by: { $0.id.id < $1.id.id }), message.flags.contains(.Incoming) else {
            return []
        }
        let peerId = message.id.peerId
        if peerId.namespace == Namespaces.Peer.SecretChat {
            if message.id.namespace != Namespaces.Message.SecretIncoming {
                return []
            }
        } else if message.id.namespace != Namespaces.Message.Cloud {
            return []
        }
        if !RGRayPolicy.hides(.readReceipts, peerId: peerId, account: account) {
            return []
        }
        let threadId = menuContext.chatLocation.threadId
        let key = peerId.rgRayReadKey(threadId: threadId)
        // Known to be read on the server already: nothing to send (no flag threaded through the menu's data).
        if peerId.namespace != Namespaces.Peer.SecretChat, let serverMax = RGRayReadLedger.shared.serverReadMaxId(account: account, key: key), message.id.id <= serverMax {
            return []
        }
        let item = ContextMenuItem.action(ContextMenuActionItem(text: RGAppStrings.RayMode.Action.read, icon: rgRayMenuIcon("Chat/Context Menu/Read"), action: { _, f in
            f(.default)
            let _ = (RGRayMenuItems.read(context: context, message: message, threadId: threadId)
            |> deliverOnMainQueue).start(next: { success in
                rgRayToast(context: context, text: success ? RGAppStrings.RayMode.Action.readDone : RGAppStrings.RayMode.Action.failed)
            })
        }))
        return [RGMessageMenuEntry(position: .top, item: item)]
    }

    /// Reads the chat on the server up to the message (and the message's "listened" mark), then on the
    /// device. The push the local read schedules finds the server ahead and sends nothing.
    static func read(context: AccountContext, message: Message, threadId: Int64?) -> Signal<Bool, NoError> {
        let account = context.account
        let peerId = message.id.peerId
        var contents: Signal<Bool, NoError> = .single(true)
        if message.attributes.contains(where: { $0 is ConsumableContentMessageAttribute }) {
            contents = RGRayExplicitReads.readContents(account: account, peerId: peerId, messageIds: [message.id.id])
        }
        return RGRayExplicitReads.readHistory(account: account, peerId: peerId, threadId: threadId, maxId: message.id.id, maxTimestamp: message.timestamp)
        |> mapToSignal { success -> Signal<Bool, NoError> in
            if !success {
                return .single(false)
            }
            let local: Signal<Never, NoError>
            if threadId == nil {
                local = context.engine.messages.applyMaxReadIndexInteractively(index: message.index) |> ignoreValues
            } else {
                local = .complete()
            }
            return local
            |> mapToSignal { _ -> Signal<Bool, NoError> in
            }
            |> then(contents)
        }
    }

    // MARK: Story

    private static func storyItems(_ menuContext: RGStoryMenuContext) -> [ContextMenuItem] {
        let context = menuContext.context
        let account = context.account.id.rg
        let peerId = menuContext.peer.id
        if peerId == context.account.peerId || !RGRayPolicy.hides(.storyViews, peerId: peerId, account: account) {
            return []
        }
        let storyId = menuContext.storyItem.id
        let isExpired = menuContext.storyItem.expirationTimestamp <= Int32(Date().timeIntervalSince1970)
        return [.action(ContextMenuActionItem(text: RGAppStrings.RayMode.Action.readStory, icon: rgRayMenuIcon("Chat/Context Menu/Eye"), action: { _, f in
            f(.default)
            let _ = (RGRayExplicitReads.readStory(account: context.account, peerId: peerId, storyId: storyId, isExpired: isExpired)
            |> deliverOnMainQueue).start(next: { success in
                rgRayToast(context: context, text: success ? RGAppStrings.RayMode.Action.readStoryDone : RGAppStrings.RayMode.Action.failed)
            })
        }))]
    }

    // MARK: Gallery (self-destructing media)

    private static func galleryItems(_ menuContext: RGGalleryMenuContext) -> [ContextMenuItem] {
        let context = menuContext.context
        let account = context.account.id.rg
        guard let message = menuContext.message, message.flags.contains(.Incoming), message.rgRawContainsSecretMedia else { // raw: kept media opens in the regular gallery (RGRestrictionHooks.secretMediaDisplay)
            return []
        }
        let peerId = message.id.peerId
        // Secret chats report "opened" through their own layer, which an explicit read here can
        // not reach; ray mode keeps that report on the device (`.messageContents`).
        if peerId.namespace == Namespaces.Peer.SecretChat || message.id.namespace != Namespaces.Message.Cloud {
            return []
        }
        if !RGRayPolicy.hides(.readReceipts, peerId: peerId, account: account) {
            return []
        }
        let messageId = message.id
        return [.action(ContextMenuActionItem(text: RGAppStrings.RayMode.Action.readMedia, icon: rgRayMenuIcon("Chat/Context Menu/Eye"), action: { _, f in
            f(.default)
            let _ = (RGRayExplicitReads.readContents(account: context.account, peerId: peerId, messageIds: [messageId.id])
            |> deliverOnMainQueue).start(next: { success in
                rgRayToast(context: context, text: success ? RGAppStrings.RayMode.Action.readMediaDone : RGAppStrings.RayMode.Action.failed)
            })
        }))]
    }

    // MARK: Profile

    private static func profileItems(_ peerInfoContext: RGPeerInfoContext) -> [ContextMenuItem] {
        if peerInfoContext.isSettings {
            return []
        }
        let context = peerInfoContext.context
        let account = context.account.id.rg
        let peer = peerInfoContext.peer
        if peer.id == context.account.peerId {
            return []
        }
        RGRayPeerTraits.shared.learn(peer, account: account)
        var items: [ContextMenuItem] = []

        let explicit = RGRayPolicy.explicitException(for: peer.id, account: account)
        let source = RGRayPolicy.exceptionSource(for: peer.id, account: account)
        if RGRayPolicy.isEnabled(account) || explicit != nil {
            let key = peer.id.rgRayKey
            let navigationController = peerInfoContext.controller?.navigationController as? NavigationController
            switch source {
            case .explicit:
                items.append(.action(ContextMenuActionItem(text: RGAppStrings.RayMode.Profile.editException, icon: rgRayMenuIcon("Chat/Context Menu/Settings"), action: { _, f in
                    f(.default)
                    navigationController?.pushViewController(rgRayExceptionController(context: context, peerId: peer.id))
                })))
                items.append(.action(ContextMenuActionItem(text: RGAppStrings.RayMode.Profile.removeException, textColor: .destructive, icon: { theme in
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Delete"), color: theme.contextMenu.destructiveColor)
                }, action: { _, f in
                    f(.default)
                    rgRayUpdateExceptions(account: account) { exceptions in
                        exceptions.removeValue(forKey: key)
                    }
                    rgRayToast(context: context, text: RGAppStrings.RayMode.Profile.removed)
                })))
            case .type, .folder:
                // Excepted through its type or a folder: «Убрать» pulls this one chat back into ray mode.
                items.append(.action(ContextMenuActionItem(text: RGAppStrings.RayMode.Profile.removeException, icon: rgRayMenuIcon("Chat/Context Menu/EyeLocked"), action: { _, f in
                    f(.default)
                    rgRayUpdateExceptions(account: account) { exceptions in
                        exceptions[key] = .forcedRay
                    }
                    rgRayToast(context: context, text: RGAppStrings.RayMode.Profile.forced)
                })))
            case .forced:
                items.append(.action(ContextMenuActionItem(text: RGAppStrings.RayMode.Profile.restoreException, icon: rgRayMenuIcon("Chat/Context Menu/Eye"), action: { _, f in
                    f(.default)
                    rgRayUpdateExceptions(account: account) { exceptions in
                        exceptions.removeValue(forKey: key)
                    }
                    rgRayToast(context: context, text: RGAppStrings.RayMode.Profile.added)
                })))
            case .none:
                items.append(.action(ContextMenuActionItem(text: RGAppStrings.RayMode.Profile.addException, icon: rgRayMenuIcon("Chat/Context Menu/Eye"), action: { _, f in
                    f(.default)
                    rgRayUpdateExceptions(account: account) { exceptions in
                        exceptions[key] = RGRayException()
                    }
                    rgRayToast(context: context, text: RGAppStrings.RayMode.Profile.added)
                })))
            }
        }

        if case let .user(user) = peer, user.botInfo == nil, !user.flags.contains(.isSupport), !user.isDeleted {
            items.append(.action(ContextMenuActionItem(text: RGAppStrings.RayMode.Profile.peek, icon: rgRayMenuIcon("Chat/Context Menu/Eye"), action: { _, f in
                f(.default)
                let _ = (RGRayPeekOnline.peek(context: context, peerId: user.id)
                |> deliverOnMainQueue).start(next: { result in
                    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                    let name = EnginePeer.user(user).compactDisplayTitle
                    switch result {
                    case let .presence(presence):
                        if let presence = presence {
                            let (status, _) = stringAndActivityForUserPresence(strings: presentationData.strings, dateTimeFormat: presentationData.dateTimeFormat, presence: presence, relativeTo: Int32(Date().timeIntervalSince1970))
                            rgRayToast(context: context, text: RGAppStrings.RayMode.Profile.peekResult(name: name, status: status))
                        } else {
                            rgRayToast(context: context, text: RGAppStrings.RayMode.Profile.peekHidden(name: name))
                        }
                    case .failed:
                        rgRayToast(context: context, text: RGAppStrings.RayMode.Action.failed)
                    }
                })
            })))
        }
        return items
    }
}
