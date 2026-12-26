import Foundation
import Postbox
import TelegramCore
import RGCore
import RGFeaturesShared
import RayContracts

// Telegram-side mapping for the Ray reader. None of these helpers touch the UI, the view tracker
// or any read-state mutation APIs: they only translate Postbox peers, messages and cached data
// into the frozen Ray contracts.

enum RGRayReadPeerTypeResolver {
    static func chatType(peer: Peer, peerId: PeerId, accountPeerId: PeerId) -> RayTelegramChatType {
        if let user = peer as? TelegramUser {
            if peerId == accountPeerId {
                return .savedMessages
            }
            return user.botInfo != nil ? .bot : .privateChat
        }
        if peer is TelegramGroup {
            return .group
        }
        if let channel = peer as? TelegramChannel {
            switch channel.info {
            case .broadcast:
                return .channel
            case .group:
                return .supergroup
            }
        }
        if peer is TelegramSecretChat {
            return .secretChat
        }
        return .unknown
    }

    static func isSupported(_ peer: Peer) -> Bool {
        return peer is TelegramUser || peer is TelegramGroup || peer is TelegramChannel || peer is TelegramSecretChat
    }

    static func isForum(_ peer: Peer) -> Bool {
        return peer.isForumOrMonoForum
    }
}

struct RGRayReadProtectionEvaluator {
    let account: RGAccountID
    let chatLockEnabled: Bool
    let chatLockAllChats: Bool
    let chatLockPeers: Set<RGPeerKey>
    let secretFolderPeers: Set<RGPeerKey>

    init(account: RGAccountID) {
        self.account = account
        self.chatLockEnabled = RGSecuritySharedSettings.chatLockEnabled.value
        self.chatLockAllChats = RGSecuritySharedSettings.chatLockAllChats.value
        self.chatLockPeers = RGSecuritySharedSettings.chatLockPeers.value(for: account)
        self.secretFolderPeers = RGSecuritySharedSettings.secretFolderPeers.value(for: account)
    }

    func evaluate(peerId: PeerId, peer: Peer?, cachedData: CachedPeerData?) -> RayTelegramChatProtection {
        let key = peerId.rgKey
        var isSecretChat = peerId.namespace == Namespaces.Peer.SecretChat || peer is TelegramSecretChat
        var isPasscodeProtected = false
        if self.chatLockEnabled {
            if self.chatLockPeers.contains(key) {
                isPasscodeProtected = true
            } else if self.chatLockAllChats && RGChatProtection.isLockable(peerId) {
                isPasscodeProtected = true
            }
        }
        let isHiddenByFolder = self.secretFolderPeers.contains(key)
        let isProtectedByApp = RGChatProtection.isProtected(account: self.account, peerId: peerId)
        var isBlocked = false
        var hasAutoDelete = false
        var disallowsCopying = false
        var isHidden = isHiddenByFolder
        var reasons: [String] = []

        if isSecretChat {
            reasons.append("secret chat")
        }
        if isPasscodeProtected {
            reasons.append("protected by passcode")
        }
        if isHiddenByFolder {
            reasons.append("hidden in the secret folder")
        }
        if isProtectedByApp && !isPasscodeProtected && !isHiddenByFolder {
            reasons.append("protected by the app")
        }

        if let peer {
            if peer.isDeleted {
                isHidden = true
                reasons.append("chat is deleted")
            }
            if peer.isScam || peer.isFake {
                isHidden = true
                reasons.append("chat is marked as scam or fake")
            }
            if let user = peer as? TelegramUser {
                if let rules = user.restrictionInfo?.rules, !rules.isEmpty {
                    isHidden = true
                    reasons.append("chat is restricted")
                }
            } else if let group = peer as? TelegramGroup {
                if group.flags.contains(.copyProtectionEnabled) {
                    disallowsCopying = true
                    reasons.append("copying is disabled")
                }
                if let banned = group.defaultBannedRights, banned.flags.contains(.banReadMessages) {
                    isHidden = true
                    reasons.append("reading messages is restricted")
                }
                if case .Removed = group.membership {
                    isHidden = true
                    reasons.append("membership was removed")
                }
            } else if let channel = peer as? TelegramChannel {
                if channel.flags.contains(.copyProtectionEnabled) {
                    disallowsCopying = true
                    reasons.append("copying is disabled")
                }
                if let rules = channel.restrictionInfo?.rules, !rules.isEmpty {
                    isHidden = true
                    reasons.append("chat is restricted")
                }
                if let banned = channel.bannedRights, banned.flags.contains(.banReadMessages) {
                    isHidden = true
                    reasons.append("reading messages is restricted")
                }
                if let cachedChannel = cachedData as? CachedChannelData, cachedChannel.isNotAccessible {
                    isHidden = true
                    reasons.append("chat is not accessible")
                }
                if case .kicked = channel.participationStatus {
                    isHidden = true
                    reasons.append("chat access was revoked")
                }
            } else if let secretChat = peer as? TelegramSecretChat {
                isSecretChat = true
                if let timeout = secretChat.messageAutoremoveTimeout, timeout > 0 {
                    hasAutoDelete = true
                    reasons.append("messages auto-delete")
                }
            } else {
                isHidden = true
                reasons.append("unknown chat type")
            }

            if let cachedUser = cachedData as? CachedUserData, cachedUser.isBlocked {
                isBlocked = true
                reasons.append("user is blocked")
            }

            // Auto-delete state is fail-closed: an unknown timeout is treated as an active timer.
            if !isSecretChat {
                let timeout: CachedPeerAutoremoveTimeout?
                if let cachedUser = cachedData as? CachedUserData {
                    timeout = cachedUser.autoremoveTimeout
                } else if let cachedGroup = cachedData as? CachedGroupData {
                    timeout = cachedGroup.autoremoveTimeout
                } else if let cachedChannel = cachedData as? CachedChannelData {
                    timeout = cachedChannel.autoremoveTimeout
                } else {
                    timeout = nil
                }
                if let timeout {
                    switch timeout {
                    case .unknown:
                        hasAutoDelete = true
                        reasons.append("message auto-delete status is unknown")
                    case let .known(value):
                        if let value, value.effectiveValue > 0 {
                            hasAutoDelete = true
                            reasons.append("messages auto-delete")
                        }
                    }
                } else {
                    hasAutoDelete = true
                    reasons.append("message auto-delete status is unknown")
                }
            }
        } else {
            isHidden = true
            reasons.append("chat is not found")
        }

        if isSecretChat || isPasscodeProtected || isHiddenByFolder || isProtectedByApp || hasAutoDelete || disallowsCopying || isBlocked || isHidden {
            let reason: String?
            if reasons.isEmpty {
                reason = "chat is protected"
            } else {
                reason = reasons.joined(separator: "; ")
            }
            return RayTelegramChatProtection(
                isSecretChat: isSecretChat,
                isProtectedByApp: isProtectedByApp,
                isPasscodeProtected: isPasscodeProtected,
                hasAutoDelete: hasAutoDelete,
                disallowsCopying: disallowsCopying,
                isBlocked: isBlocked,
                isHidden: isHidden,
                reason: reason
            )
        }
        return .open
    }
}

enum RGRayReadPeerRestrictions {
    static func reasons(peer: Peer) -> [String] {
        var result: [String] = []
        if let user = peer as? TelegramUser {
            for rule in user.restrictionInfo?.rules ?? [] {
                if !rule.reason.isEmpty, !result.contains(rule.reason) {
                    result.append(rule.reason)
                }
            }
        } else if let channel = peer as? TelegramChannel {
            for rule in channel.restrictionInfo?.rules ?? [] {
                if !rule.reason.isEmpty, !result.contains(rule.reason) {
                    result.append(rule.reason)
                }
            }
        }
        return result
    }
}

struct RGRayReadChatMaterializer {
    let accountID: RayAccountID
    let accountPeerId: PeerId
    let isCurrent: Bool
    let threadID: Int64?
    let protection: RayTelegramChatProtection

    func makeInfo(peer: Peer, peerId: PeerId, transaction: Transaction) -> RayTelegramChatInfo? {
        guard !self.protection.isRestrictedForRay else {
            return nil
        }
        guard RGRayReadPeerTypeResolver.isSupported(peer) else {
            return nil
        }

        let type = RGRayReadPeerTypeResolver.chatType(peer: peer, peerId: peerId, accountPeerId: self.accountPeerId)
        var isArchived = false
        var isPinned = false
        switch transaction.getPeerChatListInclusion(peerId) {
        case .notIncluded:
            break
        case let .ifHasMessagesOrOneOf(groupId, pinningIndex, _):
            isArchived = groupId == Namespaces.PeerGroup.archive
            isPinned = pinningIndex != nil
        }

        var isMuted = false
        if let settings = transaction.getPeerNotificationSettings(id: peerId) as? TelegramPeerNotificationSettings {
            switch settings.muteState {
            case .muted:
                isMuted = true
            case .default, .unmuted:
                isMuted = false
            }
        }

        var unreadCount = Int(max(0, transaction.getCombinedPeerReadState(peerId)?.count ?? 0))
        if let threadID, let threadData = transaction.getMessageHistoryThreadInfo(peerId: peerId, threadId: threadID)?.data.get(MessageHistoryThreadData.self) {
            unreadCount = Int(max(0, threadData.incomingUnreadCount))
        }

        var participantsCount: Int?
        if let group = peer as? TelegramGroup {
            participantsCount = group.participantCount
        } else if let cachedChannel = transaction.getPeerCachedData(peerId: peerId) as? CachedChannelData {
            participantsCount = cachedChannel.participantsSummary.memberCount.map { Int($0) }
        }

        var canReadHistory = true
        if let user = peer as? TelegramUser {
            if user.isDeleted {
                canReadHistory = false
            }
        } else if let group = peer as? TelegramGroup {
            if case .Removed = group.membership {
                canReadHistory = false
            }
            if let banned = group.defaultBannedRights, banned.flags.contains(.banReadMessages) {
                canReadHistory = false
            }
        } else if let channel = peer as? TelegramChannel {
            if let cachedChannel = transaction.getPeerCachedData(peerId: peerId) as? CachedChannelData, cachedChannel.isNotAccessible {
                canReadHistory = false
            }
            if case .kicked = channel.participationStatus {
                canReadHistory = false
            }
            if let banned = channel.bannedRights, banned.flags.contains(.banReadMessages) {
                canReadHistory = false
            }
        } else {
            canReadHistory = false
        }

        let canSendMessages: Bool
        if peer is TelegramSecretChat {
            canSendMessages = false
        } else {
            canSendMessages = canSendMessagesToPeer(EnginePeer(peer), ignoreDefault: false)
        }

        let title = peer.debugDisplayTitle
        let username: String?
        if let addressName = peer.addressName, !addressName.isEmpty {
            username = addressName
        } else {
            username = nil
        }

        return RayTelegramChatInfo(
            peerID: peerId.toInt64(),
            type: type,
            title: title,
            username: username,
            isForum: RGRayReadPeerTypeResolver.isForum(peer),
            isMuted: isMuted,
            isArchived: isArchived,
            isPinned: isPinned,
            participantsCount: participantsCount,
            unreadCount: unreadCount,
            canSendMessages: canSendMessages,
            canReadHistory: canReadHistory,
            protection: self.protection,
            restrictions: RGRayReadPeerRestrictions.reasons(peer: peer),
            isCurrent: self.isCurrent
        )
    }
}

enum RGRayReadMaterializeOutcome {
    case ok(RayTelegramMessage)
    case protected(String)
    case unavailable(String)
}

struct RGRayReadMessageMaterializer {
    let accountID: RayAccountID
    let accountPeerId: PeerId
    let isForumPeer: Bool
    let peer: Peer?
    let chatProtection: RayTelegramChatProtection
    let requestedThreadID: Int64?

    func materialize(_ message: Message, isUnread: Bool) -> RGRayReadMaterializeOutcome {
        if self.chatProtection.isRestrictedForRay {
            return .protected(self.chatProtection.reason ?? "chat is protected")
        }
        let restrictions = RGRayReadMessageRestrictions.reasons(message: message, peer: self.peer)
        if !restrictions.isEmpty {
            return .protected(restrictions.joined(separator: ","))
        }
        if message.media.contains(where: { $0 is TelegramMediaAction }) {
            return .unavailable("service message")
        }
        if message.flags.contains(.Failed) || message.flags.contains(.Unsent) {
            return .unavailable("message was not sent")
        }

        let isOutgoing = !message.flags.contains(.Incoming)
        let authorPeer = self.authorPeer(for: message)
        let authorID = authorPeer?.id.toInt64()
        let authorName: String?
        if let title = authorPeer?.debugDisplayTitle, !title.isEmpty {
            authorName = title
        } else {
            authorName = nil
        }
        let isOwn = authorPeer?.id == self.accountPeerId

        let refThreadID: Int64?
        if self.isForumPeer {
            refThreadID = message.threadId ?? 1
        } else {
            refThreadID = message.threadId
        }
        let ref = RayTelegramMessageRef(
            accountID: self.accountID,
            peerID: message.id.peerId.toInt64(),
            namespace: message.id.namespace,
            messageID: message.id.id,
            threadID: refThreadID
        )
        guard RGRayReadRefCodec.isValid(ref) else {
            return .unavailable("message reference is invalid")
        }

        let hasVisualMedia = message.media.contains(where: { !($0 is TelegramMediaWebpage) })
        let textValue: String?
        let captionValue: String?
        if hasVisualMedia {
            captionValue = message.text.isEmpty ? nil : message.text
            textValue = nil
        } else {
            textValue = message.text.isEmpty ? nil : message.text
            captionValue = nil
        }

        let kind = self.kind(for: message)
        let isAlbum = message.groupInfo != nil
        let albumID: String?
        if let groupInfo = message.groupInfo {
            albumID = "\(message.id.peerId.toInt64()):\(groupInfo.stableId)"
        } else {
            albumID = nil
        }
        let mediaDescription: String?
        if isAlbum {
            mediaDescription = "album"
        } else if hasVisualMedia {
            mediaDescription = kind.rawValue
        } else {
            mediaDescription = nil
        }

        let replyTo = self.replyReference(for: message, refThreadID: refThreadID)
        var editDate: Date?
        for attribute in message.attributes {
            if let edited = attribute as? EditedMessageAttribute, !edited.isHidden, edited.date > 0 {
                editDate = Date(timeIntervalSince1970: TimeInterval(edited.date))
                break
            }
        }

        var mapped = RayTelegramMessage(
            ref: ref,
            authorID: authorID,
            authorName: authorName,
            isOutgoing: isOutgoing,
            isOwn: isOwn,
            isForwarded: message.forwardInfo != nil,
            date: Date(timeIntervalSince1970: TimeInterval(message.timestamp)),
            editDate: editDate,
            kind: kind,
            text: textValue,
            caption: captionValue,
            mediaDescription: mediaDescription,
            replyTo: replyTo,
            forumTopicID: (self.isForumPeer || self.requestedThreadID != nil) ? refThreadID : nil,
            isUnread: isUnread && !isOutgoing,
            isUnavailable: false,
            isDeleted: false,
            isService: false,
            isAlbum: isAlbum,
            albumID: albumID,
            hasProtectedContent: false,
            isPaid: false,
            restrictions: []
        )
        if let counts = message.attributes.compactMap({ $0 as? ReactionsMessageAttribute }).first, !counts.isTags {
            let summary = counts.reactions.filter { $0.count > 0 }.prefix(4).map { reaction -> String in
                let label: String
                switch reaction.value {
                case let .builtin(emoji): label = emoji
                case .custom: label = "custom"
                case .stars: label = "stars"
                }
                return "\(label)×\(reaction.count)"
            }.joined(separator: " ")
            if !summary.isEmpty { mapped.reactionSummary = summary }
        }
        return .ok(mapped)
    }

    private func authorPeer(for message: Message) -> Peer? {
        if let author = message.author {
            return author
        }
        if let channel = self.peer as? TelegramChannel {
            if case .broadcast = channel.info {
                return channel
            }
        }
        return nil
    }

    private func replyReference(for message: Message, refThreadID: Int64?) -> RayTelegramMessageRef? {
        for attribute in message.attributes {
            guard let reply = attribute as? ReplyMessageAttribute else {
                continue
            }
            let replyId = reply.messageId
            guard replyId.id > 0, replyId.namespace >= 0, replyId.peerId.id._internalGetInt64Value() != 0 else {
                return nil
            }
            let samePeer = replyId.peerId == message.id.peerId
            let threadID: Int64? = samePeer ? refThreadID : nil
            let ref = RayTelegramMessageRef(
                accountID: self.accountID,
                peerID: replyId.peerId.toInt64(),
                namespace: replyId.namespace,
                messageID: replyId.id,
                threadID: threadID
            )
            return RGRayReadRefCodec.isValid(ref) ? ref : nil
        }
        return nil
    }

    private func kind(for message: Message) -> RayTelegramMessageKind {
        if message.groupInfo != nil {
            return .album
        }
        if message.media.contains(where: { $0 is TelegramMediaAction }) {
            return .service
        }
        if message.media.contains(where: { $0 is TelegramMediaImage }) {
            return .photo
        }
        if let file = message.media.first(where: { $0 is TelegramMediaFile }) as? TelegramMediaFile {
            if file.isSticker || file.isAnimatedSticker || file.isVideoSticker {
                return .sticker
            }
            if file.isInstantVideo {
                return .video
            }
            if file.isVoice {
                return .voice
            }
            if file.isAnimated {
                return .animation
            }
            if file.isVideo {
                return .video
            }
            if file.isMusic {
                return .audio
            }
            return .document
        }
        if message.media.contains(where: { $0 is TelegramMediaPoll }) {
            return .poll
        }
        if message.media.contains(where: { $0 is TelegramMediaMap }) {
            return .location
        }
        if message.media.contains(where: { $0 is TelegramMediaContact }) {
            return .contact
        }
        if message.media.contains(where: { $0 is TelegramMediaPaidContent }) {
            return .other
        }
        if message.media.contains(where: { $0 is TelegramMediaWebpage }) {
            return message.text.isEmpty ? .other : .text
        }
        if !message.media.isEmpty {
            return .other
        }
        return .text
    }
}

enum RGRayReadMessageRestrictions {
    static func reasons(message: Message, peer: Peer?) -> [String] {
        var result: [String] = []

        var isCopyProtected = message.flags.contains(.CopyProtected)
        if let group = peer as? TelegramGroup, group.flags.contains(.copyProtectionEnabled) {
            isCopyProtected = true
        }
        if let channel = peer as? TelegramChannel, channel.flags.contains(.copyProtectionEnabled) {
            isCopyProtected = true
        }
        if let messagePeer = message.peers[message.id.peerId] {
            if let group = messagePeer as? TelegramGroup, group.flags.contains(.copyProtectionEnabled) {
                isCopyProtected = true
            }
            if let channel = messagePeer as? TelegramChannel, channel.flags.contains(.copyProtectionEnabled) {
                isCopyProtected = true
            }
        }
        if isCopyProtected {
            result.append("copy_protected")
        }
        if message.restrictedContentAttribute != nil {
            result.append("restricted_content")
        }
        if message.media.contains(where: { $0 is TelegramMediaPaidContent }) || message.paidStarsAttribute != nil {
            result.append("paid")
        }
        if message.media.contains(where: { $0 is TelegramMediaExpiredContent }) {
            result.append("expired")
        }
        if message.attributes.contains(where: { $0 is AutoremoveTimeoutMessageAttribute || $0 is AutoclearTimeoutMessageAttribute }) {
            result.append("auto_delete")
        }
        return result
    }
}
