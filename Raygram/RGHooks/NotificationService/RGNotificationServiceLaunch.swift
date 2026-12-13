// Compiled into NotificationServiceExtensionLib (filegroup
// //RayGram/RGHooks:NotificationServiceHookSources). Launch of RayGram in the notification
// service extension and the content point applied to what is handed to the system.

import Foundation
import UserNotifications
import Postbox
import TelegramCore
import RGCore
import RGFeaturesShared

private var rgNotificationServiceStarted = false
private let rgNotificationServiceLock = NSLock()

/// RAY hook target: at the start of every push, before `initializeAccountManagement()` (feature
/// attribute declarations) and before any account is opened. The first call starts RayGram in the
/// process; iOS keeps the process alive and reuses it for the next pushes, so every later call reads
/// the settings files again (chat protection, notification modes, «Удалённые» changed in the app).
func rgNotificationServiceDidStart(appGroupPath: String) {
    rgNotificationServiceLock.lock()
    defer {
        rgNotificationServiceLock.unlock()
    }
    if rgNotificationServiceStarted {
        RGCore.reloadSettings()
        return
    }
    rgNotificationServiceStarted = true
    RGCore.bootstrap(RGCoreEnvironment(appGroupPath: appGroupPath, process: .notificationService))
    // Handlers register on the main thread (RGHookPoint contract); the extension calls this
    // from its handler queue, before anything reads the points.
    if Thread.isMainThread {
        RGFeaturesShared.registerForExtension()
    } else {
        DispatchQueue.main.sync {
            RGFeaturesShared.registerForExtension()
        }
    }
    RGHookRegistry.freeze()
}

// Marks the extension puts into the content's userInfo while it builds it, read back (and
// removed) when the final content is handed to the system. Only set while the point has handlers.
private let rgPinnedMessageKey = "rg.pinnedMessage"
private let rgMentionOrReplyKey = "rg.mentionOrReply"

/// RAY hook target: the payload of a message push (`mention`, `loc-key`), right after the
/// content is created.
func rgMarkNotificationContent(_ userInfo: inout [AnyHashable: Any], payload: [String: Any]) {
    if RGNotificationServiceHooks.content.isEmpty {
        return
    }
    if let mention = payload["mention"] as? String, mention == "1" {
        userInfo[rgMentionOrReplyKey] = true
    }
    if let locKey = payload["loc-key"] as? String, locKey.hasPrefix("PINNED_") {
        userInfo[rgPinnedMessageKey] = true
    }
}

/// RAY hook target: the message fetched for the push is a «pinned» service message.
func rgMarkNotificationContent(_ userInfo: inout [AnyHashable: Any], media: Media?) {
    if RGNotificationServiceHooks.content.isEmpty {
        return
    }
    if let action = media as? TelegramMediaAction, case .pinnedMessageUpdated = action.action {
        userInfo[rgPinnedMessageKey] = true
    }
}

/// What the content point decides about a push before upstream builds the final content.
enum RGNotificationPreparation {
    case unchanged
    /// Deliver nothing (no content is generated, no Siri intent is donated).
    case hidden
    /// Show this text instead of the message: no custom emoji (`attributedBody`), no attachments and
    /// no donated Siri intent, which would all carry the real text.
    case hiddenBody(String)
}

/// RAY hook target: called with upstream's content fields BEFORE `generate()`, which writes the
/// text into `attributedBody` (custom emoji, iOS 18+) and donates an `INSendMessageIntent` with it.
/// `rgNotificationContent` still runs on the generated content (titles, sound, marks).
func rgNotificationPreparation(title: String?, subtitle: String?, body: String?, userInfo: [AnyHashable: Any]) -> RGNotificationPreparation {
    if RGNotificationServiceHooks.content.isEmpty {
        return .unchanged
    }
    let original = RGNotificationContent(title: title ?? "", subtitle: subtitle ?? "", body: body ?? "", threadIdentifier: "", categoryIdentifier: "", isHidden: false, isSilent: false)
    let updated = RGNotificationServiceHooks.transform(original, context: rgNotificationContext(userInfo))
    if updated.isHidden {
        return .hidden
    }
    if updated.hidesAttachments || updated.body != original.body {
        return .hiddenBody(updated.body)
    }
    return .unchanged
}

private func rgNotificationContext(_ userInfo: [AnyHashable: Any]) -> RGNotificationContext {
    var accountId: AccountRecordId?
    if let value = userInfo["accountId"] as? String, let rawValue = Int64(value) {
        accountId = AccountRecordId(rawValue: rawValue)
    }
    var peerId: PeerId?
    if let value = userInfo["peerId"] as? String, let rawValue = Int64(value) {
        peerId = PeerId(rawValue)
    }
    var messageId: MessageId?
    if let peerId, let value = userInfo["msg_id"] as? String, let rawValue = Int32(value) {
        messageId = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: rawValue)
    }
    let isPinnedMessage = (userInfo[rgPinnedMessageKey] as? Bool) ?? false
    let isMentionOrReply = (userInfo[rgMentionOrReplyKey] as? Bool) ?? false
    return RGNotificationContext(accountId: accountId, peerId: peerId, messageId: messageId, isPinnedMessage: isPinnedMessage, isMentionOrReply: isMentionOrReply)
}

/// RAY hook target: the content handed to `contentHandler` (RGNotificationServiceHooks.content).
func rgNotificationContent(_ content: UNNotificationContent) -> UNNotificationContent {
    if RGNotificationServiceHooks.content.isEmpty {
        return content
    }
    let userInfo = content.userInfo
    let hasMarks = userInfo[rgPinnedMessageKey] != nil || userInfo[rgMentionOrReplyKey] != nil
    let original = RGNotificationContent(title: content.title, subtitle: content.subtitle, body: content.body, threadIdentifier: content.threadIdentifier, categoryIdentifier: content.categoryIdentifier, isHidden: false, isSilent: false)
    let updated = RGNotificationServiceHooks.transform(original, context: rgNotificationContext(userInfo))
    if updated == original && !hasMarks {
        return content
    }
    if updated.isHidden {
        return UNNotificationContent()
    }
    guard let mutable = content.mutableCopy() as? UNMutableNotificationContent else {
        return content
    }
    if hasMarks {
        var cleanUserInfo = userInfo
        cleanUserInfo.removeValue(forKey: rgPinnedMessageKey)
        cleanUserInfo.removeValue(forKey: rgMentionOrReplyKey)
        mutable.userInfo = cleanUserInfo
    }
    mutable.title = updated.title
    mutable.subtitle = updated.subtitle
    mutable.body = updated.body
    mutable.threadIdentifier = updated.threadIdentifier
    mutable.categoryIdentifier = updated.categoryIdentifier
    if updated.isSilent {
        mutable.sound = nil
    }
    if updated.hidesAttachments {
        mutable.attachments = []
    }
    return mutable
}

/// RAY hook target: every content the extension hands to the system, after the content point.
/// An empty one (upstream's way to drop a push, or hidden by the content point) goes as a passive
/// placeholder that is removed once delivered: without the filtering entitlement iOS would show the
/// server's own push instead (RGEmptyNotifications). Placeholders left by earlier pushes go first.
func rgDeliverNotificationContent(_ content: UNNotificationContent, requestIdentifier: String, to contentHandler: (UNNotificationContent) -> Void) {
    RGEmptyNotifications.removeDelivered()
    if RGEmptyNotifications.isEmpty(content) {
        contentHandler(RGEmptyNotifications.placeholder(badge: content.badge))
        RGEmptyNotifications.removeDelivered(waitingFor: requestIdentifier)
    } else {
        contentHandler(content)
    }
}
