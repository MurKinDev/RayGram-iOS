import Foundation
import AccountContext
import Postbox
import TelegramCore
import SwiftSignalKit
import RGCore
import RGFeaturesShared
import RayContracts

extension RGRayReader: RGRayUnreadBatchReading, RGRayActivityReading, RGRayFolderReading, RGRaySearchChatReading {}

public struct RGRayAttachment: Sendable {
    public enum Kind: Sendable { case pdf, image, voice }
    public let kind: Kind
    public let path: String
    public let valid: RayValidityCheck
}

private struct RGRayResource {
    let kind: RGRayAttachment.Kind
    let resource: MediaResource
    let reference: MediaResourceReference
    let size: Int64
}

extension RGRayReader {
    private func selectionResource(_ ref: RayTelegramMessageRef) async -> RGRayResource? {
        guard await stateError() == nil, policy.allowContextTransfer, policy.allowCurrentChat,
              policy.allowsTool("tg_read_messages"), snapshot.selectedMessages.contains(ref),
              snapshot.currentChat?.peerID == ref.peerID, ref.accountID == accountID,
              access.checkMessageRef(ref) == nil, let peerId = RGRayReadPeerIdCodec.peerId(from: ref.peerID) else { return nil }
        let evaluator = RGRayReadProtectionEvaluator(account: accountRecordId)
        let result = await rgRayFirst(context.account.postbox.transaction { transaction -> RGRayResource? in
            let id = MessageId(peerId: peerId, namespace: ref.namespace, id: ref.messageID)
            guard let peer = transaction.getPeer(peerId), let message = transaction.getMessage(id) else { return nil }
            let protection = evaluator.evaluate(peerId: peerId, peer: peer, cachedData: transaction.getPeerCachedData(peerId: peerId))
            guard !protection.isRestrictedForRay,
                  case let .ok(mapped) = Self.validatedOutcome(message: message, expectedMessageId: id, expectedRef: ref,
                    peer: peer, protection: protection, isForumPeer: RGRayReadPeerTypeResolver.isForum(peer),
                    requestedThreadID: ref.threadID, accountID: self.accountID, accountPeerId: self.accountPeerId,
                    isUnread: false, access: self.access), !mapped.isPaid, mapped.isReadable else { return nil }
            for media in message.media {
                if let file = media as? TelegramMediaFile {
                    let kind: RGRayAttachment.Kind
                    if file.isVoice { kind = .voice }
                    else if file.mimeType == "application/pdf" { kind = .pdf }
                    else if ["image/jpeg", "image/png", "image/heic"].contains(file.mimeType) { kind = .image }
                    else { continue }
                    guard let size = file.size, (1...8_388_608).contains(size) else { return nil }
                    return RGRayResource(kind: kind, resource: file.resource,
                        reference: FileMediaReference.message(message: MessageReference(message), media: file).resourceReference(file.resource), size: size)
                }
                if let image = media as? TelegramMediaImage,
                   let rep = image.representations.filter({ (1...8_388_608).contains($0.resource.size ?? 0) })
                    .max(by: { ($0.resource.size ?? 0) < ($1.resource.size ?? 0) }), let size = rep.resource.size {
                    return RGRayResource(kind: .image, resource: rep.resource,
                        reference: ImageMediaReference.message(message: MessageReference(message), media: image).resourceReference(rep.resource), size: size)
                }
            }
            return nil
        })
        guard await stateError() == nil else { return nil }
        return result ?? nil
    }

    /// Only explicit owner selections can trigger a download. Ray reads the
    /// ordinary MediaBox file in place, never creates a derivative file.
    public func attachment(_ ref: RayTelegramMessageRef) async -> RGRayAttachment? {
        guard let item = await selectionResource(ref), let peer = RGRayReadPeerIdCodec.peerId(from: ref.peerID) else { return nil }
        let box = context.account.postbox.mediaBox
        let resource = item.resource
        if box.completedResourcePath(resource) == nil {
            let fetch = fetchedMediaResource(mediaBox: box, userLocation: .peer(peer),
                userContentType: item.kind == .image ? .image : (item.kind == .voice ? .audio : .file), reference: item.reference)
            let signal = Signal<Bool, NoError> { subscriber in
                let download = fetch.start(error: { _ in subscriber.putCompletion() })
                let data = (box.resourceData(resource) |> filter { $0.complete } |> take(1)).start(next: { _ in
                    subscriber.putNext(true)
                    subscriber.putCompletion()
                })
                return ActionDisposable { download.dispose(); data.dispose() }
            }
            let complete = await withTaskGroup(of: Bool.self) { group in
                group.addTask { await rgRayFirst(signal) == true }
                group.addTask { try? await Task.sleep(nanoseconds: 25_000_000_000); return false }
                defer { group.cancelAll() }
                return await group.next() ?? false
            }
            guard complete else { return nil }
        }
        guard let path = box.completedResourcePath(resource),
              let size = try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber,
              size.int64Value == item.size else { return nil }
        let id = resource.id.stringRepresentation
        let valid: RayValidityCheck = { [self] in
            guard let current = await selectionResource(ref) else { return false }
            return current.resource.id.stringRepresentation == id && current.size == size.int64Value
        }
        guard await valid() else { return nil }
        return RGRayAttachment(kind: item.kind, path: path, valid: valid)
    }
}

// A disposed Signal.get() may never resume its continuation. Finish on
// cancellation even when a Telegram search has not emitted its first page.
private func rgRayFirst<T>(_ signal: Signal<T, NoError>) async -> T? {
    guard !Task.isCancelled else { return nil }
    let disposable = MetaDisposable()
    defer { disposable.dispose() }
    let stream = AsyncStream<T> { continuation in
        disposable.set((signal |> take(1)).startStandalone(next: { value in
            continuation.yield(value)
        }, completed: { continuation.finish() }))
    }
    var iterator = stream.makeAsyncIterator()
    return await iterator.next()
}

// Read-only Telegram adapter for Ray. Every public method validates the captured policy and the
// live access closure before the request and after each await, re-checks real chat protection and
// discards late results. It never calls read-state mutation, chat opening, online status or draft
// APIs: Postbox is accessed only through snapshot/point reads and history views that track no holes.

private enum RGRayReadPeerIdCodec {
    /// Decodes the canonical `PeerId.toInt64()` decimal form without hitting the preconditions of
    /// `PeerId.init(_:)` on arbitrary model-supplied Int64 values.
    static func peerId(from raw: Int64) -> PeerId? {
        guard raw != 0 else {
            return nil
        }
        let data = UInt64(bitPattern: raw)
        let namespaceValue = Int32((data >> 32) & 0x7)
        let idLowBits = data & 0xffffffff
        if namespaceValue == 3 {
            guard (data >> 35) == 0 else {
                return nil
            }
            let idValue = Int64(Int32(bitPattern: UInt32(idLowBits)))
            return PeerId(
                namespace: PeerId.Namespace._internalFromInt32Value(namespaceValue),
                id: PeerId.Id._internalFromInt64Value(idValue)
            )
        }
        let idHighBits = (data >> 35) & 0xffffffff
        let idBits = (idHighBits << 32) | idLowBits
        guard idBits <= 0x00ffffffffffffff else {
            return nil
        }
        let idValue = Int64(bitPattern: idBits)
        return PeerId(
            namespace: PeerId.Namespace._internalFromInt32Value(namespaceValue),
            id: PeerId.Id._internalFromInt64Value(idValue)
        )
    }
}

private enum RGRayReadValidatedOutcome {
    case ok(RayTelegramMessage)
    case protected(String)
    case unavailable(String)
    case forbidden(String)
}

private enum RGRayReadChatInfoLoadOutcome {
    case success(RayTelegramChatInfo)
    case protected(String)
    case notFound
    case unsupported(String)
}

private enum RGRayReadHistoryLoadOutcome {
    case success(messages: [RayTelegramMessage], hasMore: Bool, partial: Bool)
    case protected(String)
    case notFound
}

private struct RGRayReadMissingRef {
    let index: Int
    let ref: RayTelegramMessageRef
    let peerId: PeerId
}

private struct RGRayReadReadMessagesScan {
    let resolved: [Int: RayTelegramMessageRead]
    let missing: [RGRayReadMissingRef]
}

private enum RGRayReadTargetLoadOutcome {
    case found(message: RayTelegramMessage, isForumPeer: Bool)
    case missing
    case protected(String)
    case unavailable(String)
    case forbidden(String)
}

private enum RGRayReadContextLoadOutcome {
    case success(RayTelegramMessageContext)
    case notFound
    case protected(String)
    case unavailable(String)
    case forbidden(String)
}

private struct RGRayReadChatListEntry {
    let info: RayTelegramChatInfo
    let index: ChatListIndex?
}

private struct RGRayReadChatListScan {
    let chats: [RayTelegramChatInfo]
    let hasMore: Bool
    let partial: Bool
}

private enum RGRayReadUnreadLoadOutcome {
    case success(RGRayUnreadBatch)
    case protected(String)
    case unavailable
}

private enum RGRayReadMyMessagesOutcome {
    case success([RayTelegramMessage])
    case protected(String)
    case notFound
    case unavailable(String)
}

private enum RGRayReadMembersOutcome {
    case success([RayTelegramMember])
    case channel
    case protected(String)
    case notFound
    case unavailable(String)
    case unsupported(String)
}

private struct RGRayReadSearchTarget {
    let peerID: Int64
    let threadID: Int64?
}

private enum RGRayReadSearchEngineOutcome {
    case success(messages: [RayTelegramMessage], dropped: Bool, protectedReason: String?, peerMissing: Bool)
}

private enum RGRayReadSearchLocalOutcome {
    case success(messages: [RayTelegramMessage], partial: Bool, potentialMore: Bool, protectedReason: String?, peerMissing: Bool)
}

public final class RGRayReader: RayTelegramReading, @unchecked Sendable {
    /// Resolve IDs locally, never from a model parameter. Content is loaded only by individual tools.
    public static func chatIndex(context: AccountContext, excluding: Set<Int64>) async -> (ordered: [Int64], unread: [Int64], personal: [Int64]) {
        let evaluator = RGRayReadProtectionEvaluator(account: context.account.id.rg)
        return await context.account.postbox.transaction { transaction -> (ordered: [Int64], unread: [Int64], personal: [Int64]) in
            var seen = Set<Int64>()
            var personal: [Int64] = []
            var ordered: [Int64] = []
            var unread: [Int64] = []
            for group in [PeerGroupId.root, Namespaces.PeerGroup.archive] {
                let peers = transaction.getChatListPeers(groupId: group, filterPredicate: nil, additionalFilter: nil)
                let pending = Set(transaction.getUnreadChatListPeerIds(groupId: group, filterPredicate: nil, additionalFilter: nil, stopOnFirstMatch: false))
                for peer in peers {
                    let id = peer.id.toInt64()
                    guard peer.id.namespace != Namespaces.Peer.SecretChat, !excluding.contains(id),
                          seen.insert(id).inserted, RGRayReadPeerIdCodec.peerId(from: id) != nil,
                          !evaluator.evaluate(peerId: peer.id, peer: peer, cachedData: transaction.getPeerCachedData(peerId: peer.id)).isRestrictedForRay else { continue }
                    ordered.append(id)
                    if let user = peer as? TelegramUser, user.botInfo == nil, !user.isDeleted, peer.id != context.account.peerId {
                        personal.append(id)
                    }
                    if pending.contains(peer.id) { unread.append(id) }
                }
            }
            return (ordered, unread, personal)
        }.get()
    }

    public let accountID: RayAccountID

    private let context: AccountContext
    private let snapshot: RayClientContextSnapshot
    private let policy: RayAccessPolicy
    private let isValid: RayValidityCheck
    private let accountRecordId: RGAccountID
    private let accountPeerId: PeerId
    private let folderPredicate: ((ChatListFilterData, PeerId) -> ChatListFilterPredicate)?

    @MainActor
    public init(
        context: AccountContext,
        snapshot: RayClientContextSnapshot,
        policy: RayAccessPolicy,
        folderPredicate: ((ChatListFilterData, PeerId) -> ChatListFilterPredicate)? = nil,
        isValid: @escaping RayValidityCheck
    ) {
        self.context = context
        self.snapshot = snapshot
        self.policy = policy
        self.folderPredicate = folderPredicate
        self.isValid = isValid
        let accountRecordId = context.account.id.rg
        self.accountRecordId = accountRecordId
        self.accountID = RayAccountID(accountRecordId.stringValue)
        self.accountPeerId = context.account.peerId
    }

    // MARK: - Policy and validity

    private var access: RGRayReadAccess {
        return RGRayReadAccess(accountID: self.accountID, snapshot: self.snapshot, policy: self.policy)
    }

    private func stateError() async -> RayTelegramError? {
        if Task.isCancelled {
            return .cancelled
        }
        let valid = await self.isValid()
        if Task.isCancelled {
            return .cancelled
        }
        if !valid {
            return .forbidden("access is no longer valid")
        }
        return nil
    }

    private static func mapAccessError(_ error: RGRayReadToolError) -> RayTelegramError {
        switch error {
        case let .invalidArgument(detail):
            return .failed(detail)
        case let .denied(detail):
            return .forbidden(detail)
        case .unavailable:
            return .unavailable
        case let .failed(detail):
            return .failed(detail)
        case .cancelled:
            return .cancelled
        }
    }

    private static func failureProtection(_ reason: String) -> RayTelegramChatProtection {
        return RayTelegramChatProtection(isHidden: true, reason: reason)
    }

    private static func failedReadMessages(_ refs: [RayTelegramMessageRef], error: RayTelegramError) -> [RayTelegramMessageRead] {
        let status = error == .cancelled ? "cancelled" : "forbidden"
        return refs.map { ref in
            RayTelegramMessageRead(ref: ref, message: nil, status: status, note: error.message)
        }
    }

    private static func stateFailureProtection(_ error: RayTelegramError) -> RayTelegramChatProtection {
        return RayTelegramChatProtection(isHidden: true, reason: error.message)
    }

    private static let readableNamespaces: MessageIdNamespaces = .not(
        Namespaces.Message.allNonRegular
            .union(Namespaces.Message.allEphemeral)
            .union(Set([Namespaces.Message.SecretIncoming]))
    )

    private static func historyAnchor(peerId: PeerId, through date: Date?) -> HistoryViewInputAnchor {
        guard let date else { return .upperBound }
        return .index(MessageIndex.upperBound(peerId: peerId, timestamp: Self.timestamp32(date), namespace: Namespaces.Message.Cloud))
    }

    private static func timestamp32(_ date: Date) -> Int32 {
        let seconds = date.timeIntervalSince1970
        if seconds <= Double(Int32.min) {
            return Int32.min
        }
        if seconds >= Double(Int32.max) {
            return Int32.max
        }
        return Int32(seconds.rounded(.down))
    }

    private static func readStateUnread(_ message: Message, readState: CombinedPeerReadState?) -> Bool {
        guard message.flags.contains(.Incoming) else {
            return false
        }
        guard let readState else {
            return true
        }
        return !readState.isIncomingMessageIndexRead(message.index)
    }

    private static func validatedOutcome(
        message: Message,
        expectedMessageId: MessageId?,
        expectedRef: RayTelegramMessageRef,
        peer: Peer?,
        protection: RayTelegramChatProtection,
        isForumPeer: Bool,
        requestedThreadID: Int64?,
        accountID: RayAccountID,
        accountPeerId: PeerId,
        isUnread: Bool,
        access: RGRayReadAccess
    ) -> RGRayReadValidatedOutcome {
        if let expectedMessageId, message.id != expectedMessageId {
            return .unavailable("message reference does not match the stored message")
        }
        let materializer = RGRayReadMessageMaterializer(
            accountID: accountID,
            accountPeerId: accountPeerId,
            isForumPeer: isForumPeer,
            peer: peer,
            chatProtection: protection,
            requestedThreadID: requestedThreadID
        )
        switch materializer.materialize(message, isUnread: isUnread) {
        case let .protected(reason):
            return .protected(reason)
        case let .unavailable(reason):
            return .unavailable(reason)
        case let .ok(mapped):
            guard mapped.ref.accountID == accountID,
                  mapped.ref.peerID == expectedRef.peerID,
                  mapped.ref.namespace == expectedRef.namespace,
                  mapped.ref.messageID == expectedRef.messageID,
                  RGRayReadRefCodec.isValid(mapped.ref) else {
                return .unavailable("message reference is invalid")
            }
            if let expectedThread = expectedRef.threadID, mapped.ref.threadID != expectedThread {
                return .forbidden("message is outside the requested topic")
            }
            guard access.allowsProtected(ref: mapped.ref, actualThreadID: mapped.ref.threadID) else {
                return .forbidden("message is outside the allowed scope")
            }
            guard RGRayReadContentPolicy.isReadable(mapped, protection: protection) else {
                return .protected("message is not readable")
            }
            return .ok(mapped)
        }
    }

    private static func replyMessageId(of message: Message) -> MessageId? {
        for attribute in message.attributes {
            if let reply = attribute as? ReplyMessageAttribute {
                let replyId = reply.messageId
                guard replyId.id > 0, replyId.namespace >= 0 else {
                    return nil
                }
                return replyId
            }
        }
        return nil
    }

    private func loadProtection(peerId: PeerId) async -> RayTelegramChatProtection {
        let evaluator = RGRayReadProtectionEvaluator(account: self.accountRecordId)
        let value = await rgRayFirst(self.context.account.postbox.transaction { transaction in
            return evaluator.evaluate(
                peerId: peerId,
                peer: transaction.getPeer(peerId),
                cachedData: transaction.getPeerCachedData(peerId: peerId)
            )
        })
        return value ?? Self.failureProtection("protection check interrupted")
    }

    // MARK: - Context

    public func currentChat() async -> RayTelegramCurrentChat? {
        if (await self.stateError()) != nil {
            return nil
        }
        let access = self.access
        guard access.isAccountConsistent, self.policy.allowCurrentChat, let chat = access.currentChat else {
            return nil
        }
        guard chat.peerID != 0,
              let peerId = RGRayReadPeerIdCodec.peerId(from: chat.peerID),
              access.allowsChat(peerID: chat.peerID),
              !chat.protection.isRestrictedForRay,
              chat.canReadHistory else {
            return nil
        }
        let liveProtection = await self.loadProtection(peerId: peerId)
        if (await self.stateError()) != nil {
            return nil
        }
        if liveProtection.isRestrictedForRay {
            return nil
        }
        let threadID = access.currentThreadID
        var threadTitle: String?
        if let threadID {
            let loadedTitle = await self.context.account.postbox.transaction { transaction -> String? in
                return transaction.getMessageHistoryThreadInfo(peerId: peerId, threadId: threadID)?.data.get(MessageHistoryThreadData.self)?.info.title
            }.get()
            if (await self.stateError()) != nil {
                return nil
            }
            let titleProtection = await self.loadProtection(peerId: peerId)
            if (await self.stateError()) != nil {
                return nil
            }
            if titleProtection.isRestrictedForRay {
                return nil
            }
            if let loadedTitle, !loadedTitle.isEmpty {
                threadTitle = loadedTitle
            }
        }
        let selected = access.filterRefs(self.snapshot.selectedMessages)
        return RayTelegramCurrentChat(
            chat: chat,
            threadID: threadID,
            threadTitle: threadTitle,
            selectedMessages: selected
        )
    }

    public func selectedMessages() async -> RayTelegramSelection {
        let empty = RayTelegramSelection(currentChat: nil, currentThreadID: nil, selectedMessages: [], draftText: nil, draftDigest: nil)
        if (await self.stateError()) != nil {
            return empty
        }
        let access = self.access
        guard access.isAccountConsistent, self.policy.allowCurrentChat, let chat = access.currentChat else {
            return empty
        }
        guard chat.peerID != 0,
              let peerId = RGRayReadPeerIdCodec.peerId(from: chat.peerID),
              access.allowsChat(peerID: chat.peerID),
              !chat.protection.isRestrictedForRay,
              chat.canReadHistory else {
            return empty
        }
        let liveProtection = await self.loadProtection(peerId: peerId)
        if (await self.stateError()) != nil {
            return empty
        }
        if liveProtection.isRestrictedForRay {
            return empty
        }
        let threadID = access.currentThreadID
        let selected = access.filterRefs(self.snapshot.selectedMessages)
        guard let state = await rgRayFirst(self.context.engine.peers.getOpaqueChatInterfaceState(peerId: peerId, threadId: threadID)) else { return empty }
        guard await self.stateError() == nil else { return empty }
        var selection = RayTelegramSelection(
            currentChat: chat,
            currentThreadID: threadID,
            selectedMessages: selected,
            draftText: nil,
            draftDigest: self.snapshot.draftDigest
        )
        selection.hasStoredDraft = state?.synchronizeableInputState != nil || state?.mediaDraftState != nil
        return selection
    }

    func folderPeers(named name: String) async -> Result<Set<Int64>, RayTelegramError> {
        if let error = await self.stateError() { return .failure(error) }
        guard let folderPredicate = self.folderPredicate, self.policy.allowSearchOutsideCurrentChat,
              self.policy.allowsTool("tg_list_chats") else { return .failure(.forbidden("folder discovery disabled")) }
        guard let filters = await rgRayFirst(self.context.engine.peers.currentChatListFilters()) else { return .failure(.cancelled) }
        if let error = await self.stateError() { return .failure(error) }
        let hidden = RGSecuritySettings.secretFolderId.value(for: self.accountRecordId)
        let matching = filters.compactMap { filter -> ChatListFilterData? in
            guard case let .filter(id, title, _, data) = filter, id != hidden,
                  title.text.caseInsensitiveCompare(name) == .orderedSame else { return nil }
            return data
        }
        guard let data = matching.first else { return .failure(.notFound) }
        guard matching.count == 1 else { return .failure(.ambiguous("multiple folders with that name")) }
        let predicate = folderPredicate(data, self.accountPeerId)
        guard let ids = await rgRayFirst(self.context.account.postbox.transaction { transaction -> Set<Int64> in
            var peers = transaction.getChatListPeers(groupId: .root, filterPredicate: predicate, additionalFilter: nil)
            if !data.excludeArchived {
                peers += transaction.getChatListPeers(groupId: Namespaces.PeerGroup.archive, filterPredicate: predicate, additionalFilter: nil)
            }
            return Set(peers.map { $0.id.toInt64() } + data.includePeers.pinnedPeers.map { $0.toInt64() })
        }) else { return .failure(.cancelled) }
        if let error = await self.stateError() { return .failure(error) }
        return .success(ids.intersection(self.policy.allowedPeerIDs))
    }

    public func chatInfo(_ chat: RayTelegramChatRef) async -> Result<RayTelegramChatInfo, RayTelegramError> {
        if let error = await self.stateError() {
            return .failure(error)
        }
        guard chat.accountID == self.accountID else {
            return .failure(.forbidden("chat belongs to another account"))
        }
        guard let peerId = RGRayReadPeerIdCodec.peerId(from: chat.peerID) else {
            return .failure(.failed("chat id is invalid"))
        }
        let access = self.access
        if let error = access.checkChat(peerID: chat.peerID, threadID: chat.threadID) {
            return .failure(Self.mapAccessError(error))
        }
        let evaluator = RGRayReadProtectionEvaluator(account: self.accountRecordId)
        let outcome: RGRayReadChatInfoLoadOutcome = await self.context.account.postbox.transaction { transaction in
            guard let peer = transaction.getPeer(peerId) else {
                return .notFound
            }
            let protection = evaluator.evaluate(peerId: peerId, peer: peer, cachedData: transaction.getPeerCachedData(peerId: peerId))
            guard !protection.isRestrictedForRay else {
                return .protected(protection.reason ?? "chat is protected")
            }
            let materializer = RGRayReadChatMaterializer(
                accountID: self.accountID,
                accountPeerId: self.accountPeerId,
                isCurrent: access.isCurrent(peerID: chat.peerID),
                threadID: chat.threadID,
                protection: protection
            )
            guard let info = materializer.makeInfo(peer: peer, peerId: peerId, transaction: transaction) else {
                return .unsupported("chat type is not supported")
            }
            return .success(info)
        }.get()
        if let error = await self.stateError() {
            return .failure(error)
        }
        switch outcome {
        case let .success(info):
            guard info.peerID == chat.peerID else {
                return .failure(.failed("chat info does not match the requested chat"))
            }
            return .success(info)
        case let .protected(reason):
            return .failure(.protected(reason: reason))
        case .notFound:
            return .failure(.notFound)
        case let .unsupported(reason):
            return .failure(.unsupported(reason))
        }
    }

    public func protection(of chat: RayTelegramChatRef) async -> RayTelegramChatProtection {
        if let error = await self.stateError() {
            return Self.stateFailureProtection(error)
        }
        guard chat.accountID == self.accountID, RGRayReadRefCodec.isValidPeerID(chat.peerID) else {
            return Self.failureProtection("chat is outside the allowed scope")
        }
        guard let peerId = RGRayReadPeerIdCodec.peerId(from: chat.peerID) else {
            return Self.failureProtection("chat is not found")
        }
        let access = self.access
        if let error = access.checkChat(peerID: chat.peerID, threadID: chat.threadID) {
            return Self.failureProtection(Self.mapAccessError(error).message)
        }
        let protection = await self.loadProtection(peerId: peerId)
        if let error = await self.stateError() {
            return Self.stateFailureProtection(error)
        }
        return protection
    }

    // MARK: - Reading

    public func readMessages(_ refs: [RayTelegramMessageRef]) async -> [RayTelegramMessageRead] {
        if refs.isEmpty {
            return []
        }
        let initialError = await self.stateError()
        let access = self.access
        var outcomes = [Int: RayTelegramMessageRead]()

        var processable: [(index: Int, ref: RayTelegramMessageRef, peerId: PeerId)] = []
        for (index, ref) in refs.enumerated() {
            if let initialError {
                outcomes[index] = RayTelegramMessageRead(ref: ref, message: nil, status: initialError == .cancelled ? "cancelled" : "forbidden", note: initialError.message)
                continue
            }
            if index >= RGRayReadLimits.maxReadRefs {
                outcomes[index] = RayTelegramMessageRead(ref: ref, message: nil, status: "unavailable", note: "too many references")
                continue
            }
            if ref.accountID != self.accountID {
                outcomes[index] = RayTelegramMessageRead(ref: ref, message: nil, status: "forbidden", note: "reference belongs to another account")
                continue
            }
            if let error = access.checkMessageRef(ref) {
                switch error {
                case let .invalidArgument(detail):
                    outcomes[index] = RayTelegramMessageRead(ref: ref, message: nil, status: "unavailable", note: detail)
                case let .denied(detail):
                    outcomes[index] = RayTelegramMessageRead(ref: ref, message: nil, status: "forbidden", note: detail)
                default:
                    outcomes[index] = RayTelegramMessageRead(ref: ref, message: nil, status: "unavailable", note: error.message)
                }
                continue
            }
            guard let peerId = RGRayReadPeerIdCodec.peerId(from: ref.peerID) else {
                outcomes[index] = RayTelegramMessageRead(ref: ref, message: nil, status: "unavailable", note: "reference is malformed")
                continue
            }
            processable.append((index, ref, peerId))
        }

        if !processable.isEmpty && initialError == nil {
            let evaluator = RGRayReadProtectionEvaluator(account: self.accountRecordId)
            let scan: RGRayReadReadMessagesScan = await self.context.account.postbox.transaction { transaction in
                var resolved: [Int: RayTelegramMessageRead] = [:]
                var missing: [RGRayReadMissingRef] = []
                var peerProtections: [PeerId: RayTelegramChatProtection] = [:]
                var readStates: [PeerId: CombinedPeerReadState?] = [:]
                var forumFlags: [PeerId: Bool] = [:]

                for item in processable {
                    let peer = transaction.getPeer(item.peerId)
                    let protection: RayTelegramChatProtection
                    if let cachedProtection = peerProtections[item.peerId] {
                        protection = cachedProtection
                    } else {
                        let loadedProtection = evaluator.evaluate(
                            peerId: item.peerId,
                            peer: peer,
                            cachedData: transaction.getPeerCachedData(peerId: item.peerId)
                        )
                        peerProtections[item.peerId] = loadedProtection
                        protection = loadedProtection
                    }
                    guard let peer else {
                        resolved[item.index] = RayTelegramMessageRead(ref: item.ref, message: nil, status: "not_found", note: "chat is not found")
                        continue
                    }
                    guard !protection.isRestrictedForRay else {
                        resolved[item.index] = RayTelegramMessageRead(
                            ref: item.ref,
                            message: nil,
                            status: "protected",
                            note: protection.reason ?? "chat is protected"
                        )
                        continue
                    }
                    let messageId = MessageId(peerId: item.peerId, namespace: item.ref.namespace, id: item.ref.messageID)
                    guard let message = transaction.getMessage(messageId) else {
                        missing.append(RGRayReadMissingRef(index: item.index, ref: item.ref, peerId: item.peerId))
                        continue
                    }
                    let readState: CombinedPeerReadState?
                    if let cached = readStates[item.peerId] {
                        readState = cached
                    } else {
                        let loaded = transaction.getCombinedPeerReadState(item.peerId)
                        readStates[item.peerId] = loaded
                        readState = loaded
                    }
                    let isForum: Bool
                    if let cached = forumFlags[item.peerId] {
                        isForum = cached
                    } else {
                        let loaded = RGRayReadPeerTypeResolver.isForum(peer)
                        forumFlags[item.peerId] = loaded
                        isForum = loaded
                    }
                    let requestedThread = item.ref.threadID ?? (access.isCurrent(peerID: item.ref.peerID) ? access.currentThreadID : nil)
                    let isUnread = Self.readStateUnread(message, readState: readState)
                    switch Self.validatedOutcome(
                        message: message,
                        expectedMessageId: messageId,
                        expectedRef: item.ref,
                        peer: peer,
                        protection: protection,
                        isForumPeer: isForum,
                        requestedThreadID: requestedThread,
                        accountID: self.accountID,
                        accountPeerId: self.accountPeerId,
                        isUnread: isUnread,
                        access: access
                    ) {
                    case let .ok(mapped):
                        resolved[item.index] = RayTelegramMessageRead(ref: mapped.ref, message: mapped, status: "ok", note: nil)
                    case let .protected(reason):
                        resolved[item.index] = RayTelegramMessageRead(ref: item.ref, message: nil, status: "protected", note: reason)
                    case let .forbidden(reason):
                        resolved[item.index] = RayTelegramMessageRead(ref: item.ref, message: nil, status: "forbidden", note: reason)
                    case let .unavailable(reason):
                        resolved[item.index] = RayTelegramMessageRead(ref: item.ref, message: nil, status: "unavailable", note: reason)
                    }
                }
                return RGRayReadReadMessagesScan(resolved: resolved, missing: missing)
            }.get()

            if let error = await self.stateError() {
                return Self.failedReadMessages(refs, error: error)
            }
            for (index, value) in scan.resolved {
                outcomes[index] = value
            }
            for item in scan.missing {
                if let error = await self.stateError() {
                    return Self.failedReadMessages(refs, error: error)
                }
                if item.ref.namespace != Namespaces.Message.Cloud {
                    outcomes[item.index] = RayTelegramMessageRead(ref: item.ref, message: nil, status: "not_found", note: "message is not available locally")
                    continue
                }
                let messageId = MessageId(peerId: item.peerId, namespace: item.ref.namespace, id: item.ref.messageID)
                let downloaded = await self.context.engine.messages.downloadMessage(messageId: messageId).get()
                if let error = await self.stateError() {
                    return Self.failedReadMessages(refs, error: error)
                }
                guard let downloaded else {
                    outcomes[item.index] = RayTelegramMessageRead(ref: item.ref, message: nil, status: "not_found", note: "message is not available")
                    continue
                }
                let downloadedMessage = downloaded._asMessage()
                guard downloadedMessage.id == messageId else {
                    outcomes[item.index] = RayTelegramMessageRead(ref: item.ref, message: nil, status: "unavailable", note: "message reference does not match")
                    continue
                }
                let materialized: RGRayReadValidatedOutcome = await self.context.account.postbox.transaction { transaction in
                    guard let peer = transaction.getPeer(item.peerId) else {
                        return .unavailable("chat is not available")
                    }
                    let protection = evaluator.evaluate(
                        peerId: item.peerId,
                        peer: peer,
                        cachedData: transaction.getPeerCachedData(peerId: item.peerId)
                    )
                    guard !protection.isRestrictedForRay else {
                        return .protected(protection.reason ?? "chat is protected")
                    }
                    let readState = transaction.getCombinedPeerReadState(item.peerId)
                    let requestedThread = item.ref.threadID ?? (access.isCurrent(peerID: item.ref.peerID) ? access.currentThreadID : nil)
                    let isUnread = Self.readStateUnread(downloadedMessage, readState: readState)
                    return Self.validatedOutcome(
                        message: downloadedMessage,
                        expectedMessageId: messageId,
                        expectedRef: item.ref,
                        peer: peer,
                        protection: protection,
                        isForumPeer: RGRayReadPeerTypeResolver.isForum(peer),
                        requestedThreadID: requestedThread,
                        accountID: self.accountID,
                        accountPeerId: self.accountPeerId,
                        isUnread: isUnread,
                        access: access
                    )
                }.get()
                if let error = await self.stateError() {
                    return Self.failedReadMessages(refs, error: error)
                }
                switch materialized {
                case let .ok(mapped):
                    outcomes[item.index] = RayTelegramMessageRead(ref: mapped.ref, message: mapped, status: "ok", note: nil)
                case let .protected(reason):
                    outcomes[item.index] = RayTelegramMessageRead(ref: item.ref, message: nil, status: "protected", note: reason)
                case let .forbidden(reason):
                    outcomes[item.index] = RayTelegramMessageRead(ref: item.ref, message: nil, status: "forbidden", note: reason)
                case let .unavailable(reason):
                    outcomes[item.index] = RayTelegramMessageRead(ref: item.ref, message: nil, status: "unavailable", note: reason)
                }
            }
        }

        var results: [RayTelegramMessageRead] = []
        results.reserveCapacity(refs.count)
        for (index, ref) in refs.enumerated() {
            if let outcome = outcomes[index] {
                results.append(outcome)
            } else {
                results.append(RayTelegramMessageRead(ref: ref, message: nil, status: "unavailable", note: "message was not processed"))
            }
        }
        return results
    }

    public func chatHistory(_ request: RayTelegramHistoryRequest) async -> Result<RayTelegramHistoryPage, RayTelegramError> {
        if let error = await self.stateError() {
            return .failure(error)
        }
        guard request.chat.accountID == self.accountID else {
            return .failure(.forbidden("chat belongs to another account"))
        }
        guard let peerId = RGRayReadPeerIdCodec.peerId(from: request.chat.peerID) else {
            return .failure(.failed("chat id is invalid"))
        }
        guard request.limit > 0 else {
            return .failure(.failed("limit must be positive"))
        }
        if let before = request.beforeMessageID, before <= 0 {
            return .failure(.failed("before message id must be positive"))
        }
        if let offset = request.offsetID, offset < 0 {
            return .failure(.failed("offset message id must not be negative"))
        }
        if let topic = request.topicID, topic <= 0 {
            return .failure(.failed("topic id must be positive"))
        }
        if let from = request.fromDate, let to = request.toDate, from > to {
            return .failure(.failed("from date is later than to date"))
        }
        let access = self.access
        let explicitTopic = request.topicID ?? request.chat.threadID
        if let error = access.checkChat(peerID: request.chat.peerID, threadID: explicitTopic) {
            return .failure(Self.mapAccessError(error))
        }
        let scopeThread = explicitTopic ?? access.effectiveThreadID(peerID: request.chat.peerID, requested: nil)
        let limit = min(request.limit, max(1, self.policy.maxHistoryLimit), RGRayReadLimits.maxHistoryLimit)
        let evaluator = RGRayReadProtectionEvaluator(account: self.accountRecordId)
        let outcome: RGRayReadHistoryLoadOutcome = await self.context.account.postbox.transaction { transaction in
            guard let peer = transaction.getPeer(peerId) else {
                return .notFound
            }
            let protection = evaluator.evaluate(peerId: peerId, peer: peer, cachedData: transaction.getPeerCachedData(peerId: peerId))
            guard !protection.isRestrictedForRay else {
                return .protected(protection.reason ?? "chat is protected")
            }
            let anchorID: Int32?
            if let before = request.beforeMessageID, before > 0 {
                anchorID = before
            } else if let offset = request.offsetID, offset > 0 {
                anchorID = offset
            } else {
                anchorID = nil
            }
            let anchor: HistoryViewInputAnchor
            if let anchorID {
                anchor = .message(MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: anchorID))
            } else {
                anchor = Self.historyAnchor(peerId: peerId, through: request.toDate)
            }
            let count = min(200, max(limit * 4, limit + 40))
            let view = transaction.getMessagesHistoryViewState(
                input: .single(peerId: peerId, threadId: scopeThread),
                ignoreMessagesInTimestampRange: nil,
                ignoreMessageIds: Set(),
                count: count,
                clipHoles: true,
                anchor: anchor,
                namespaces: RGRayReader.readableNamespaces
            )
            let readState = transaction.getCombinedPeerReadState(peerId)
            let isForum = RGRayReadPeerTypeResolver.isForum(peer)
            let materializerRequestedThread = scopeThread
            var messages: [RayTelegramMessage] = []
            var seen = Set<RayTelegramMessageRef>()
            var partial = view.holeEarlier || view.isLoading
            for entry in view.entries.reversed() {
                let message = entry.message
                if let before = request.beforeMessageID, before > 0, message.id.id >= before {
                    continue
                }
                if let offset = request.offsetID, offset > 0, message.id.id >= offset {
                    continue
                }
                if let from = request.fromDate, message.timestamp < Self.timestamp32(from) {
                    continue
                }
                if let to = request.toDate, message.timestamp > Self.timestamp32(to) {
                    continue
                }
                let expectedRef = RayTelegramMessageRef(
                    accountID: self.accountID,
                    peerID: request.chat.peerID,
                    namespace: message.id.namespace,
                    messageID: message.id.id,
                    threadID: scopeThread
                )
                let isUnread = Self.readStateUnread(message, readState: readState)
                switch Self.validatedOutcome(
                    message: message,
                    expectedMessageId: nil,
                    expectedRef: expectedRef,
                    peer: peer,
                    protection: protection,
                    isForumPeer: isForum,
                    requestedThreadID: materializerRequestedThread,
                    accountID: self.accountID,
                    accountPeerId: self.accountPeerId,
                    isUnread: isUnread,
                    access: access
                ) {
                case let .ok(mapped):
                    guard RGRayReadContentPolicy.matchesTopic(mapped, topicID: scopeThread),
                          RGRayReadContentPolicy.matchesDate(mapped.date, from: request.fromDate, to: request.toDate) else {
                        continue
                    }
                    guard seen.insert(mapped.ref).inserted else {
                        continue
                    }
                    messages.append(mapped)
                    if messages.count > limit {
                        break
                    }
                case .protected, .unavailable:
                    partial = true
                case .forbidden:
                    partial = true
                }
            }
            let potentialMore = messages.count > limit || view.holeEarlier || view.isLoading || view.entries.count >= count
            if messages.count > limit {
                messages.removeLast(messages.count - limit)
            }
            messages.sort { lhs, rhs in
                if lhs.date != rhs.date {
                    return lhs.date > rhs.date
                }
                if lhs.ref.messageID != rhs.ref.messageID {
                    return lhs.ref.messageID > rhs.ref.messageID
                }
                return lhs.ref.peerID > rhs.ref.peerID
            }
            return .success(messages: messages, hasMore: potentialMore, partial: partial)
        }.get()
        if let error = await self.stateError() {
            return .failure(error)
        }
        switch outcome {
        case let .success(messages, hasMore, partial):
            var note: String?
            if partial {
                note = "partial local result: some messages are unavailable locally or hidden"
            }
            let nextCursor = hasMore ? messages.last?.ref.messageID : nil
            return .success(RayTelegramHistoryPage(
                messages: messages,
                hasMore: hasMore,
                nextCursor: nextCursor,
                partial: partial,
                note: note
            ))
        case let .protected(reason):
            return .failure(.protected(reason: reason))
        case .notFound:
            return .failure(.notFound)
        }
    }

    func searchChatInfo(_ chats: [RayTelegramChatRef]) async -> Result<[Int64: RayTelegramChatInfo], RayTelegramError> {
        if let error = await self.stateError() { return .failure(error) }
        let access = self.access
        let evaluator = RGRayReadProtectionEvaluator(account: self.accountRecordId)
        guard let infos = await rgRayFirst(self.context.account.postbox.transaction { transaction -> [Int64: RayTelegramChatInfo] in
            var result: [Int64: RayTelegramChatInfo] = [:]
            for chat in chats.prefix(RGRayReadLimits.maxSearchLimit) {
                guard chat.accountID == self.accountID, access.checkChat(peerID: chat.peerID, threadID: chat.threadID) == nil,
                      access.checkSearch(peerID: chat.peerID, includeOtherChats: false) == nil,
                      let id = RGRayReadPeerIdCodec.peerId(from: chat.peerID), let peer = transaction.getPeer(id) else { continue }
                let protection = evaluator.evaluate(peerId: id, peer: peer, cachedData: transaction.getPeerCachedData(peerId: id))
                let materializer = RGRayReadChatMaterializer(accountID: self.accountID, accountPeerId: self.accountPeerId,
                    isCurrent: access.isCurrent(peerID: chat.peerID), threadID: chat.threadID, protection: protection)
                guard let info = materializer.makeInfo(peer: peer, peerId: id, transaction: transaction),
                      info.peerID == chat.peerID, RGRayReadContentPolicy.isReadableChat(info) else { continue }
                result[chat.peerID] = info
            }
            return result
        }) else { return .failure(.cancelled) }
        if let error = await self.stateError() { return .failure(error) }
        return .success(infos)
    }

    public func searchMessages(_ request: RayTelegramSearchRequest) async -> Result<RayTelegramSearchResponse, RayTelegramError> {
        await self.searchPage(request, maximum: RGRayReadLimits.maxSearchLimit)
    }

    private func searchPage(_ request: RayTelegramSearchRequest, maximum: Int) async -> Result<RayTelegramSearchResponse, RayTelegramError> {
        if let error = await self.stateError() {
            return .failure(error)
        }
        let access = self.access
        guard request.limit > 0 else {
            return .failure(.failed("limit must be positive"))
        }
        guard request.offset >= 0, request.offset <= 1_000 else {
            return .failure(.failed("offset is out of range"))
        }
        if let topic = request.topicID, topic <= 0 {
            return .failure(.failed("topic id must be positive"))
        }
        if let from = request.fromDate, let to = request.toDate, from > to {
            return .failure(.failed("from date is later than to date"))
        }
        let rawQuery = request.query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if rawQuery.count > 1_000 {
            return .failure(.failed("query is too long"))
        }
        if let chat = request.chat, chat.accountID != self.accountID {
            return .failure(.forbidden("chat belongs to another account"))
        }
        if let chat = request.chat, RGRayReadPeerIdCodec.peerId(from: chat.peerID) == nil {
            return .failure(.failed("chat id is invalid"))
        }
        if let error = access.checkSearch(peerID: request.chat?.peerID, includeOtherChats: request.includeOtherChats) {
            return .failure(Self.mapAccessError(error))
        }
        if let error = await self.stateError() {
            return .failure(error)
        }
        var fromPeerId: PeerId?
        if let fromUserID = request.fromUserID {
            guard let parsed = RGRayReadPeerIdCodec.peerId(from: fromUserID) else {
                return .failure(.failed("from user id is invalid"))
            }
            fromPeerId = parsed
        }

        var targets: [RGRayReadSearchTarget] = []
        if let chat = request.chat {
            let explicitTopic = request.topicID ?? chat.threadID
            let effectiveTopic = explicitTopic ?? (access.isCurrent(peerID: chat.peerID) ? access.currentThreadID : nil)
            if let error = access.checkChat(peerID: chat.peerID, threadID: explicitTopic) {
                return .failure(Self.mapAccessError(error))
            }
            targets.append(RGRayReadSearchTarget(peerID: chat.peerID, threadID: effectiveTopic))
        } else {
            if access.isAccountConsistent, self.policy.allowCurrentChat, let current = access.currentChat, RGRayReadPeerIdCodec.peerId(from: current.peerID) != nil, access.allowsChat(peerID: current.peerID) {
                targets.append(RGRayReadSearchTarget(peerID: current.peerID, threadID: access.currentThreadID))
            } else if !request.includeOtherChats {
                return .failure(.unavailable)
            }
        }

        let chatOffset = request.chatOffset ?? 0
        guard (0 ... 1_000_000).contains(chatOffset), chatOffset == 0 || request.includeOtherChats else {
            return .failure(.failed("invalid chat offset"))
        }
        if request.includeOtherChats {
            var visited = Set(targets.map(\.peerID))
            for peerID in access.searchableOtherPeerIDs where visited.insert(peerID).inserted {
                if targets.count > chatOffset + 20 { break }
                if RGRayReadPeerIdCodec.peerId(from: peerID) != nil {
                    targets.append(RGRayReadSearchTarget(peerID: peerID, threadID: nil))
                }
            }
        }
        targets = Array(targets.dropFirst(chatOffset).prefix(21))
        if targets.isEmpty {
            return .failure(.unavailable)
        }
        var targetsTruncated = false
        if targets.count > 20 {
            targets = Array(targets.prefix(20))
            targetsTruncated = true
        }

        let limit = min(request.limit, maximum)
        let offset = request.offset
        let searchLimit = min(100, max(limit + offset + 20, 30))
        let hasQuery = !rawQuery.isEmpty
        var collected: [RayTelegramMessage] = []
        var partial = targetsTruncated
        var potentialMore = false
        var requiresNetwork = false
        var anyFoundPeer = false
        var skippedOrFailed = targetsTruncated
        var protectedReasons: [String] = []

        // Single-peer subrequests run the same access and post-read checks. Merge
        // before applying the global offset so network timing cannot reorder hits.
        var serialTargets = targets
        if targets.count > 1 {
            serialTargets = []
            let depth = min(100, limit + offset)
            for start in stride(from: 0, to: targets.count, by: 3) {
                if let error = await self.stateError() { return .failure(error) }
                let chunk = targets[start...].prefix(3)
                let pages = await withTaskGroup(of: Result<RayTelegramSearchResponse, RayTelegramError>.self) { group in
                    for target in chunk {
                        let chat = RayTelegramChatRef(accountID: self.accountID, peerID: target.peerID, threadID: target.threadID)
                        var single = RayTelegramSearchRequest(query: request.query, chat: chat, topicID: target.threadID,
                            fromUserID: request.fromUserID, fromDate: request.fromDate, toDate: request.toDate, limit: depth)
                        single.kind = request.kind
                        group.addTask { [single] in await self.searchPage(single, maximum: depth) }
                    }
                    var results: [Result<RayTelegramSearchResponse, RayTelegramError>] = []
                    for await result in group { results.append(result) }
                    return results
                }
                if let error = await self.stateError() { return .failure(error) }
                for page in pages {
                    switch page {
                    case let .success(value):
                        anyFoundPeer = true
                        collected.append(contentsOf: value.hits)
                        partial = partial || value.partial || (value.hasMore && depth < limit + offset)
                        potentialMore = potentialMore || value.hasMore
                        requiresNetwork = requiresNetwork || value.requiresNetwork
                    case .failure(.cancelled):
                        return .failure(.cancelled)
                    case let .failure(.forbidden(reason)):
                        return .failure(.forbidden(reason))
                    case .failure:
                        skippedOrFailed = true
                        partial = true
                    }
                }
            }
        }
        for target in serialTargets {
            if let error = await self.stateError() {
                return .failure(error)
            }
            guard let targetPeerId = RGRayReadPeerIdCodec.peerId(from: target.peerID) else {
                skippedOrFailed = true
                partial = true
                continue
            }
            let targetProtection = await self.loadProtection(peerId: targetPeerId)
            if let error = await self.stateError() {
                return .failure(error)
            }
            if targetProtection.isRestrictedForRay {
                let reason = targetProtection.reason ?? "chat is protected"
                protectedReasons.append(reason)
                partial = true
                skippedOrFailed = true
                continue
            }
            if hasQuery {
                requiresNetwork = true
                let location = SearchMessagesLocation.peer(
                    peerId: targetPeerId,
                    fromId: fromPeerId,
                    tags: nil,
                    reactions: nil,
                    threadId: target.threadID,
                    minDate: request.fromDate.map { Self.timestamp32($0) },
                    maxDate: request.toDate.map { Self.timestamp32($0) }
                )
                guard let searchResult = await rgRayFirst(self.context.engine.messages.searchMessages(
                    location: location,
                    query: rawQuery,
                    state: nil,
                    centerId: nil,
                    limit: Int32(searchLimit)
                )) else { return .failure(Task.isCancelled ? .cancelled : .unavailable) }
                if let error = await self.stateError() {
                    return .failure(error)
                }
                let (result, _) = searchResult
                potentialMore = potentialMore || !result.completed || result.messages.count >= searchLimit || Int(result.totalCount) > result.messages.count
                let evaluator = RGRayReadProtectionEvaluator(account: self.accountRecordId)
                let targetThread = target.threadID
                guard let materialized = await rgRayFirst(self.context.account.postbox.transaction { transaction -> RGRayReadSearchEngineOutcome in
                    guard let peer = transaction.getPeer(targetPeerId) else {
                        return .success(messages: [], dropped: false, protectedReason: nil, peerMissing: true)
                    }
                    let protection = evaluator.evaluate(
                        peerId: targetPeerId,
                        peer: peer,
                        cachedData: transaction.getPeerCachedData(peerId: targetPeerId)
                    )
                    if protection.isRestrictedForRay {
                        return .success(messages: [], dropped: false, protectedReason: protection.reason ?? "chat is protected", peerMissing: false)
                    }
                    let readState = transaction.getCombinedPeerReadState(targetPeerId)
                    let isForum = RGRayReadPeerTypeResolver.isForum(peer)
                    var messages: [RayTelegramMessage] = []
                    var dropped = false
                    for message in result.messages {
                        guard message.id.peerId == targetPeerId else {
                            dropped = true
                            continue
                        }
                        let expectedRef = RayTelegramMessageRef(
                            accountID: self.accountID,
                            peerID: target.peerID,
                            namespace: message.id.namespace,
                            messageID: message.id.id,
                            threadID: targetThread
                        )
                        let isUnread = Self.readStateUnread(message, readState: readState)
                        switch Self.validatedOutcome(
                            message: message,
                            expectedMessageId: message.id,
                            expectedRef: expectedRef,
                            peer: peer,
                            protection: protection,
                            isForumPeer: isForum,
                            requestedThreadID: targetThread,
                            accountID: self.accountID,
                            accountPeerId: self.accountPeerId,
                            isUnread: isUnread,
                            access: access
                        ) {
                        case let .ok(mapped):
                            if let kind = request.kind, mapped.kind != kind { continue }
                            if let fromUserID = request.fromUserID, mapped.authorID != fromUserID {
                                continue
                            }
                            if !RGRayReadContentPolicy.matchesDate(mapped.date, from: request.fromDate, to: request.toDate) {
                                continue
                            }
                            if let targetThread, !RGRayReadContentPolicy.matchesTopic(mapped, topicID: targetThread) {
                                continue
                            }
                            messages.append(mapped)
                        case .protected, .unavailable, .forbidden:
                            dropped = true
                        }
                    }
                    return .success(messages: messages, dropped: dropped, protectedReason: nil, peerMissing: false)
                }) else { return .failure(.cancelled) }
                if let error = await self.stateError() {
                    return .failure(error)
                }
                switch materialized {
                case let .success(messages, dropped, protectedReason, peerMissing):
                    if let protectedReason {
                        protectedReasons.append(protectedReason)
                        partial = true
                        skippedOrFailed = true
                    } else if peerMissing {
                        partial = true
                        skippedOrFailed = true
                    } else {
                        anyFoundPeer = true
                        collected.append(contentsOf: messages)
                        if dropped {
                            partial = true
                        }
                    }
                }
            } else {
                let evaluator = RGRayReadProtectionEvaluator(account: self.accountRecordId)
                let targetThread = target.threadID
                let scanCount = min(400, max(100, (limit + offset) * 4))
                let maxItems = min(200, offset + limit + 20)
                guard let local = await rgRayFirst(self.context.account.postbox.transaction { transaction -> RGRayReadSearchLocalOutcome in
                    guard let peer = transaction.getPeer(targetPeerId) else {
                        return .success(messages: [], partial: false, potentialMore: false, protectedReason: nil, peerMissing: true)
                    }
                    let protection = evaluator.evaluate(
                        peerId: targetPeerId,
                        peer: peer,
                        cachedData: transaction.getPeerCachedData(peerId: targetPeerId)
                    )
                    if protection.isRestrictedForRay {
                        return .success(messages: [], partial: false, potentialMore: false, protectedReason: protection.reason ?? "chat is protected", peerMissing: false)
                    }
                    let view = transaction.getMessagesHistoryViewState(
                        input: .single(peerId: targetPeerId, threadId: targetThread),
                        ignoreMessagesInTimestampRange: nil,
                        ignoreMessageIds: Set(),
                        count: scanCount,
                        clipHoles: true,
                        anchor: Self.historyAnchor(peerId: targetPeerId, through: request.toDate),
                        namespaces: RGRayReader.readableNamespaces
                    )
                    let readState = transaction.getCombinedPeerReadState(targetPeerId)
                    let isForum = RGRayReadPeerTypeResolver.isForum(peer)
                    var messages: [RayTelegramMessage] = []
                    var dropped = false
                    var truncated = false
                    for entry in view.entries.reversed() {
                        let message = entry.message
                        let expectedRef = RayTelegramMessageRef(
                            accountID: self.accountID,
                            peerID: target.peerID,
                            namespace: message.id.namespace,
                            messageID: message.id.id,
                            threadID: targetThread
                        )
                        switch Self.validatedOutcome(
                            message: message,
                            expectedMessageId: nil,
                            expectedRef: expectedRef,
                            peer: peer,
                            protection: protection,
                            isForumPeer: isForum,
                            requestedThreadID: targetThread,
                            accountID: self.accountID,
                            accountPeerId: self.accountPeerId,
                            isUnread: Self.readStateUnread(message, readState: readState),
                            access: access
                        ) {
                        case let .ok(mapped):
                            if let kind = request.kind, mapped.kind != kind { continue }
                            if let fromUserID = request.fromUserID, mapped.authorID != fromUserID {
                                continue
                            }
                            if !RGRayReadContentPolicy.matchesDate(mapped.date, from: request.fromDate, to: request.toDate) {
                                continue
                            }
                            if let targetThread, !RGRayReadContentPolicy.matchesTopic(mapped, topicID: targetThread) {
                                continue
                            }
                            messages.append(mapped)
                            if messages.count >= maxItems {
                                truncated = true
                                break
                            }
                        case .protected, .unavailable, .forbidden:
                            dropped = true
                        }
                    }
                    let potential = truncated || view.holeEarlier || view.isLoading || view.entries.count >= scanCount
                    return .success(
                        messages: messages,
                        partial: dropped || view.holeEarlier || view.isLoading,
                        potentialMore: potential,
                        protectedReason: nil,
                        peerMissing: false
                    )
                }) else { return .failure(.cancelled) }
                if let error = await self.stateError() {
                    return .failure(error)
                }
                switch local {
                case let .success(messages, targetPartial, targetPotential, protectedReason, peerMissing):
                    if let protectedReason {
                        protectedReasons.append(protectedReason)
                        partial = true
                        skippedOrFailed = true
                    } else if peerMissing {
                        partial = true
                        skippedOrFailed = true
                    } else {
                        anyFoundPeer = true
                        collected.append(contentsOf: messages)
                        if targetPartial {
                            partial = true
                        }
                        if targetPotential {
                            potentialMore = true
                        }
                    }
                }
            }
        }

        if !anyFoundPeer && !targetsTruncated {
            if let reason = protectedReasons.first {
                return .failure(.protected(reason: reason))
            }
            return .failure(skippedOrFailed ? .notFound : .unavailable)
        }

        var unique: [RayTelegramMessage] = []
        var seen = Set<RayTelegramMessageRef>()
        for message in collected {
            guard message.ref.accountID == self.accountID,
                  RGRayReadRefCodec.isValid(message.ref),
                  access.allowsChat(peerID: message.ref.peerID) else {
                partial = true
                continue
            }
            guard seen.insert(message.ref).inserted else {
                continue
            }
            if let reference = message.replyTo, !RGRayReadRefCodec.isValid(reference) {
                continue
            }
            unique.append(message)
        }
        unique.sort { lhs, rhs in
            if lhs.date != rhs.date {
                return lhs.date > rhs.date
            }
            if lhs.ref.messageID != rhs.ref.messageID {
                return lhs.ref.messageID > rhs.ref.messageID
            }
            return lhs.ref.peerID > rhs.ref.peerID
        }
        let totalMatches = unique.count
        if offset > 0 {
            unique = Array(unique.dropFirst(min(offset, unique.count)))
        }
        if unique.count > limit {
            unique = Array(unique.prefix(limit))
        }
        let hasMore = potentialMore || totalMatches > offset + limit
        let scopeParts = targets.map { target -> String in
            if let threadID = target.threadID {
                return "chat \(target.peerID) topic \(threadID)"
            }
            return "chat \(target.peerID)"
        }
        var scope = scopeParts.joined(separator: ", ")
        if scope.count > 200 {
            scope = String(scope.prefix(200))
        }
        var note: String?
        if partial {
            note = "partial result: some permitted chats or messages were unavailable, protected, or not all results were loaded locally"
        }
        var response = RayTelegramSearchResponse(
            hits: unique,
            hasMore: hasMore,
            partial: partial || potentialMore,
            scopeDescription: scope,
            note: note,
            requiresNetwork: requiresNetwork
        )
        if targetsTruncated { response.nextChatOffset = chatOffset + targets.count }
        return .success(response)
    }

    public func messageContext(for ref: RayTelegramMessageRef, before: Int, after: Int) async -> Result<RayTelegramMessageContext, RayTelegramError> {
        if let error = await self.stateError() {
            return .failure(error)
        }
        guard ref.accountID == self.accountID else {
            return .failure(.forbidden("reference belongs to another account"))
        }
        let access = self.access
        if let error = access.checkMessageRef(ref) {
            return .failure(Self.mapAccessError(error))
        }
        guard let peerId = RGRayReadPeerIdCodec.peerId(from: ref.peerID) else {
            return .failure(.failed("reference is malformed"))
        }
        guard before >= 0, after >= 0 else {
            return .failure(.failed("context window must not be negative"))
        }
        guard before <= RGRayReadLimits.maxContextWindow, after <= RGRayReadLimits.maxContextWindow else {
            return .failure(.failed("context window is out of range"))
        }
        let requestedThread = ref.threadID ?? (access.isCurrent(peerID: ref.peerID) ? access.currentThreadID : nil)
        let evaluator = RGRayReadProtectionEvaluator(account: self.accountRecordId)
        let messageId = MessageId(peerId: peerId, namespace: ref.namespace, id: ref.messageID)
        guard let targetOutcome = await rgRayFirst(self.context.account.postbox.transaction { transaction -> RGRayReadTargetLoadOutcome in
            guard let peer = transaction.getPeer(peerId) else {
                return .missing
            }
            let protection = evaluator.evaluate(peerId: peerId, peer: peer, cachedData: transaction.getPeerCachedData(peerId: peerId))
            guard !protection.isRestrictedForRay else {
                return .protected(protection.reason ?? "chat is protected")
            }
            guard let message = transaction.getMessage(messageId) else {
                return .missing
            }
            let readState = transaction.getCombinedPeerReadState(peerId)
            switch Self.validatedOutcome(
                message: message,
                expectedMessageId: messageId,
                expectedRef: ref,
                peer: peer,
                protection: protection,
                isForumPeer: RGRayReadPeerTypeResolver.isForum(peer),
                requestedThreadID: requestedThread,
                accountID: self.accountID,
                accountPeerId: self.accountPeerId,
                isUnread: Self.readStateUnread(message, readState: readState),
                access: access
            ) {
            case let .ok(mapped):
                return .found(message: mapped, isForumPeer: RGRayReadPeerTypeResolver.isForum(peer))
            case let .protected(reason):
                return .protected(reason)
            case let .unavailable(reason):
                return .unavailable(reason)
            case let .forbidden(reason):
                return .forbidden(reason)
            }
        }) else { return .failure(.cancelled) }
        if let error = await self.stateError() {
            return .failure(error)
        }

        var downloadedMessage: Message?
        switch targetOutcome {
        case .found:
            break
        case let .protected(reason):
            return .failure(.protected(reason: reason))
        case let .unavailable(reason):
            return .failure(.failed(reason))
        case let .forbidden(reason):
            return .failure(.forbidden(reason))
        case .missing:
            guard ref.namespace == Namespaces.Message.Cloud else {
                return .failure(.notFound)
            }
            guard let downloaded = await rgRayFirst(self.context.engine.messages.downloadMessage(messageId: messageId)) else {
                return .failure(Task.isCancelled ? .cancelled : .notFound)
            }
            if let error = await self.stateError() {
                return .failure(error)
            }
            guard let downloaded else {
                return .failure(.notFound)
            }
            let raw = downloaded._asMessage()
            guard raw.id == messageId else {
                return .failure(.notFound)
            }
            downloadedMessage = raw
        }

        guard let contextOutcome = await rgRayFirst(self.context.account.postbox.transaction { transaction -> RGRayReadContextLoadOutcome in
            guard let peer = transaction.getPeer(peerId) else {
                return .notFound
            }
            let protection = evaluator.evaluate(peerId: peerId, peer: peer, cachedData: transaction.getPeerCachedData(peerId: peerId))
            guard !protection.isRestrictedForRay else {
                return .protected(protection.reason ?? "chat is protected")
            }
            let isForum = RGRayReadPeerTypeResolver.isForum(peer)
            let targetMessage: Message
            if let downloadedMessage {
                targetMessage = downloadedMessage
            } else if let local = transaction.getMessage(messageId) {
                targetMessage = local
            } else {
                return .notFound
            }
            guard targetMessage.id == messageId else {
                return .notFound
            }
            let readState = transaction.getCombinedPeerReadState(peerId)
            let targetMaterializedOutcome = Self.validatedOutcome(
                message: targetMessage,
                expectedMessageId: messageId,
                expectedRef: ref,
                peer: peer,
                protection: protection,
                isForumPeer: isForum,
                requestedThreadID: requestedThread,
                accountID: self.accountID,
                accountPeerId: self.accountPeerId,
                isUnread: Self.readStateUnread(targetMessage, readState: readState),
                access: access
            )
            let target: RayTelegramMessage
            switch targetMaterializedOutcome {
            case let .ok(mapped):
                target = mapped
            case let .protected(reason):
                return .protected(reason)
            case let .forbidden(reason):
                return .forbidden(reason)
            case let .unavailable(reason):
                return .unavailable(reason)
            }
            let targetThread = isForum ? target.ref.threadID : requestedThread
            let count = min(100, max(20, (before + after + 5) * 2))
            let view = transaction.getMessagesHistoryViewState(
                input: .single(peerId: peerId, threadId: targetThread),
                ignoreMessagesInTimestampRange: nil,
                ignoreMessageIds: Set([messageId]),
                count: count,
                clipHoles: true,
                anchor: .message(messageId),
                namespaces: RGRayReader.readableNamespaces
            )
            var partial = view.holeEarlier || view.holeLater || view.isLoading
            let targetIndex = targetMessage.index
            let older = view.entries.filter { $0.message.id != messageId && $0.message.index < targetIndex }
            let newer = view.entries.filter { $0.message.id != messageId && $0.message.index > targetIndex }
            var beforeMessages: [RayTelegramMessage] = []
            for entry in older.reversed() {
                if beforeMessages.count >= before {
                    break
                }
                let message = entry.message
                let expectedRef = RayTelegramMessageRef(
                    accountID: self.accountID,
                    peerID: ref.peerID,
                    namespace: message.id.namespace,
                    messageID: message.id.id,
                    threadID: targetThread
                )
                switch Self.validatedOutcome(
                    message: message,
                    expectedMessageId: nil,
                    expectedRef: expectedRef,
                    peer: peer,
                    protection: protection,
                    isForumPeer: isForum,
                    requestedThreadID: targetThread,
                    accountID: self.accountID,
                    accountPeerId: self.accountPeerId,
                    isUnread: message.flags.contains(.Incoming) && !entry.isRead,
                    access: access
                ) {
                case .ok(let mapped):
                    guard RGRayReadContentPolicy.matchesTopic(mapped, topicID: targetThread) else {
                        continue
                    }
                    beforeMessages.append(mapped)
                case .protected, .unavailable, .forbidden:
                    partial = true
                }
            }
            beforeMessages.reverse()
            var afterMessages: [RayTelegramMessage] = []
            for entry in newer {
                if afterMessages.count >= after {
                    break
                }
                let message = entry.message
                let expectedRef = RayTelegramMessageRef(
                    accountID: self.accountID,
                    peerID: ref.peerID,
                    namespace: message.id.namespace,
                    messageID: message.id.id,
                    threadID: targetThread
                )
                switch Self.validatedOutcome(
                    message: message,
                    expectedMessageId: nil,
                    expectedRef: expectedRef,
                    peer: peer,
                    protection: protection,
                    isForumPeer: isForum,
                    requestedThreadID: targetThread,
                    accountID: self.accountID,
                    accountPeerId: self.accountPeerId,
                    isUnread: message.flags.contains(.Incoming) && !entry.isRead,
                    access: access
                ) {
                case .ok(let mapped):
                    guard RGRayReadContentPolicy.matchesTopic(mapped, topicID: targetThread) else {
                        continue
                    }
                    afterMessages.append(mapped)
                case .protected, .unavailable, .forbidden:
                    partial = true
                }
            }

            var chainMessages: [RayTelegramMessage] = []
            var visited = Set<MessageId>([messageId])
            var current = targetMessage
            var crossPeerReply = false
            var depth = 0
            while depth < 8 {
                guard let replyId = Self.replyMessageId(of: current) else {
                    break
                }
                if replyId.peerId != peerId {
                    crossPeerReply = true
                    partial = true
                    break
                }
                if visited.contains(replyId) {
                    partial = true
                    break
                }
                visited.insert(replyId)
                guard let replyMessage = transaction.getMessage(replyId) else {
                    partial = true
                    break
                }
                let expectedThread = targetThread
                let expectedRef = RayTelegramMessageRef(
                    accountID: self.accountID,
                    peerID: ref.peerID,
                    namespace: replyId.namespace,
                    messageID: replyId.id,
                    threadID: expectedThread
                )
                switch Self.validatedOutcome(
                    message: replyMessage,
                    expectedMessageId: replyId,
                    expectedRef: expectedRef,
                    peer: peer,
                    protection: protection,
                    isForumPeer: isForum,
                    requestedThreadID: expectedThread,
                    accountID: self.accountID,
                    accountPeerId: self.accountPeerId,
                    isUnread: Self.readStateUnread(replyMessage, readState: readState),
                    access: access
                ) {
                case let .ok(mapped):
                    guard RGRayReadContentPolicy.matchesTopic(mapped, topicID: expectedThread) else {
                        partial = true
                        depth = 8
                        break
                    }
                    chainMessages.append(mapped)
                    current = replyMessage
                    depth += 1
                    if depth == 8 && Self.replyMessageId(of: replyMessage) != nil {
                        partial = true
                    }
                case .protected, .unavailable, .forbidden:
                    partial = true
                    depth = 8
                }
                if depth >= 8 {
                    break
                }
            }
            chainMessages.reverse()
            var note: String?
            if partial {
                if crossPeerReply {
                    note = "partial result: the reply chain continues in another chat and was not followed"
                } else {
                    note = "partial result: some context messages are unavailable locally or hidden"
                }
            }
            return .success(RayTelegramMessageContext(
                target: target,
                before: beforeMessages,
                after: afterMessages,
                replyChain: chainMessages,
                partial: partial,
                note: note
            ))
        }) else { return .failure(.cancelled) }
        if let error = await self.stateError() {
            return .failure(error)
        }
        switch contextOutcome {
        case let .success(context):
            return .success(context)
        case .notFound:
            return .failure(.notFound)
        case let .protected(reason):
            return .failure(.protected(reason: reason))
        case let .unavailable(reason):
            return .failure(.failed(reason))
        case let .forbidden(reason):
            return .failure(.forbidden(reason))
        }
    }

    // MARK: - Discovery and lists

    public func listChats(limit: Int, offset: Int) async -> Result<RayTelegramChatListPage, RayTelegramError> {
        if let error = await self.stateError() {
            return .failure(error)
        }
        guard limit > 0 else {
            return .failure(.failed("limit must be positive"))
        }
        guard offset >= 0 else {
            return .failure(.failed("offset must not be negative"))
        }
        let access = self.access
        guard access.isAccountConsistent else {
            return .failure(.forbidden("the request does not belong to the active account"))
        }
        if let error = access.checkDiscoveryOfOtherChats() {
            return .failure(Self.mapAccessError(error))
        }
        let pageLimit = min(limit, RGRayReadLimits.maxChatListLimit)
        let pageOffset = min(offset, 1_000_000)
        let visible = access.visiblePeerIDs
        let evaluator = RGRayReadProtectionEvaluator(account: self.accountRecordId)
        let scan: RGRayReadChatListScan = await self.context.account.postbox.transaction { transaction in
            var entries: [RGRayReadChatListEntry] = []
            var skipped = false
            for peerID in visible {
                guard let peerId = RGRayReadPeerIdCodec.peerId(from: peerID), let peer = transaction.getPeer(peerId) else {
                    skipped = true
                    continue
                }
                let protection = evaluator.evaluate(
                    peerId: peerId,
                    peer: peer,
                    cachedData: transaction.getPeerCachedData(peerId: peerId)
                )
                guard !protection.isRestrictedForRay else {
                    skipped = true
                    continue
                }
                let threadID = access.isCurrent(peerID: peerID) ? access.currentThreadID : nil
                let materializer = RGRayReadChatMaterializer(
                    accountID: self.accountID,
                    accountPeerId: self.accountPeerId,
                    isCurrent: access.isCurrent(peerID: peerID),
                    threadID: threadID,
                    protection: protection
                )
                guard let info = materializer.makeInfo(peer: peer, peerId: peerId, transaction: transaction),
                      RGRayReadContentPolicy.isReadableChat(info) else {
                    skipped = true
                    continue
                }
                let listIndex: ChatListIndex?
                if let chatListIndex = transaction.getPeerChatListIndex(peerId) {
                    listIndex = chatListIndex.1
                } else {
                    listIndex = nil
                }
                entries.append(RGRayReadChatListEntry(info: info, index: listIndex))
            }
            entries.sort { lhs, rhs in
                if let lhsIndex = lhs.index, let rhsIndex = rhs.index {
                    if lhsIndex != rhsIndex {
                        return lhsIndex > rhsIndex
                    }
                } else if lhs.index != nil {
                    return true
                } else if rhs.index != nil {
                    return false
                }
                return lhs.info.peerID < rhs.info.peerID
            }
            let total = entries.count
            let start = min(pageOffset, total)
            let end = min(start + pageLimit, total)
            let page = start < end ? entries[start ..< end].map { $0.info } : []
            return RGRayReadChatListScan(
                chats: page,
                hasMore: end < total,
                partial: skipped
            )
        }.get()
        if let error = await self.stateError() {
            return .failure(error)
        }
        let nextOffset = scan.hasMore ? pageOffset + scan.chats.count : nil
        return .success(RayTelegramChatListPage(
            chats: scan.chats,
            hasMore: scan.hasMore,
            nextOffset: nextOffset,
            partial: scan.partial,
            note: scan.partial ? "partial local result: some permitted chats are unavailable or protected" : nil
        ))
    }

    public func searchChats(query: String, limit: Int) async -> Result<[RayTelegramChatInfo], RayTelegramError> {
        if let error = await self.stateError() {
            return .failure(error)
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .failure(.failed("query must not be empty"))
        }
        guard trimmed.count <= 1_000 else {
            return .failure(.failed("query is too long"))
        }
        guard limit > 0 else {
            return .failure(.failed("limit must be positive"))
        }
        let access = self.access
        guard access.isAccountConsistent else {
            return .failure(.forbidden("the request does not belong to the active account"))
        }
        if let error = access.checkDiscoveryOfOtherChats() {
            return .failure(Self.mapAccessError(error))
        }
        let pageLimit = min(limit, RGRayReadLimits.maxSearchLimit)
        let visible = access.visiblePeerIDs
        let evaluator = RGRayReadProtectionEvaluator(account: self.accountRecordId)
        let outcome: (results: [RayTelegramChatInfo], foundPeers: Bool, protectedReasons: [String]) = await self.context.account.postbox.transaction { transaction in
            var matches: [(info: RayTelegramChatInfo, titleFolded: String, usernameFolded: String)] = []
            var foundPeers = false
            var protectedReasons: [String] = []
            let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
            for peerID in visible {
                guard let peerId = RGRayReadPeerIdCodec.peerId(from: peerID), let peer = transaction.getPeer(peerId) else {
                    continue
                }
                let protection = evaluator.evaluate(
                    peerId: peerId,
                    peer: peer,
                    cachedData: transaction.getPeerCachedData(peerId: peerId)
                )
                guard !protection.isRestrictedForRay else {
                    protectedReasons.append(protection.reason ?? "chat is protected")
                    continue
                }
                foundPeers = true
                let title = peer.debugDisplayTitle
                let username = peer.addressName ?? ""
                guard title.range(of: trimmed, options: options) != nil || username.range(of: trimmed, options: options) != nil else {
                    continue
                }
                let threadID = access.isCurrent(peerID: peerID) ? access.currentThreadID : nil
                let materializer = RGRayReadChatMaterializer(
                    accountID: self.accountID,
                    accountPeerId: self.accountPeerId,
                    isCurrent: access.isCurrent(peerID: peerID),
                    threadID: threadID,
                    protection: protection
                )
                guard let info = materializer.makeInfo(peer: peer, peerId: peerId, transaction: transaction),
                      RGRayReadContentPolicy.isReadableChat(info) else {
                    continue
                }
                matches.append((
                    info: info,
                    titleFolded: title.folding(options: options, locale: nil),
                    usernameFolded: username.folding(options: options, locale: nil)
                ))
            }
            matches.sort { lhs, rhs in
                if lhs.titleFolded != rhs.titleFolded {
                    return lhs.titleFolded < rhs.titleFolded
                }
                return lhs.info.peerID < rhs.info.peerID
            }
            let results = matches.prefix(pageLimit).map { $0.info }
            return (Array(results), foundPeers, protectedReasons)
        }.get()
        if let error = await self.stateError() {
            return .failure(error)
        }
        if !outcome.foundPeers {
            if let reason = outcome.protectedReasons.first {
                return .failure(.protected(reason: reason))
            }
            return .failure(.unavailable)
        }
        return .success(outcome.results)
    }

    public func pulseDigest(pending: Bool) async throws -> [RayTelegramMessage] {
        guard policy.allowSearchOutsideCurrentChat, policy.allowContextTransfer,
              pending ? (policy.allowsTool("tg_history") && policy.allowsTool("tg_search")) : policy.allowsTool("tg_unread")
        else { throw RayTelegramError.forbidden("digest unavailable") }
        let order = pending ? policy.personalOrder : policy.unreadOrder
        let chats = (order ?? []).filter { policy.allowedPeerIDs.contains($0) }.prefix(30).map {
            RayTelegramChatRef(accountID: accountID, peerID: $0)
        }
        let filter = RGRayActivityFilter(pending: true, from: Date().addingTimeInterval(-7 * 86400), to: nil)
        let batch = try await loadUnread(chats: chats, limit: 30, overview: true, activity: pending ? filter : nil).get()
        return batch.page.messages.prefix(30).filter { message in
            let peer = message.ref.peerID
            guard message.ref.accountID == accountID, chats.contains(where: { $0.peerID == peer }),
                  let info = batch.chats[peer], info.peerID == peer, RGRayReadContentPolicy.isReadableChat(info),
                  RGRayReadContentPolicy.isReadable(message, protection: info.protection) else { return false }
            return pending ? (info.type == .privateChat && filter.candidate([message], peer: peer) != nil) : message.isUnread
        }
    }

    public func unreadMessages(chats: [RayTelegramChatRef]?, limit: Int) async -> Result<RayTelegramHistoryPage, RayTelegramError> {
        let result = await self.loadUnread(chats: chats, limit: limit, overview: false)
        return result.map { $0.page }
    }

    func unreadBatch(chats: [RayTelegramChatRef]?, limit: Int) async -> Result<RGRayUnreadBatch, RayTelegramError> {
        await self.loadUnread(chats: chats, limit: limit, overview: true)
    }

    func activity(chats: [RayTelegramChatRef], filter: RGRayActivityFilter, limit: Int) async -> Result<RGRayUnreadBatch, RayTelegramError> {
        guard self.policy.allowSearchOutsideCurrentChat, self.policy.allowsTool("tg_search"),
              self.policy.allowsTool("tg_history") else { return .failure(.forbidden("activity search is disabled")) }
        return await self.loadUnread(chats: chats, limit: limit, overview: true, activity: filter)
    }

    private func loadUnread(chats: [RayTelegramChatRef]?, limit: Int, overview: Bool, activity: RGRayActivityFilter? = nil) async -> Result<RGRayUnreadBatch, RayTelegramError> {
        if let error = await self.stateError() {
            return .failure(error)
        }
        guard limit > 0 else {
            return .failure(.failed("limit must be positive"))
        }
        let pageLimit = min(limit, max(1, self.policy.maxHistoryLimit), RGRayReadLimits.maxHistoryLimit)
        let access = self.access
        guard access.isAccountConsistent else {
            return .failure(.forbidden("the request does not belong to the active account"))
        }
        var targets: [RayTelegramChatRef] = []
        var partial = false
        if let chats {
            if chats.isEmpty {
                let page = RayTelegramHistoryPage(messages: [], hasMore: false, nextCursor: nil, partial: false)
                return .success(RGRayUnreadBatch(page: page, chats: [:], mentions: []))
            }
            var seen = Set<RayTelegramChatRef>()
            for chat in chats {
                guard chat.accountID == self.accountID else {
                    return .failure(.forbidden("chat belongs to another account"))
                }
                guard RGRayReadRefCodec.isValidPeerID(chat.peerID), RGRayReadPeerIdCodec.peerId(from: chat.peerID) != nil else {
                    return .failure(.failed("chat id is invalid"))
                }
                if let error = access.checkChat(peerID: chat.peerID, threadID: chat.threadID) {
                    return .failure(Self.mapAccessError(error))
                }
                if seen.insert(chat).inserted {
                    targets.append(chat)
                }
            }
            if targets.count > RGRayReadLimits.maxChatListLimit {
                targets = Array(targets.prefix(RGRayReadLimits.maxChatListLimit))
                partial = true
            }
        } else {
            var seen = Set<Int64>()
            if self.policy.allowCurrentChat,
               let current = access.currentChat,
               let peerId = RGRayReadPeerIdCodec.peerId(from: current.peerID),
               access.allowsChat(peerID: current.peerID),
               access.checkChat(peerID: current.peerID, threadID: access.currentThreadID) == nil {
                let ref = RayTelegramChatRef(accountID: self.accountID, peerID: current.peerID, threadID: access.currentThreadID)
                targets.append(ref)
                seen.insert(peerId.toInt64())
            }
            if self.policy.allowSearchOutsideCurrentChat {
                for peerID in access.searchableOtherPeerIDs where !seen.contains(peerID) {
                    guard RGRayReadPeerIdCodec.peerId(from: peerID) != nil,
                          access.checkChat(peerID: peerID, threadID: nil) == nil else {
                        continue
                    }
                    targets.append(RayTelegramChatRef(accountID: self.accountID, peerID: peerID, threadID: nil))
                    seen.insert(peerID)
                }
            }
            guard !targets.isEmpty else {
                if access.currentChat == nil && self.policy.allowedPeerIDs.isEmpty {
                    return .failure(.unavailable)
                }
                return .failure(.forbidden("scanning other chats is not allowed"))
            }
            if targets.count > RGRayReadLimits.maxChatListLimit {
                targets = Array(targets.prefix(RGRayReadLimits.maxChatListLimit))
                partial = true
            }
        }
        let targetPeerIds = targets.compactMap { RGRayReadPeerIdCodec.peerId(from: $0.peerID) }
        if targetPeerIds.count != targets.count {
            return .failure(.failed("chat id is invalid"))
        }
        let evaluator = RGRayReadProtectionEvaluator(account: self.accountRecordId)
        guard let protections = await rgRayFirst(self.context.account.postbox.transaction { transaction -> [RayTelegramChatProtection] in
            var result: [RayTelegramChatProtection] = []
            for peerId in targetPeerIds {
                result.append(evaluator.evaluate(
                    peerId: peerId,
                    peer: transaction.getPeer(peerId),
                    cachedData: transaction.getPeerCachedData(peerId: peerId)
                ))
            }
            return result
        }) else { return .failure(.cancelled) }
        if let error = await self.stateError() {
            return .failure(error)
        }
        var openTargets: [(ref: RayTelegramChatRef, peerId: PeerId, threadID: Int64?)] = []
        var protectedReasons: [String] = []
        for (index, target) in targets.enumerated() {
            let protection = protections[index]
            if protection.isRestrictedForRay {
                protectedReasons.append(protection.reason ?? "chat is protected")
                partial = true
            } else {
                let effectiveThread = target.threadID ?? (access.isCurrent(peerID: target.peerID) ? access.currentThreadID : nil)
                openTargets.append((target, targetPeerIds[index], effectiveThread))
            }
        }
        guard !openTargets.isEmpty else {
            if overview {
                // Preserve the chat cursor if access changed for this entire page.
                let page = RayTelegramHistoryPage(messages: [], hasMore: false, nextCursor: nil, partial: true)
                return .success(RGRayUnreadBatch(page: page, chats: [:], mentions: []))
            }
            return .failure(.protected(reason: protectedReasons.first ?? "chat is protected"))
        }
        let scanCount = min(150, max(pageLimit + 10, 50))
        guard let loadOutcome = await rgRayFirst(self.context.account.postbox.transaction { transaction -> RGRayReadUnreadLoadOutcome in
            var messages: [RayTelegramMessage] = []
            var chatInfo: [Int64: RayTelegramChatInfo] = [:]
            var mentions = Set<RayTelegramMessageRef>()
            var seen = Set<RayTelegramMessageRef>()
            var foundPeers = false
            var potentialMore = false
            var localPartial = false
            for target in openTargets {
                if Task.isCancelled { return .unavailable }
                guard let peer = transaction.getPeer(target.peerId) else {
                    localPartial = true
                    continue
                }
                foundPeers = true
                let protection = evaluator.evaluate(
                    peerId: target.peerId,
                    peer: peer,
                    cachedData: transaction.getPeerCachedData(peerId: target.peerId)
                )
                guard !protection.isRestrictedForRay else {
                    localPartial = true
                    continue
                }
                let materializer = RGRayReadChatMaterializer(accountID: self.accountID, accountPeerId: self.accountPeerId,
                    isCurrent: access.isCurrent(peerID: target.ref.peerID), threadID: target.threadID, protection: protection)
                guard let info = materializer.makeInfo(peer: peer, peerId: target.peerId, transaction: transaction),
                      info.peerID == target.ref.peerID, RGRayReadContentPolicy.isReadableChat(info) else {
                    localPartial = true
                    continue
                }
                chatInfo[info.peerID] = info
                if activity?.pending == true && info.type != .privateChat { continue }
                let view = transaction.getMessagesHistoryViewState(
                    input: .single(peerId: target.peerId, threadId: target.threadID),
                    ignoreMessagesInTimestampRange: nil,
                    ignoreMessageIds: Set(),
                    count: scanCount,
                    clipHoles: true,
                    // Pending checks must see newer replies, even after the date range.
                    anchor: Self.historyAnchor(peerId: target.peerId, through: activity?.pending == true ? nil : activity?.to),
                    namespaces: RGRayReader.readableNamespaces
                )
                let isForum = RGRayReadPeerTypeResolver.isForum(peer)
                if view.holeLater { localPartial = true }
                if view.holeEarlier || view.isLoading || view.entries.count >= scanCount {
                    potentialMore = true
                }
                if view.holeEarlier || view.isLoading {
                    localPartial = true
                }
                var recent: [RayTelegramMessage] = []
                entryLoop: for entry in view.entries.reversed() {
                    let message = entry.message
                    let unread = message.flags.contains(.Incoming) && !entry.isRead
                    guard activity != nil || unread else {
                        continue
                    }
                    let expectedRef = RayTelegramMessageRef(
                        accountID: self.accountID,
                        peerID: target.ref.peerID,
                        namespace: message.id.namespace,
                        messageID: message.id.id,
                        threadID: target.threadID
                    )
                    switch Self.validatedOutcome(
                        message: message,
                        expectedMessageId: nil,
                        expectedRef: expectedRef,
                        peer: peer,
                        protection: protection,
                        isForumPeer: isForum,
                        requestedThreadID: target.threadID,
                        accountID: self.accountID,
                        accountPeerId: self.accountPeerId,
                        isUnread: unread,
                        access: access
                    ) {
                    case let .ok(mapped):
                        if let targetThread = target.threadID,
                           !RGRayReadContentPolicy.matchesTopic(mapped, topicID: targetThread) {
                            continue
                        }
                        if let activity {
                            if activity.pending {
                                recent.append(mapped)
                                if mapped.isOutgoing || mapped.isOwn { break entryLoop }
                                continue
                            }
                            guard RGRayReadContentPolicy.matchesDate(mapped.date, from: activity.from, to: activity.to) else { continue }
                        } else if !mapped.isUnread {
                            continue
                        }
                        if seen.insert(mapped.ref).inserted {
                            if message.attributes.contains(where: { ($0 as? ConsumablePersonalMentionMessageAttribute)?.consumed == false }) {
                                mentions.insert(mapped.ref)
                            }
                            messages.append(mapped)
                        }
                    case .protected, .unavailable, .forbidden:
                        localPartial = true
                        if activity?.pending == true { break entryLoop }
                    }
                }
                if let activity, activity.pending, !view.isLoading, !view.holeLater,
                   let candidate = activity.candidate(recent, peer: info.peerID),
                   seen.insert(candidate.ref).inserted {
                    messages.append(candidate)
                }
            }
            if !foundPeers {
                return .unavailable
            }
            messages.sort { lhs, rhs in
                if lhs.date != rhs.date {
                    return lhs.date > rhs.date
                }
                if lhs.ref.messageID != rhs.ref.messageID {
                    return lhs.ref.messageID > rhs.ref.messageID
                }
                return lhs.ref.peerID > rhs.ref.peerID
            }
            // Give each chat a place before the output budget is spent on a busy channel.
            if openTargets.count > 1 || overview {
                messages = RGRayDigest.ordered(messages, mentions: mentions)
            }
            let hasMore = messages.count > pageLimit || potentialMore
            if messages.count > pageLimit {
                messages = Array(messages.prefix(pageLimit))
            }
            let isPartial = localPartial || partial
            let page = RayTelegramHistoryPage(messages: messages, hasMore: hasMore,
                nextCursor: hasMore ? messages.last?.ref.messageID : nil, partial: isPartial,
                note: isPartial ? "partial local result: some unread messages are unavailable locally or hidden" : nil)
            return .success(RGRayUnreadBatch(page: page, chats: chatInfo, mentions: mentions))
        }) else { return .failure(.cancelled) }
        if let error = await self.stateError() {
            return .failure(error)
        }
        switch loadOutcome {
        case let .success(batch):
            return .success(batch)
        case let .protected(reason):
            return .failure(.protected(reason: reason))
        case .unavailable:
            return .failure(.unavailable)
        }
    }

    public func myRecentMessages(chat: RayTelegramChatRef, threadID: Int64?, limit: Int) async -> Result<[RayTelegramMessage], RayTelegramError> {
        if let error = await self.stateError() {
            return .failure(error)
        }
        guard chat.accountID == self.accountID else {
            return .failure(.forbidden("chat belongs to another account"))
        }
        guard let peerId = RGRayReadPeerIdCodec.peerId(from: chat.peerID) else {
            return .failure(.failed("chat id is invalid"))
        }
        guard limit > 0 else {
            return .failure(.failed("limit must be positive"))
        }
        if let threadID, threadID <= 0 {
            return .failure(.failed("thread id must be positive"))
        }
        if let chatThread = chat.threadID, chatThread <= 0 {
            return .failure(.failed("thread id must be positive"))
        }
        if let threadID, let chatThread = chat.threadID, threadID != chatThread {
            return .failure(.failed("conflicting thread ids"))
        }
        let access = self.access
        let explicitThread = threadID ?? chat.threadID
        if let error = access.checkChat(peerID: chat.peerID, threadID: explicitThread) {
            return .failure(Self.mapAccessError(error))
        }
        let effectiveThread = explicitThread ?? (access.isCurrent(peerID: chat.peerID) ? access.currentThreadID : nil)
        let pageLimit = min(limit, max(1, self.policy.maxHistoryLimit), RGRayReadLimits.maxHistoryLimit)
        let evaluator = RGRayReadProtectionEvaluator(account: self.accountRecordId)
        let scanCount = min(200, max(pageLimit * 3, 50))
        let outcome: RGRayReadMyMessagesOutcome = await self.context.account.postbox.transaction { transaction in
            guard let peer = transaction.getPeer(peerId) else {
                return .notFound
            }
            let protection = evaluator.evaluate(peerId: peerId, peer: peer, cachedData: transaction.getPeerCachedData(peerId: peerId))
            guard !protection.isRestrictedForRay else {
                return .protected(protection.reason ?? "chat is protected")
            }
            let view = transaction.getMessagesHistoryViewState(
                input: .single(peerId: peerId, threadId: effectiveThread),
                ignoreMessagesInTimestampRange: nil,
                ignoreMessageIds: Set(),
                count: scanCount,
                clipHoles: true,
                anchor: .upperBound,
                namespaces: RGRayReader.readableNamespaces
            )
            let readState = transaction.getCombinedPeerReadState(peerId)
            let isForum = RGRayReadPeerTypeResolver.isForum(peer)
            var messages: [RayTelegramMessage] = []
            var seen = Set<RayTelegramMessageRef>()
            for entry in view.entries.reversed() {
                let message = entry.message
                guard !message.flags.contains(.Incoming) else {
                    continue
                }
                let expectedRef = RayTelegramMessageRef(
                    accountID: self.accountID,
                    peerID: chat.peerID,
                    namespace: message.id.namespace,
                    messageID: message.id.id,
                    threadID: effectiveThread
                )
                switch Self.validatedOutcome(
                    message: message,
                    expectedMessageId: nil,
                    expectedRef: expectedRef,
                    peer: peer,
                    protection: protection,
                    isForumPeer: isForum,
                    requestedThreadID: effectiveThread,
                    accountID: self.accountID,
                    accountPeerId: self.accountPeerId,
                    isUnread: Self.readStateUnread(message, readState: readState),
                    access: access
                ) {
                case let .ok(mapped):
                    guard mapped.isOutgoing || mapped.isOwn else {
                        continue
                    }
                    if let effectiveThread, !RGRayReadContentPolicy.matchesTopic(mapped, topicID: effectiveThread) {
                        continue
                    }
                    if seen.insert(mapped.ref).inserted {
                        messages.append(mapped)
                    }
                    if messages.count >= pageLimit {
                        break
                    }
                case .protected, .unavailable, .forbidden:
                    continue
                }
            }
            return .success(messages)
        }.get()
        if let error = await self.stateError() {
            return .failure(error)
        }
        switch outcome {
        case let .success(messages):
            return .success(messages)
        case let .protected(reason):
            return .failure(.protected(reason: reason))
        case .notFound:
            return .failure(.notFound)
        case let .unavailable(reason):
            return .failure(.failed(reason))
        }
    }

    public func members(of chat: RayTelegramChatRef, limit: Int) async -> Result<[RayTelegramMember], RayTelegramError> {
        if let error = await self.stateError() {
            return .failure(error)
        }
        guard chat.accountID == self.accountID else {
            return .failure(.forbidden("chat belongs to another account"))
        }
        guard let peerId = RGRayReadPeerIdCodec.peerId(from: chat.peerID) else {
            return .failure(.failed("chat id is invalid"))
        }
        guard limit > 0 else {
            return .failure(.failed("limit must be positive"))
        }
        let pageLimit = min(limit, RGRayReadLimits.maxMembersLimit)
        let access = self.access
        if let error = access.checkChat(peerID: chat.peerID, threadID: chat.threadID) {
            return .failure(Self.mapAccessError(error))
        }
        let evaluator = RGRayReadProtectionEvaluator(account: self.accountRecordId)
        let initial: RGRayReadMembersOutcome = await self.context.account.postbox.transaction { transaction in
            guard let peer = transaction.getPeer(peerId) else {
                return .notFound
            }
            let protection = evaluator.evaluate(peerId: peerId, peer: peer, cachedData: transaction.getPeerCachedData(peerId: peerId))
            guard !protection.isRestrictedForRay else {
                return .protected(protection.reason ?? "chat is protected")
            }
            if peer is TelegramGroup {
                guard let cachedGroup = transaction.getPeerCachedData(peerId: peerId) as? CachedGroupData,
                      let participants = cachedGroup.participants else {
                    return .unavailable("group members are not available locally")
                }
                var members: [RayTelegramMember] = []
                var seen = Set<Int64>()
                for participant in participants.participants {
                    let participantPeerId = participant.peerId
                    guard let participantPeer = transaction.getPeer(participantPeerId) else {
                        continue
                    }
                    let id = participantPeerId.toInt64()
                    guard id != 0, seen.insert(id).inserted else {
                        continue
                    }
                    let isOwner: Bool
                    let isAdmin: Bool
                    switch participant {
                    case .creator(_, _):
                        isOwner = true
                        isAdmin = true
                    case .admin(_, _, _, _):
                        isOwner = false
                        isAdmin = true
                    case .member(_, _, _, _):
                        isOwner = false
                        isAdmin = false
                    }
                    let title = participantPeer.debugDisplayTitle
                    let addressName = participantPeer.addressName
                    members.append(RayTelegramMember(
                        id: id,
                        displayName: title,
                        username: (addressName?.isEmpty == false) ? addressName : nil,
                        isAdmin: isAdmin,
                        isOwner: isOwner
                    ))
                    if members.count >= pageLimit {
                        break
                    }
                }
                return .success(members)
            }
            if peer is TelegramChannel {
                return .channel
            }
            return .unsupported("members are available only for groups and channels")
        }.get()
        if let error = await self.stateError() {
            return .failure(error)
        }
        switch initial {
        case let .success(members):
            return .success(members)
        case .channel:
            break
        case let .protected(reason):
            return .failure(.protected(reason: reason))
        case .notFound:
            return .failure(.notFound)
        case let .unavailable(reason):
            return .failure(.failed(reason))
        case let .unsupported(reason):
            return .failure(.unsupported(reason))
        }
        if let error = await self.stateError() {
            return .failure(error)
        }
        let preProtection = await self.loadProtection(peerId: peerId)
        if let error = await self.stateError() {
            return .failure(error)
        }
        if preProtection.isRestrictedForRay {
            return .failure(.protected(reason: preProtection.reason))
        }
        let rendered = await self.context.engine.peers.channelMembers(
            peerId: peerId,
            category: .recent(.all),
            offset: 0,
            limit: Int32(pageLimit),
            hash: 0
        ).get()
        if let error = await self.stateError() {
            return .failure(error)
        }
        guard let rendered else {
            return .failure(.unavailable)
        }
        let postProtection = await self.loadProtection(peerId: peerId)
        if let error = await self.stateError() {
            return .failure(error)
        }
        if postProtection.isRestrictedForRay {
            return .failure(.protected(reason: postProtection.reason))
        }
        var members: [RayTelegramMember] = []
        var seen = Set<Int64>()
        for item in rendered {
            let participant = item.participant
            let peer = item.peer
            let id = peer.id.toInt64()
            guard id != 0, seen.insert(id).inserted else {
                continue
            }
            let isOwner: Bool
            let isAdmin: Bool
            switch participant {
            case .creator(_, _, _):
                isOwner = true
                isAdmin = true
            case let .member(_, _, adminInfo, _, _, _):
                isOwner = false
                isAdmin = adminInfo != nil
            }
            let addressName = peer.addressName
            members.append(RayTelegramMember(
                id: id,
                displayName: peer.debugDisplayTitle,
                username: (addressName?.isEmpty == false) ? addressName : nil,
                isAdmin: isAdmin,
                isOwner: isOwner
            ))
            if members.count >= pageLimit {
                break
            }
        }
        return .success(members)
    }
}
