import Foundation
import TelegramCore
import RGCore

/// The part of RGMessages that the extensions (notification service, share) also link: settings with
/// `.extensions`, NSE handlers, attribute declarations. Owner: W2-3.
public enum RGMessagesShared {
    /// Called from `RGFeaturesShared.registerForApp()` and `.registerForExtension()`; check
    /// `RGCore.environment?.process` for what only one of them needs.
    public static func register() {
        RGMessagesSettings.declare()
        RGRayOriginTracking.register()
        // The verbatim marker can reach Postbox on paths that skip the outgoing transformer: every
        // process that opens an account must be able to decode it.
        RGMessageAttributeHooks.declareEncodables.register({
            rgDeclareMessagesEncodables()
        })
        // SG-H1 (pinned / mention pushes): the decision is `RGNotificationFilter.decision`.
        RGNotificationServiceHooks.content.register({ content, context in
            guard let mode = RGNotificationFilter.decision(isPinnedMessage: context.isPinnedMessage, isMentionOrReply: context.isMentionOrReply, accountId: context.accountId, peerId: context.peerId) else {
                return
            }
            switch mode {
            case .disabled:
                content.isHidden = true
            case .silent:
                content.isSilent = true
            case .standard:
                break
            }
        })
    }
}
