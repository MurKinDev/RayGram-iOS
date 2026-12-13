// Compiled into TelegramCore (filegroup //RayGram/RGHooks:TelegramCoreHookSources).
// What leaves the device about the user's own activity: online status, "typing",
// read receipts (messages, threads, stories), consumption of media content.

import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import RGCore

public struct RGPresenceContext {
    public let accountId: AccountRecordId
    public let accountPeerId: PeerId
}

public struct RGTypingRequest {
    public let peer: Peer
    public let threadId: Int64?
    /// nil = the activity ends.
    public let activity: PeerInputActivity?
    public let accountPeerId: PeerId
}

/// What a read receipt would tell the server.
public enum RGReadReceiptKind {
    /// `messages.readHistory` / `channels.readHistory` / `messages.readEncryptedHistory`.
    /// `maxId` is nil for index-based (secret chat) read states.
    case history(maxId: MessageId.Id?)
    /// The read state of the chat is about to be re-validated against the server, which would
    /// replace a local-only read with the server's unread one. `false` keeps the local state.
    case historyValidation
    /// `messages.readDiscussion` / `messages.readSavedHistory`.
    case thread(threadId: Int64, maxId: MessageId.Id)
    /// `stories.readStories` up to `maxId`.
    case stories(maxId: Int32)
    /// `stories.incrementStoryViews` for a pinned (profile) story.
    case storyView(id: Int32)
    /// `messages.readMessageContents` / `channels.readMessageContents` (voice listened, mentions…).
    case messageContents(ids: [MessageId])
}

public struct RGReadReceiptRequest {
    public let peerId: PeerId
    public let kind: RGReadReceiptKind
    public let accountPeerId: PeerId?

    public var accountId: AccountRecordId? {
        return self.accountPeerId.flatMap(RGAccountHooks.accountId(forAccountPeerId:))
    }
}

public struct RGContentConsumptionRequest {
    public let message: Message
    public let transaction: Transaction

    public var accountPeerId: PeerId? {
        return rgAccountPeerId(transaction: self.transaction)
    }
}

public enum RGPresenceHooks {
    /// Transformer of the "keep the account online" signal before it reaches the presence
    /// manager (`account.updateStatus`). Ray mode maps it to `false`, "always online" to
    /// `true`. One signal per account, no timers.
    public static let onlinePresence = RGHookPoint<(Signal<Bool, NoError>, RGPresenceContext) -> Signal<Bool, NoError>>("presence.online")

    /// Policy: `false` keeps a "typing…" / activity update from being sent.
    public static let sendTyping = RGHookPoint<(RGTypingRequest) -> Bool?>("presence.sendTyping")

    /// Policy: `false` keeps a read receipt on the device. The local read state is applied and
    /// confirmed as synchronized, so nothing retries it (no validate loop).
    public static let sendReadReceipt = RGHookPoint<(RGReadReceiptRequest) -> Bool?>("presence.sendReadReceipt")

    /// Policy: `false` leaves media content unconsumed: no "listened/viewed" flag, no
    /// self-destruct countdown, nothing sent to the other side (view-once kept, ray mode).
    public static let consumeContent = RGHookPoint<(RGContentConsumptionRequest) -> Bool?>("presence.consumeContent")
}

// MARK: - Call-site helpers (TelegramCore internal)

func rgOnlinePresenceSignal(_ signal: Signal<Bool, NoError>, accountId: AccountRecordId, accountPeerId: PeerId) -> Signal<Bool, NoError> {
    if RGPresenceHooks.onlinePresence.isEmpty {
        return signal
    }
    let context = RGPresenceContext(accountId: accountId, accountPeerId: accountPeerId)
    var result = signal
    for handler in RGPresenceHooks.onlinePresence.handlers {
        result = handler(result, context)
    }
    return result
}

func rgShouldSendTyping(peer: Peer, threadId: Int64?, activity: PeerInputActivity?, accountPeerId: PeerId) -> Bool {
    if RGPresenceHooks.sendTyping.isEmpty {
        return true
    }
    let request = RGTypingRequest(peer: peer, threadId: threadId, activity: activity, accountPeerId: accountPeerId)
    for handler in RGPresenceHooks.sendTyping.handlers {
        if let value = handler(request) {
            return value
        }
    }
    return true
}

func rgShouldSendReadReceipt(peerId: PeerId, kind: RGReadReceiptKind, accountPeerId: PeerId?) -> Bool {
    if RGPresenceHooks.sendReadReceipt.isEmpty {
        return true
    }
    let request = RGReadReceiptRequest(peerId: peerId, kind: kind, accountPeerId: accountPeerId)
    for handler in RGPresenceHooks.sendReadReceipt.handlers {
        if let value = handler(request) {
            return value
        }
    }
    return true
}

/// RAY hook target: `synchronizeConsumeMessageContents` of the mention / reply consumption
/// (`ManagedConsumePersonalMessagesActions`), which sends `readMessageContents` past every read
/// receipt (a voice reply turns «listened» for its sender). When `sendReadReceipt` keeps it
/// (`.messageContents`), the mention is marked seen on the device only — what upstream does after the
/// server answered — and nothing is sent. Nil: go on as upstream.
func rgConsumePersonalMessageLocallyIfKept(postbox: Postbox, accountPeerId: PeerId, id: MessageId) -> Signal<Void, NoError>? {
    if RGPresenceHooks.sendReadReceipt.isEmpty {
        return nil
    }
    if rgShouldSendReadReceipt(peerId: id.peerId, kind: .messageContents(ids: [id]), accountPeerId: accountPeerId) {
        return nil
    }
    return postbox.transaction { transaction -> Void in
        acknowledgeMessageCounterRead(transaction: transaction, id: id)
        transaction.setPendingMessageAction(type: .consumeUnseenPersonalMessage, id: id, action: nil)
        transaction.updateMessage(id, update: { currentMessage in
            var attributes = currentMessage.attributes
            var changed = false
            for j in 0 ..< attributes.count {
                if let attribute = attributes[j] as? ConsumablePersonalMentionMessageAttribute, !attribute.consumed {
                    attributes[j] = ConsumablePersonalMentionMessageAttribute(consumed: true, pending: false)
                    changed = true
                    break
                }
            }
            let updatedTags = currentMessage.tags
            if !changed {
                return .skip
            }
            var storeForwardInfo: StoreMessageForwardInfo?
            if let forwardInfo = currentMessage.forwardInfo {
                storeForwardInfo = StoreMessageForwardInfo(authorId: forwardInfo.author?.id, sourceId: forwardInfo.source?.id, sourceMessageId: forwardInfo.sourceMessageId, date: forwardInfo.date, authorSignature: forwardInfo.authorSignature, psaType: forwardInfo.psaType, flags: forwardInfo.flags)
            }
            return .update(StoreMessage(id: currentMessage.id, customStableId: nil, globallyUniqueId: currentMessage.globallyUniqueId, groupingKey: currentMessage.groupingKey, threadId: currentMessage.threadId, timestamp: currentMessage.timestamp, flags: StoreMessageFlags(currentMessage.flags), tags: updatedTags, globalTags: currentMessage.globalTags, localTags: currentMessage.localTags, forwardInfo: storeForwardInfo, authorId: currentMessage.author?.id, text: currentMessage.text, attributes: attributes, media: currentMessage.media))
        })
    }
}

func rgShouldSendReadReceipt(peerId: PeerId, readState: PeerReadState, accountPeerId: PeerId?) -> Bool {
    if RGPresenceHooks.sendReadReceipt.isEmpty {
        return true
    }
    let maxId: MessageId.Id?
    switch readState {
    case let .idBased(maxIncomingReadId, _, _, _, _):
        maxId = maxIncomingReadId
    case .indexBased:
        maxId = nil
    }
    return rgShouldSendReadReceipt(peerId: peerId, kind: .history(maxId: maxId), accountPeerId: accountPeerId)
}

func rgShouldConsumeContent(message: Message, transaction: Transaction) -> Bool {
    if RGPresenceHooks.consumeContent.isEmpty {
        return true
    }
    let request = RGContentConsumptionRequest(message: message, transaction: transaction)
    for handler in RGPresenceHooks.consumeContent.handlers {
        if let value = handler(request) {
            return value
        }
    }
    return true
}

/// A forum topic / monoforum thread read (`messages.readDiscussion` / `messages.readSavedHistory`)
/// from the interactive paths (swipe «read», «read all» in a forum). Inside the transaction.
func rgShouldSendThreadReadReceipt(transaction: Transaction, peerId: PeerId, threadId: Int64, maxId: MessageId.Id) -> Bool {
    if RGPresenceHooks.sendReadReceipt.isEmpty {
        return true
    }
    return rgShouldSendReadReceipt(peerId: peerId, kind: .thread(threadId: threadId, maxId: maxId), accountPeerId: rgAccountPeerId(transaction: transaction))
}

/// "Listened / opened" of a secret chat message goes to the other side through the chat's own
/// layer (`readMessagesContent`). Cloud chats are not asked here: their receipt is sent (and
/// asked) by `synchronizeConsumeMessageContents`.
func rgShouldSendSecretContentRead(message: Message, transaction: Transaction) -> Bool {
    if RGPresenceHooks.sendReadReceipt.isEmpty || message.id.peerId.namespace != Namespaces.Peer.SecretChat {
        return true
    }
    return rgShouldSendReadReceipt(peerId: message.id.peerId, kind: .messageContents(ids: [message.id]), accountPeerId: rgAccountPeerId(transaction: transaction))
}

/// Reads a feature sends explicitly («Прочитать», «Прочитать на сервере», a kept read sent later).
/// They bypass `sendReadReceipt` (the user asked for them) and apply the `pts` the server returns,
/// so the next update does not see a gap and fetch the difference.
public enum RGExplicitReadRequests {
    /// `messages.readHistory` (users and basic groups; channels and topics return no pts).
    public static func readHistory(account: Account, peer: Peer, maxId: Int32) -> Signal<Bool, NoError> {
        guard let inputPeer = apiInputPeer(peer) else {
            return .single(false)
        }
        return account.network.request(Api.functions.messages.readHistory(peer: inputPeer, maxId: maxId))
        |> map { result -> Bool in
            rgApplyAffectedMessages(account: account, result)
            return true
        }
        |> `catch` { _ -> Signal<Bool, NoError> in
            return .single(false)
        }
    }

    /// `messages.readEncryptedHistory` (a secret chat, up to a date).
    public static func readEncryptedHistory(account: Account, peerId: PeerId, accessHash: Int64, maxDate: Int32) -> Signal<Bool, NoError> {
        let inputChat = Api.InputEncryptedChat.inputEncryptedChat(.init(chatId: Int32(truncatingIfNeeded: peerId.id._internalGetInt64Value()), accessHash: accessHash))
        return account.network.request(Api.functions.messages.readEncryptedHistory(peer: inputChat, maxDate: maxDate))
        |> map { _ -> Bool in true }
        |> `catch` { _ -> Signal<Bool, NoError> in .single(false) }
    }

    /// `messages.readSavedHistory` (a monoforum thread).
    public static func readSavedHistory(account: Account, parentPeer: Peer, peer: Peer, maxId: Int32) -> Signal<Bool, NoError> {
        guard let parentInputPeer = apiInputPeer(parentPeer), let inputPeer = apiInputPeer(peer) else {
            return .single(false)
        }
        return account.network.request(Api.functions.messages.readSavedHistory(parentPeer: parentInputPeer, peer: inputPeer, maxId: maxId))
        |> map { _ -> Bool in true }
        |> `catch` { _ -> Signal<Bool, NoError> in .single(false) }
    }

    /// `messages.readDiscussion` (a forum topic).
    public static func readDiscussion(account: Account, peer: Peer, messageId: Int32, maxId: Int32) -> Signal<Bool, NoError> {
        guard let inputPeer = apiInputPeer(peer) else {
            return .single(false)
        }
        return account.network.request(Api.functions.messages.readDiscussion(peer: inputPeer, msgId: messageId, readMaxId: maxId))
        |> map { _ -> Bool in true }
        |> `catch` { _ -> Signal<Bool, NoError> in .single(false) }
    }

    /// `channels.readHistory`.
    public static func readChannelHistory(account: Account, peer: Peer, maxId: Int32) -> Signal<Bool, NoError> {
        guard let inputChannel = apiInputChannel(peer) else {
            return .single(false)
        }
        return account.network.request(Api.functions.channels.readHistory(channel: inputChannel, maxId: maxId))
        |> map { _ -> Bool in true }
        |> `catch` { _ -> Signal<Bool, NoError> in .single(false) }
    }

    /// `channels.readMessageContents`.
    public static func readChannelMessageContents(account: Account, peer: Peer, ids: [Int32]) -> Signal<Bool, NoError> {
        guard let inputChannel = apiInputChannel(peer) else {
            return .single(false)
        }
        return account.network.request(Api.functions.channels.readMessageContents(channel: inputChannel, id: ids))
        |> map { _ -> Bool in true }
        |> `catch` { _ -> Signal<Bool, NoError> in .single(false) }
    }

    /// `stories.readStories` (an active story).
    public static func readStories(account: Account, peer: Peer, maxStoryId: Int32) -> Signal<Bool, NoError> {
        guard let inputPeer = apiInputPeer(peer) else {
            return .single(false)
        }
        return account.network.request(Api.functions.stories.readStories(peer: inputPeer, maxId: maxStoryId))
        |> map { _ -> Bool in true }
        |> `catch` { _ -> Signal<Bool, NoError> in .single(false) }
    }

    /// `stories.incrementStoryViews` (an expired story opened from the profile).
    public static func incrementStoryViews(account: Account, peer: Peer, storyId: Int32) -> Signal<Bool, NoError> {
        guard let inputPeer = apiInputPeer(peer) else {
            return .single(false)
        }
        return account.network.request(Api.functions.stories.incrementStoryViews(peer: inputPeer, id: [storyId]))
        |> map { _ -> Bool in true }
        |> `catch` { _ -> Signal<Bool, NoError> in .single(false) }
    }

    /// `account.updateStatus(offline: true)`.
    public static func updateStatusOffline(account: Account) -> Signal<Never, NoError> {
        return account.network.request(Api.functions.account.updateStatus(offline: .boolTrue))
        |> `catch` { _ -> Signal<Api.Bool, NoError> in .single(.boolFalse) }
        |> ignoreValues
    }

    /// `messages.readMessageContents` (users and basic groups).
    public static func readMessageContents(account: Account, ids: [Int32]) -> Signal<Bool, NoError> {
        return account.network.request(Api.functions.messages.readMessageContents(id: ids))
        |> map { result -> Bool in
            rgApplyAffectedMessages(account: account, result)
            return true
        }
        |> `catch` { _ -> Signal<Bool, NoError> in
            return .single(false)
        }
    }
}

private func rgApplyAffectedMessages(account: Account, _ result: Api.messages.AffectedMessages) {
    switch result {
    case let .affectedMessages(affectedMessagesData):
        account.stateManager.addUpdateGroups([.updatePts(pts: affectedMessagesData.pts, ptsCount: affectedMessagesData.ptsCount)])
    }
}
