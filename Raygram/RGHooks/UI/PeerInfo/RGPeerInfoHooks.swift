// Profiles (PeerInfoScreen): the «…» menu, extra info rows (ID, data center, dates), how a phone
// number is shown (fake number, hidden number), the header after layout (badge, GIF background,
// avatar shape), redirecting a profile to another peer. Mapping to PeerInfoScreen's internal
// item types: RGHooks/PeerInfoScreen/.

import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import ContextUI
import RGCore

public struct RGPeerInfoContext {
    public let context: AccountContext
    /// The peer the profile describes (a secret chat's profile describes the user).
    public let peer: EnginePeer
    /// The chat the profile belongs to (the secret chat itself, a channel…).
    public let chatPeer: EnginePeer?
    public let isSettings: Bool
    public weak var controller: ViewController?
    /// The group or channel the profile was opened from (a member's profile opened from a group's
    /// message), if any: for facts about the membership (when they joined).
    public let sourceChatPeerId: EnginePeer.Id?

    public init(context: AccountContext, peer: EnginePeer, chatPeer: EnginePeer?, isSettings: Bool, controller: ViewController?, sourceChatPeerId: EnginePeer.Id? = nil) {
        self.context = context
        self.peer = peer
        self.chatPeer = chatPeer
        self.isSettings = isSettings
        self.controller = controller
        self.sourceChatPeerId = sourceChatPeerId
    }
}

/// A label / value row in a profile's info section.
public struct RGPeerInfoRow {
    public let id: String
    public let label: String
    public let text: String
    public let action: (() -> Void)?
    public let longTapAction: (() -> Void)?

    public init(id: String, label: String, text: String, action: (() -> Void)? = nil, longTapAction: (() -> Void)? = nil) {
        self.id = id
        self.label = label
        self.text = text
        self.action = action
        self.longTapAction = longTapAction
    }
}

public enum RGPhoneDisplay {
    case hidden
    case replaced(String)
}

public struct RGPhoneDisplayRequest {
    public let context: AccountContext
    public let peerId: EnginePeer.Id
    /// The account's own number (Settings, own profile).
    public let isAccountPeer: Bool
    public let phone: String
}

public struct RGPeerInfoHeader {
    public let context: AccountContext
    public let peer: EnginePeer?
    public let isSettings: Bool
    /// The header node (PeerInfoHeaderNode); cast it in the feature module for its public parts.
    public let node: ASDisplayNode
    public let width: CGFloat
    public let height: CGFloat
    public let transition: ContainedViewLayoutTransition
    /// The header's background banner (the colored / gift cover area behind the avatar).
    public let backgroundContainerView: UIView?
    /// The name, drawn twice: the regular (centered) and the expanded-avatar state, in this order.
    /// The name's icons (emoji status, premium, verification) are their subviews, placed after the
    /// text; a mark that goes after them in these views scales and fades with the name.
    public let titleStateViews: [UIView]

    public init(context: AccountContext, peer: EnginePeer?, isSettings: Bool, node: ASDisplayNode, width: CGFloat, height: CGFloat, transition: ContainedViewLayoutTransition, backgroundContainerView: UIView? = nil, titleStateViews: [UIView] = []) {
        self.context = context
        self.peer = peer
        self.isSettings = isSettings
        self.node = node
        self.width = width
        self.height = height
        self.transition = transition
        self.backgroundContainerView = backgroundContainerView
        self.titleStateViews = titleStateViews
    }
}

/// What `RGPeerInfoHooks.titleTrailingInset` is asked.
public struct RGPeerInfoTitleRequest {
    public let context: AccountContext
    public let peer: EnginePeer
    public let isSettings: Bool
    /// Height of the name in its regular (centered) state, pt.
    public let titleHeight: CGFloat

    public init(context: AccountContext, peer: EnginePeer, isSettings: Bool, titleHeight: CGFloat) {
        self.context = context
        self.peer = peer
        self.isSettings = isSettings
        self.titleHeight = titleHeight
    }
}

/// Telegram's own items of a profile a feature may hide.
public enum RGPeerInfoItemKind {
    /// «О себе» of a user, the description of a group or channel.
    case description
    /// «Поделиться контактом» in the «…» menu.
    case shareButton
    /// The star rating («level») badge before the subtitle of a user's profile and of Settings.
    case starRating
}

/// The shared-media area of a profile (the tabs «Медиа», «Файлы», «Ссылки»… and their panes), after
/// its layout. A feature may put its own view over `paneContainer` (e.g. a lock cover); the pane
/// container keeps adding panes later, so such a view must stay on top on every call.
public struct RGPeerInfoPaneLayout {
    public let context: AccountContext
    /// The chat the media belongs to (a secret chat's profile — the secret chat).
    public let peerId: EnginePeer.Id
    public let isSettings: Bool
    /// The profile shows panes now (not editing, the peer has any).
    public let hasPanes: Bool
    /// PeerInfoPaneContainerNode.
    public let paneContainer: ASDisplayNode
    /// The profile screen (its lifetime is the lifetime of anything granted to it).
    public weak var controller: ViewController?

    public init(context: AccountContext, peerId: EnginePeer.Id, isSettings: Bool, hasPanes: Bool, paneContainer: ASDisplayNode, controller: ViewController?) {
        self.context = context
        self.peerId = peerId
        self.isSettings = isSettings
        self.hasPanes = hasPanes
        self.paneContainer = paneContainer
        self.controller = controller
    }
}

public enum RGPeerInfoHooks {
    /// Observer after the shared-media area of a profile is laid out (main thread, every layout of the
    /// profile): W3-4 covers the media of a protected chat until the check passes.
    public static let paneContainerDidLayout = RGHookPoint<(RGPeerInfoPaneLayout) -> Void>("peerInfo.paneContainerDidLayout")

    /// Providers of items appended to the profile's «…» menu.
    public static let menuItems = RGHookPoint<(RGPeerInfoContext) -> [ContextMenuItem]>("peerInfo.menuItems")

    /// Providers of rows appended to the profile's info section.
    public static let infoRows = RGHookPoint<(RGPeerInfoContext) -> [RGPeerInfoRow]>("peerInfo.infoRows")

    /// Policy: how a phone number is shown (profile, Settings header and row).
    public static let displayedPhoneNumber = RGHookPoint<(RGPhoneDisplayRequest) -> RGPhoneDisplay?>("peerInfo.displayedPhoneNumber")

    /// Observer after every header layout (main thread, scroll path: snapshot reads only).
    public static let headerDidLayout = RGHookPoint<(RGPeerInfoHeader) -> Void>("peerInfo.headerDidLayout")

    /// Provider (summed over handlers): room a feature's mark takes after the name and its icons
    /// (width + spacing, pt; 0 = none). The header shifts the centered name by half of it, as it
    /// does for its own icons, so the name with the mark stays centered. Asked on every header
    /// layout (scroll frames, main thread): answer from memory.
    public static let titleTrailingInset = RGHookPoint<(RGPeerInfoTitleRequest) -> CGFloat>("peerInfo.titleTrailingInset")

    /// Policy: open another peer's profile instead of this one («Подмена профиля»).
    public static let redirectPeer = RGHookPoint<(AccountContext, EnginePeer.Id) -> EnginePeer.Id?>("peerInfo.redirectPeer")

    /// Policy (any `true`): hide one of Telegram's own items of a profile.
    public static let hidesItem = RGHookPoint<(RGPeerInfoItemKind, RGPeerInfoContext) -> Bool>("peerInfo.hidesItem")

    /// `context` is built only when a feature hides items.
    public static func hidesItem(_ kind: RGPeerInfoItemKind, context: @autoclosure () -> RGPeerInfoContext?) -> Bool {
        if RGPeerInfoHooks.hidesItem.isEmpty {
            return false
        }
        guard let value = context() else {
            return false
        }
        for handler in RGPeerInfoHooks.hidesItem.handlers {
            if handler(kind, value) {
                return true
            }
        }
        return false
    }

    public static func appendMenuItems(_ items: [ContextMenuItem], context: @autoclosure () -> RGPeerInfoContext) -> [ContextMenuItem] {
        if RGPeerInfoHooks.menuItems.isEmpty {
            return items
        }
        let value = context()
        var extra: [ContextMenuItem] = []
        for handler in RGPeerInfoHooks.menuItems.handlers {
            extra.append(contentsOf: handler(value))
        }
        if extra.isEmpty {
            return items
        }
        if items.isEmpty {
            return extra
        }
        return items + [.separator] + extra
    }

    public static func rows(context: @autoclosure () -> RGPeerInfoContext) -> [RGPeerInfoRow] {
        if RGPeerInfoHooks.infoRows.isEmpty {
            return []
        }
        let value = context()
        var result: [RGPeerInfoRow] = []
        for handler in RGPeerInfoHooks.infoRows.handlers {
            result.append(contentsOf: handler(value))
        }
        return result
    }

    /// The phone to show: nil hides it.
    public static func phone(_ phone: String?, peerId: EnginePeer.Id, context: AccountContext) -> String? {
        guard let phone, !RGPeerInfoHooks.displayedPhoneNumber.isEmpty else {
            return phone
        }
        let request = RGPhoneDisplayRequest(context: context, peerId: peerId, isAccountPeer: peerId == context.account.peerId, phone: phone)
        for handler in RGPeerInfoHooks.displayedPhoneNumber.handlers {
            if let value = handler(request) {
                switch value {
                case .hidden:
                    return nil
                case let .replaced(replacement):
                    return replacement
                }
            }
        }
        return phone
    }

    /// RAY hook target: PeerInfoHeaderNode — the room after the name (0 without handlers).
    public static func resolvedTitleTrailingInset(context: AccountContext, peer: EnginePeer?, isSettings: Bool, titleHeight: CGFloat) -> CGFloat {
        if RGPeerInfoHooks.titleTrailingInset.isEmpty {
            return 0.0
        }
        guard let peer = peer else {
            return 0.0
        }
        let request = RGPeerInfoTitleRequest(context: context, peer: peer, isSettings: isSettings, titleHeight: titleHeight)
        var result: CGFloat = 0.0
        for handler in RGPeerInfoHooks.titleTrailingInset.handlers {
            result += max(0.0, handler(request))
        }
        return result
    }

    public static func notifyHeaderDidLayout(_ header: @autoclosure () -> RGPeerInfoHeader) {
        if RGPeerInfoHooks.headerDidLayout.isEmpty {
            return
        }
        let value = header()
        for handler in RGPeerInfoHooks.headerDidLayout.handlers {
            handler(value)
        }
    }

    public static func redirect(_ peerId: EnginePeer.Id, context: AccountContext) -> EnginePeer.Id {
        for handler in RGPeerInfoHooks.redirectPeer.handlers {
            if let value = handler(context, peerId) {
                return value
            }
        }
        return peerId
    }

    // MARK: - Rows that change after the data does

    /// Re-emits after a feature changed what its rows show without a change of the profile's own data
    /// (main thread): a join date read from the group's cached participants once, a setting switched.
    ///
    /// The v1 profile re-reads the rows' providers when a row asks for a layout (`requestLayout`
    /// through `rgAppendPeerInfoRows`). The v2 page (`ProfileScreenComponent`) draws its rows from the
    /// component's value, which the host compares by identity: a provider that changes its answer must
    /// raise this revision, and the page follows it.
    public static var revision: Signal<Int, NoError> {
        return rgPeerInfoRevisionPromise.get()
    }

    public static func invalidateRows() {
        assert(Thread.isMainThread)
        rgPeerInfoRevisionValue += 1
        rgPeerInfoRevisionPromise.set(rgPeerInfoRevisionValue)
    }

    /// Whether any feature provides rows (`RGPeerInfoHooks.infoRows`): the v2 page then listens to
    /// `revision`.
    public static var providesRows: Bool {
        return !RGPeerInfoHooks.infoRows.isEmpty
    }
}

private let rgPeerInfoRevisionPromise = ValuePromise<Int>(0, ignoreRepeated: true)
private var rgPeerInfoRevisionValue = 0
