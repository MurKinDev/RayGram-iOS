// The small «when?» badge after the subtitle of a profile header (PeerInfoHeaderNode): Telegram shows it
// for a user whose last seen is hidden and opens the Premium screen. A feature may show the same badge
// with its own action (in Settings, while ghost mode hides the account's online).
// Call site: `PeerInfoHeaderNode.update(...)`, where Telegram decides about its own badge.

import Foundation
import UIKit
import Display
import TelegramCore
import AccountContext
import RGCore

public struct RGPeerInfoStatusBadgeRequest {
    public let context: AccountContext
    public let peer: EnginePeer
    public let isSettings: Bool

    public init(context: AccountContext, peer: EnginePeer, isSettings: Bool) {
        self.context = context
        self.peer = peer
        self.isSettings = isSettings
    }
}

/// What a tap on a feature's badge does: `sourceView` is the badge, `controller` the profile screen.
public typealias RGPeerInfoStatusBadgeAction = (_ sourceView: UIView, _ controller: ViewController?) -> Void

public enum RGPeerInfoStatusBadgeHooks {
    /// Policy (first non-nil wins): show Telegram's «when?» badge with this action instead of Telegram's.
    /// Asked on every header layout (scroll frames, main thread): answer from settings snapshots only.
    public static let action = RGHookPoint<(RGPeerInfoStatusBadgeRequest) -> RGPeerInfoStatusBadgeAction?>("peerInfo.statusBadgeAction")

    /// The features' action for a header, nil = Telegram's own decision. `request` is built only with handlers.
    public static func badgeAction(_ request: @autoclosure () -> RGPeerInfoStatusBadgeRequest?) -> RGPeerInfoStatusBadgeAction? {
        if RGPeerInfoStatusBadgeHooks.action.isEmpty {
            return nil
        }
        guard let value = request() else {
            return nil
        }
        for handler in RGPeerInfoStatusBadgeHooks.action.handlers {
            if let result = handler(value) {
                return result
            }
        }
        return nil
    }
}
