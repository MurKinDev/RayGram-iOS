import Foundation
import SwiftSignalKit
import Postbox
internal import TelegramApi
import TelegramCore
import RGCore
import RGFeaturesShared

/// Reads that the user asks for explicitly («Прочитать», «Прочитать на сервере», a read on action, a
/// kept read sent once ray mode no longer holds it). They go straight to the server: the chat is
/// usually read on the device already, so the normal push would have nothing to send.
///
/// `messages.readHistory` / `messages.readMessageContents` go through `RGExplicitReadRequests`
/// (TelegramCore), which applies the returned `pts`: no gap, no extra difference fetch.
enum RGRayExplicitReads {
    private static func inputPeer(_ peer: Peer) -> Api.InputPeer? {
        if let user = peer as? TelegramUser, let accessHash = user.accessHash {
            return Api.InputPeer.inputPeerUser(.init(userId: user.id.id._internalGetInt64Value(), accessHash: accessHash.value))
        } else if peer is TelegramGroup {
            return Api.InputPeer.inputPeerChat(.init(chatId: peer.id.id._internalGetInt64Value()))
        } else if let channel = peer as? TelegramChannel, let accessHash = channel.accessHash {
            return Api.InputPeer.inputPeerChannel(.init(channelId: channel.id.id._internalGetInt64Value(), accessHash: accessHash.value))
        }
        return nil
    }

    private static func inputChannel(_ inputPeer: Api.InputPeer) -> Api.InputChannel? {
        if case let .inputPeerChannel(data) = inputPeer {
            return Api.InputChannel.inputChannel(.init(channelId: data.channelId, accessHash: data.accessHash))
        }
        return nil
    }

    /// Reads the chat (or the forum topic / monoforum thread) on the server up to `maxId`, and records it.
    /// `maxTimestamp` reads a secret chat up to that date (0 = up to its newest message).
    static func readHistory(account: Account, peerId: PeerId, threadId: Int64?, maxId: Int32, maxTimestamp: Int32 = 0) -> Signal<Bool, NoError> {
        let accountId = account.id.rg
        let key = peerId.rgRayReadKey(threadId: threadId)
        return account.postbox.transaction { transaction -> (Peer?, Peer?, Int32) in
            let peer = transaction.getPeer(peerId)
            var subPeer: Peer?
            if let threadId = threadId, let peer = peer, peer.isMonoForum {
                subPeer = transaction.getPeer(PeerId(threadId))
            }
            var timestamp: Int32 = maxTimestamp
            if peerId.namespace == Namespaces.Peer.SecretChat && timestamp == 0 {
                timestamp = transaction.getTopPeerMessageIndex(peerId: peerId)?.timestamp ?? 0
            }
            return (peer, subPeer, timestamp)
        }
        |> mapToSignal { peer, subPeer, timestamp -> Signal<Bool, NoError> in
            guard let peer = peer else {
                return .single(false)
            }
            let request: Signal<Bool, NoError>
            if let secretChat = peer as? TelegramSecretChat {
                guard timestamp > 0 else {
                    return .single(false)
                }
                request = RGExplicitReadRequests.readEncryptedHistory(account: account, peerId: peer.id, accessHash: secretChat.accessHash, maxDate: timestamp)
            } else {
                guard let inputPeer = RGRayExplicitReads.inputPeer(peer) else {
                    return .single(false)
                }
                if let threadId = threadId {
                    if let subPeer = subPeer {
                        request = RGExplicitReadRequests.readSavedHistory(account: account, parentPeer: peer, peer: subPeer, maxId: maxId)
                    } else {
                        request = RGExplicitReadRequests.readDiscussion(account: account, peer: peer, messageId: Int32(clamping: threadId), maxId: maxId)
                    }
                } else if RGRayExplicitReads.inputChannel(inputPeer) != nil {
                    request = RGExplicitReadRequests.readChannelHistory(account: account, peer: peer, maxId: maxId)
                } else {
                    request = RGExplicitReadRequests.readHistory(account: account, peer: peer, maxId: maxId)
                }
            }
            return request
            |> map { success -> Bool in
                if success {
                    if peerId.namespace == Namespaces.Peer.SecretChat {
                        RGRayReadLedger.shared.noteServerReadSecret(account: accountId, key: key)
                    } else {
                        RGRayReadLedger.shared.noteServerRead(account: accountId, key: key, maxId: maxId)
                    }
                }
                return success
            }
        }
    }

    /// "Listened / opened" for these messages of one chat (voice, round video, view-once media).
    static func readContents(account: Account, peerId: PeerId, messageIds: [MessageId.Id]) -> Signal<Bool, NoError> {
        if messageIds.isEmpty || peerId.namespace == Namespaces.Peer.SecretChat {
            return .single(false)
        }
        return account.postbox.transaction { transaction -> Peer? in
            return transaction.getPeer(peerId)
        }
        |> mapToSignal { peer -> Signal<Bool, NoError> in
            guard let peer = peer, let inputPeer = RGRayExplicitReads.inputPeer(peer) else {
                return .single(false)
            }
            if RGRayExplicitReads.inputChannel(inputPeer) != nil {
                return RGExplicitReadRequests.readChannelMessageContents(account: account, peer: peer, ids: messageIds)
            } else {
                return RGExplicitReadRequests.readMessageContents(account: account, ids: messageIds)
            }
        }
    }

    /// Marks a story as viewed for its author. An active story is read with `stories.readStories`
    /// (up to it); an expired one can be open only from the profile, where views are counted with
    /// `stories.incrementStoryViews` — the old code always used the first and missed pinned stories.
    static func readStory(account: Account, peerId: PeerId, storyId: Int32, isExpired: Bool) -> Signal<Bool, NoError> {
        return account.postbox.transaction { transaction -> Peer? in
            return transaction.getPeer(peerId)
        }
        |> mapToSignal { peer -> Signal<Bool, NoError> in
            guard let peer = peer else {
                return .single(false)
            }
            if isExpired {
                return RGExplicitReadRequests.incrementStoryViews(account: account, peer: peer, storyId: storyId)
            } else {
                return RGExplicitReadRequests.readStories(account: account, peer: peer, maxStoryId: storyId)
            }
        }
    }

    /// One "offline" after a send that the server counted as activity (see RayChatTracking).
    static func sendOffline(account: Account) -> Signal<Never, NoError> {
        return RGExplicitReadRequests.updateStatusOffline(account: account)
    }

    /// Sends every read of the chat the server has not heard of (kept reads of the chat and its
    /// topics). Used when ray mode no longer holds them for the chat.
    static func flushKeptReads(account: Account, peerId: PeerId) -> Signal<Never, NoError> {
        let accountId = account.id.rg
        let kept = RGRayReadLedger.shared.keptReads(account: accountId, peerId: peerId)
        if kept.isEmpty {
            return .complete()
        }
        let prefix = peerId.rgRayKey
        var signals: [Signal<Bool, NoError>] = []
        for (key, entry) in kept {
            var threadId: Int64?
            if key.count > prefix.count, let separator = key.lastIndex(of: "#") {
                threadId = Int64(key[key.index(after: separator)...])
            }
            signals.append(RGRayExplicitReads.readHistory(account: account, peerId: peerId, threadId: threadId, maxId: entry.maxId))
        }
        return combineLatest(signals) |> ignoreValues
    }
}
