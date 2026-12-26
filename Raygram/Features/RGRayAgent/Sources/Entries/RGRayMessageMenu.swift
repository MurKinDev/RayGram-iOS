import Foundation
import UIKit
import Display
import Postbox
import TelegramCore
import TelegramPresentationData
import AccountContext
import ContextUI
import AppBundle
import RGCore
import RGHooks
import RGFeaturesShared
import RayContracts

/// Message-menu entry points into Ray: «Ask Ray» opens the panel for the selected messages, and
/// «Select messages» opens the picker for the current chat.
enum RGRayMessageMenu {
    static func register() {
        RGMessageMenuHooks.items.register({ menuContext in
            return RGRayMessageMenu.items(menuContext)
        }, order: 100)
    }

    private static func items(_ menuContext: RGMessageMenuContext) -> [RGMessageMenuEntry] {
        let context = menuContext.context
        let accountID = context.account.id.rg
        guard RGRaySettings.isEnabled.value(for: accountID),
              let peerId = menuContext.chatLocation.peerId,
              peerId.namespace != Namespaces.Peer.SecretChat,
              !RGRaySettings.excludedPeers.value(for: accountID).contains(peerId.rgKey),
              !RGChatProtection.isProtected(account: accountID, peerId: peerId),
              !menuContext.isCopyProtectionEnabled,
              !menuContext.selectedMessages.isEmpty else {
            return []
        }

        let threadID = menuContext.chatLocation.threadId
        let rayAccountID = RayAccountID(accountID.stringValue)
        let rayPeerID = peerId.toInt64()
        var seen = Set<RayTelegramMessageRef>()
        var refs: [RayTelegramMessageRef] = []
        for message in menuContext.selectedMessages where message.id.peerId == peerId && message.id.namespace == Namespaces.Message.Cloud && !message.isCopyProtected() && !message.containsSecretMedia {
            let ref = RayTelegramMessageRef(
                accountID: rayAccountID,
                peerID: rayPeerID,
                namespace: message.id.namespace,
                messageID: message.id.id,
                threadID: threadID
            )
            if seen.insert(ref).inserted {
                refs.append(ref)
            }
        }
        refs.sort { lhs, rhs in
            if lhs.messageID != rhs.messageID {
                return lhs.messageID < rhs.messageID
            }
            if lhs.namespace != rhs.namespace {
                return lhs.namespace < rhs.namespace
            }
            return lhs.peerID < rhs.peerID
        }

        guard !refs.isEmpty else {
            return []
        }
        let scope = RGRayChatScope(
            accountID: rayAccountID,
            peerID: rayPeerID,
            threadID: threadID,
            selectedMessages: refs
        )

        let askItem = ContextMenuItem.action(ContextMenuActionItem(
            text: RGAppStrings.Ray.Entry.ask,
            icon: rgRayMenuIcon("Chat/Context Menu/Read"),
            action: { _, f in
                f(.default)
                MainActor.assumeIsolated {
                    let presenter = rgRayRootViewController(context)
                    RGRayPanelController.present(context: context, scope: .chat(scope), from: presenter)
                }
            }
        ))

        let selectItem = ContextMenuItem.action(ContextMenuActionItem(
            text: RGAppStrings.Ray.Entry.selectMessagesTitle,
            icon: rgRayMenuIcon("Chat/Context Menu/Select"),
            action: { _, f in
                f(.default)
                MainActor.assumeIsolated {
                    let presenter = rgRayRootViewController(context)
                    RGRayMessagePickerController.present(
                        context: context,
                        accountID: accountID,
                        peerID: rayPeerID,
                        threadID: threadID,
                        from: presenter
                    )
                }
            }
        ))

        return [
            RGMessageMenuEntry(position: .top, item: askItem),
            RGMessageMenuEntry(position: .bottom, item: selectItem)
        ]
    }
}

private func rgRayMenuIcon(_ name: String) -> (PresentationTheme) -> UIImage? {
    return { theme in
        return generateTintedImage(image: UIImage(bundleImageName: name), color: theme.contextMenu.primaryColor)
    }
}

/// The root navigation controller is `TelegramRootController` (a `NavigationController`, not a
/// `ViewController`), so a modal sheet is presented from the top `ViewController` in its stack.
@MainActor
private func rgRayRootViewController(_ context: AccountContext) -> ViewController? {
    guard let root = context.sharedContext.mainWindow?.viewController else {
        return nil
    }
    if let navigationController = root as? NavigationController {
        for controller in navigationController.viewControllers.reversed() {
            if let controller = controller as? ViewController {
                return controller
            }
        }
    }
    if let controller = root as? ViewController {
        return controller
    }
    return nil
}
