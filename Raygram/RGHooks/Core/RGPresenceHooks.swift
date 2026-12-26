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

/// Decide at read time so leaving Ray mode while offline cannot send a kept receipt.
func rgRecordMentionRead(transaction: Transaction, id: MessageId) {
    if !RGPresenceHooks.sendReadReceipt.isEmpty && !rgShouldSendReadReceipt(peerId: id.peerId, kind: .messageContents(ids: [id]), accountPeerId: rgAccountPeerId(transaction: transaction)) {
        rgKeepMentionRead(transaction: transaction, id: id)
    } else {
        transaction.setPendingMessageAction(type: .consumeUnseenPersonalMessage, id: id, action: ConsumePersonalMessageAction())
    }
}

/// Postbox keeps this marker separate from the network queue, applies it to
/// copies fetched later and drops it when the message is deleted.
func rgKeepMentionRead(transaction: Transaction, id: MessageId) {
    transaction.setPendingMessageAction(type: .consumeUnseenPersonalMessage, id: id, action: nil)
    transaction.setPendingMessageAction(type: .rgLocalMentionRead, id: id, action: ConsumePersonalMessageAction())
    transaction.touchMessageCounter(MessageCounterKey(peerId: id.peerId, threadId: nil, kind: .mention))
    if let threadId = transaction.getMessage(id)?.threadId {
        transaction.touchMessageCounter(MessageCounterKey(peerId: id.peerId, threadId: threadId, kind: .mention))
    }
}

private func rgKeptMentionIds(transaction: Transaction, key: MessageCounterKey) -> [MessageId] {
    let ids = transaction.getPendingMessageActionIds(type: .rgLocalMentionRead, peerId: key.peerId, namespace: Namespaces.Message.Cloud)
    guard let threadId = key.threadId else {
        return ids
    }
    return ids.filter { transaction.getMessage($0)?.threadId == threadId }
}

func rgClearKeptMentions(transaction: Transaction, key: MessageCounterKey) {
    guard key.kind == .mention else {
        return
    }
    for id in rgKeptMentionIds(transaction: transaction, key: key) {
        transaction.setPendingMessageAction(type: .rgLocalMentionRead, id: id, action: nil)
    }
}

/// Telegram still counts the mentions read only on this device. A zero from the
/// server retires the markers in that scope, including reads on other devices.
func rgVisibleCounterCount(transaction: Transaction, key: MessageCounterKey, serverCount: Int32) -> Int32 {
    guard key.kind == .mention, let kept = transaction.getPendingMessageActionsSummary(peerId: key.peerId, type: .rgLocalMentionRead, namespace: Namespaces.Message.Cloud), kept > 0 else {
        return serverCount
    }
    if serverCount == 0 {
        rgClearKeptMentions(transaction: transaction, key: key)
        return 0
    }
    let hidden = key.threadId == nil ? kept : Int32(rgKeptMentionIds(transaction: transaction, key: key).count)
    return max(0, serverCount - hidden)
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
