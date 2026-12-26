import Foundation
import AccountContext
import ChatInterfaceState
import Display
import Postbox
import TelegramCore
import SwiftSignalKit
import RGCore
import RGFeaturesShared
import RayContracts

// MARK: - Signal bridging

/// Signals are started without tying their lifetime to Swift Task cancellation. Once an effect has
/// been handed to Telegram we must observe its result instead of cancelling the subscription; the
/// caller checks `Task.isCancelled` immediately before starting an effect and reports cancellation
/// honestly after it has started.
private enum RGRayAwaitEvent<T> {
    case value(T)
    case completed
}

private enum RGRayAwaitErrorEvent<T, E> {
    case value(T)
    case failed(E)
    case completed
}

private final class RGRaySignalAwaitBox: @unchecked Sendable {
    private let lock = NSLock()
    private var finished = false
    private var disposable: Disposable?

    func attach(_ disposable: Disposable) {
        var shouldDispose = false
        self.lock.lock()
        if self.finished {
            shouldDispose = true
        } else {
            self.disposable = disposable
        }
        self.lock.unlock()
        if shouldDispose {
            disposable.dispose()
        }
    }

    /// Returns true exactly once; releases the retained subscription without disposing an effect
    /// that has already been delivered to Telegram.
    func claim() -> Bool {
        var released: Disposable?
        self.lock.lock()
        if self.finished {
            self.lock.unlock()
            return false
        }
        self.finished = true
        released = self.disposable
        self.disposable = nil
        self.lock.unlock()
        _ = released
        return true
    }
}

private func rgAwaitNoErrorSignal<T>(_ signal: Signal<T, NoError>) async -> RGRayAwaitEvent<T> {
    return await withCheckedContinuation { (continuation: CheckedContinuation<RGRayAwaitEvent<T>, Never>) in
        let box = RGRaySignalAwaitBox()
        let finish: (RGRayAwaitEvent<T>) -> Void = { event in
            if box.claim() {
                continuation.resume(returning: event)
            }
        }
        let disposable = signal.startStandalone(next: { value in
            finish(.value(value))
        }, completed: {
            finish(.completed)
        })
        box.attach(disposable)
    }
}

private func rgAwaitCompletion(_ signal: Signal<Never, NoError>) async {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
        let box = RGRaySignalAwaitBox()
        let finish: () -> Void = {
            if box.claim() {
                continuation.resume()
            }
        }
        let disposable = signal.startStandalone(next: nil, error: nil, completed: {
            finish()
        })
        box.attach(disposable)
    }
}

private func rgAwaitErrorSignal<T, E, U>(_ signal: Signal<T, E>, map: @escaping (T) -> U?) async -> RGRayAwaitErrorEvent<U, E> {
    return await withCheckedContinuation { (continuation: CheckedContinuation<RGRayAwaitErrorEvent<U, E>, Never>) in
        let box = RGRaySignalAwaitBox()
        let finish: (RGRayAwaitErrorEvent<U, E>) -> Void = { event in
            if box.claim() {
                continuation.resume(returning: event)
            }
        }
        let disposable = signal.startStandalone(next: { value in
            if let mapped = map(value) {
                finish(.value(mapped))
            }
        }, error: { error in
            finish(.failed(error))
        }, completed: {
            finish(.completed)
        })
        box.attach(disposable)
    }
}

// MARK: - Pure draft fingerprinting

private func rgEncodedJSON<T: Encodable>(_ value: T) -> String? {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    guard let data = try? encoder.encode(value) else {
        return nil
    }
    return data.base64EncodedString()
}

private func rgDraftFingerprint(_ state: ChatInterfaceState) -> RGRayDraftStateFingerprint {
    let text = state.composeInputState.inputText.string
    let plainContent = ChatTextInputState(inputText: NSAttributedString(string: text)).content
    let composeIsPlainText = state.composeInputState.content == plainContent
    let composeJSON = rgEncodedJSON(state.composeInputState.content)
    let disablesJSON = rgEncodedJSON(state.composeDisableUrlPreviews)
    let replyJSON: String?
    if let reply = state.replyMessageSubject {
        replyJSON = rgEncodedJSON(reply)
    } else {
        replyJSON = nil
    }
    let editJSON: String?
    if let edit = state.editMessage {
        editJSON = rgEncodedJSON(edit)
    } else {
        editJSON = nil
    }
    let forwardIDsJSON: String?
    if let ids = state.forwardMessageIds {
        forwardIDsJSON = rgEncodedJSON(ids)
    } else {
        forwardIDsJSON = nil
    }
    let forwardOptionsJSON: String?
    if let options = state.forwardOptionsState {
        forwardOptionsJSON = rgEncodedJSON(options)
    } else {
        forwardOptionsJSON = nil
    }
    let mediaDraftJSON: String?
    if let media = state.mediaDraftState {
        mediaDraftJSON = rgEncodedJSON(media)
    } else {
        mediaDraftJSON = nil
    }
    let postSuggestionJSON: String?
    if let suggestion = state.postSuggestionState {
        postSuggestionJSON = rgEncodedJSON(suggestion)
    } else {
        postSuggestionJSON = nil
    }
    let encodingFailed = composeJSON == nil
        || disablesJSON == nil
        || (state.replyMessageSubject != nil && replyJSON == nil)
        || (state.editMessage != nil && editJSON == nil)
        || (state.forwardMessageIds != nil && forwardIDsJSON == nil)
        || (state.forwardOptionsState != nil && forwardOptionsJSON == nil)
        || (state.mediaDraftState != nil && mediaDraftJSON == nil)
        || (state.postSuggestionState != nil && postSuggestionJSON == nil)
    let hasUnsafeContent = encodingFailed
        || !state.composeInputState.content.isEntityExpressible()
        || !composeIsPlainText
        || state.editMessage != nil
        || state.mediaDraftState != nil
        || state.forwardMessageIds != nil
        || state.forwardOptionsState != nil
        || state.silentPosting
        || state.sendMessageEffect != nil
        || state.postSuggestionState != nil
        || !state.composeDisableUrlPreviews.isEmpty
        || state.replyMessageSubject?.quote != nil
        || state.replyMessageSubject?.innerSubject != nil
    return RGRayDraftStateFingerprint(
        text: text,
        composeJSON: composeJSON ?? "unencodable",
        composeIsPlainText: composeIsPlainText,
        composeDisableUrlPreviewsJSON: disablesJSON ?? "unencodable",
        replyJSON: replyJSON ?? (state.replyMessageSubject == nil ? nil : "unencodable"),
        editJSON: editJSON ?? (state.editMessage == nil ? nil : "unencodable"),
        forwardMessageIdsJSON: forwardIDsJSON ?? (state.forwardMessageIds == nil ? nil : "unencodable"),
        forwardOptionsJSON: forwardOptionsJSON ?? (state.forwardOptionsState == nil ? nil : "unencodable"),
        mediaDraftJSON: mediaDraftJSON ?? (state.mediaDraftState == nil ? nil : "unencodable"),
        silentPosting: state.silentPosting,
        sendMessageEffect: state.sendMessageEffect,
        postSuggestionJSON: postSuggestionJSON ?? (state.postSuggestionState == nil ? nil : "unencodable"),
        hasUnsafeContent: hasUnsafeContent
    )
}

private struct RGRayDraftUpdateOutcome {
    let written: Bool
    let conflict: Bool
    let existingDraftDigest: String?
    let unsafe: Bool
    let note: String?
}

private final class RGRayDraftUpdateOutcomeBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: RGRayDraftUpdateOutcome?

    func set(_ outcome: RGRayDraftUpdateOutcome) {
        self.lock.lock()
        self.value = outcome
        self.lock.unlock()
    }

    func current() -> RGRayDraftUpdateOutcome? {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.value
    }
}

// MARK: - Actor

private struct RGRayActorChat: @unchecked Sendable {
    let resolved: RGRayResolvedChat
    let enginePeerID: PeerId
    let enginePeer: EnginePeer
}

private struct RGRayTrackedSend {
    let peerID: PeerId
    let messageID: MessageId
    let globalID: Int64?
    let scheduled: Bool
}

/// Account-bound Telegram action adapter. Every method re-validates runtime admission, the shared
/// access policy, the trusted snapshot scope, chat/message protection and write permissions before
/// an effect, and checks admission again after awaits. It never depends on RGRayAgent or TelegramUI.
public final class RGRayActor: RayTelegramActing, @unchecked Sendable {
    public let accountID: RayAccountID
    public let capabilities: RayTelegramCapabilities

    private let context: AccountContext
    private let snapshot: RayClientContextSnapshot
    private let policy: RayAccessPolicy
    private let reader: RayTelegramReading
    private let isValid: RayValidityCheck
    private let rgAccountID: RGAccountID
    private let stateLock = NSLock()

    private func withStateLock<T>(_ body: () -> T) -> T {
        self.stateLock.lock()
        defer { self.stateLock.unlock() }
        return body()
    }


    private var inFlightEffectKeys: Set<String> = []
    private var usedEffectKeys: Set<String> = []
    private var trackedSends: [String: RGRayTrackedSend] = [:]

    @MainActor
    public init(
        context: AccountContext,
        snapshot: RayClientContextSnapshot,
        policy: RayAccessPolicy,
        reader: RayTelegramReading,
        isValid: @escaping RayValidityCheck
    ) {
        let accountID = RayAccountID(context.account.id.rg.stringValue)
        self.accountID = accountID
        self.capabilities = RayTelegramCapabilities(
            canDraft: true,
            canReact: true,
            canSchedule: true,
            canEdit: true,
            canForward: true,
            canDelete: true,
            canArchive: true,
            canPin: true,
            canMute: true
        )
        self.context = context
        self.snapshot = snapshot
        self.policy = policy
        self.reader = reader
        self.isValid = isValid
        self.rgAccountID = context.account.id.rg
    }

    // MARK: Admission and identity

    private func authorizationError(requireMutation: Bool) async -> RayTelegramError? {
        if Task.isCancelled {
            return .cancelled
        }
        guard self.context.account.id.rg.stringValue == self.accountID.rawValue else {
            return .forbidden("the account changed")
        }
        guard self.snapshot.accountID == self.accountID else {
            return .forbidden("the trusted snapshot belongs to another account")
        }
        guard self.reader.accountID == self.accountID else {
            return .forbidden("the reader belongs to another account")
        }
        if requireMutation && !self.policy.allowMutatingActions {
            return .forbidden("mutating Telegram actions are disabled")
        }
        if Task.isCancelled {
            return .cancelled
        }
        let valid = await self.isValid()
        if Task.isCancelled {
            return .cancelled
        }
        if !valid {
            return .forbidden("runtime access is no longer valid")
        }
        return nil
    }

    private func runtimeError() async -> RayTelegramError? {
        if Task.isCancelled {
            return .cancelled
        }
        let valid = await self.isValid()
        if Task.isCancelled {
            return .cancelled
        }
        if !valid {
            return .forbidden("runtime access is no longer valid")
        }
        return nil
    }

    private func enginePeerID(for rawPeerID: Int64) -> PeerId? {
        guard rawPeerID != 0 else {
            return nil
        }
        let decoded = RGLegacyKeys.peerKey(fromLegacyInt64: rawPeerID)
        guard let key = RGPeerKey(namespace: decoded.namespace, id: decoded.id) else {
            return nil
        }
        guard RGLegacyKeys.legacyInt64(of: key) == rawPeerID else {
            return nil
        }
        return PeerId(rgKey: key)
    }

    private func engineMessageID(for ref: RayTelegramMessageRef) -> MessageId? {
        guard ref.accountID == self.accountID,
              ref.namespace == Namespaces.Message.Cloud,
              ref.messageID > 0,
              let peerID = self.enginePeerID(for: ref.peerID) else {
            return nil
        }
        return MessageId(peerId: peerID, namespace: ref.namespace, id: ref.messageID)
    }

    // MARK: Validation through reader and Telegram data

    private func validateChat(peerID: Int64, threadID: Int64?, requireWrite: Bool) async -> Result<RGRayActorChat, RayTelegramError> {
        if let error = await self.authorizationError(requireMutation: false) {
            return .failure(error)
        }
        if let threadID, threadID <= 0 {
            return .failure(.failed("invalid thread id"))
        }
        let resolvedResult = await RGRayActionChecks.resolveChat(
            reader: self.reader,
            accountID: self.accountID,
            peerID: peerID,
            threadID: threadID,
            policy: self.policy,
            snapshot: self.snapshot,
            requireWrite: requireWrite
        )
        if Task.isCancelled {
            return .failure(.cancelled)
        }
        guard await self.isValid() else {
            return .failure(.forbidden("runtime access is no longer valid"))
        }
        let resolved: RGRayResolvedChat
        switch resolvedResult {
        case let .failure(error):
            return .failure(error)
        case let .success(value):
            resolved = value
        }
        if let currentSnapshot = self.snapshot.currentChat, currentSnapshot.peerID == peerID {
            let currentResult = await self.reader.currentChat()
            if Task.isCancelled {
                return .failure(.cancelled)
            }
            guard await self.isValid() else {
                return .failure(.forbidden("runtime access is no longer valid"))
            }
            guard let current = currentResult,
                  current.chat.peerID == peerID,
                  current.threadID == threadID else {
                return .failure(.forbidden("the current chat or topic changed"))
            }
            if let denial = RGRayActionPolicy.protectionDenial(info: current.chat, protection: .open) {
                return .failure(.protected(reason: denial))
            }
        }
        guard let enginePeerID = self.enginePeerID(for: peerID) else {
            return .failure(.failed("invalid peer id"))
        }
        let dataEvent = await rgAwaitNoErrorSignal(self.context.engine.data.get(
            TelegramEngine.EngineData.Item.Peer.Peer(id: enginePeerID),
            TelegramEngine.EngineData.Item.Peer.SendPaidMessageStars(id: enginePeerID),
            TelegramEngine.EngineData.Item.Peer.CopyProtectionEnabled(id: enginePeerID)
        ))
        if Task.isCancelled {
            return .failure(.cancelled)
        }
        guard await self.isValid() else {
            return .failure(.forbidden("runtime access is no longer valid"))
        }
        let loadedPeer: EnginePeer
        switch dataEvent {
        case .completed:
            return .failure(.failed("Telegram peer data is unavailable"))
        case let .value(value):
            guard let peer = value.0 else {
                return .failure(.notFound)
            }
            guard peer.id == enginePeerID else {
                return .failure(.failed("peer identity mismatch"))
            }
            guard !peer.isDeleted else {
                return .failure(.forbidden("the chat is deleted"))
            }
            guard !peer.isService else {
                return .failure(.forbidden("service chats are not available"))
            }
            if case .secretChat = peer {
                return .failure(.protected(reason: "secret chats are not available to Ray"))
            }
            if case .community = peer {
                return .failure(.unsupported("community chats are not supported"))
            }
            if peer.isCopyProtectionEnabled || value.2 {
                return .failure(.protected(reason: "copying is disabled in this chat"))
            }
            if requireWrite && value.1 != nil {
                return .failure(.forbidden("paid messages are not allowed"))
            }
            loadedPeer = peer
        }
        if let denial = RGRayActionPolicy.protectionDenial(info: resolved.info, protection: resolved.protection) {
            return .failure(.protected(reason: denial))
        }
        if RGChatProtection.isProtected(account: self.rgAccountID, peerId: enginePeerID) {
            return .failure(.protected(reason: "the chat is protected in the app"))
        }
        if requireWrite && !canSendMessagesToPeer(loadedPeer, ignoreDefault: false) {
            return .failure(.forbidden("sending messages is not allowed in this chat"))
        }
        if let error = await self.runtimeError() {
            return .failure(error)
        }
        return .success(RGRayActorChat(resolved: resolved, enginePeerID: enginePeerID, enginePeer: loadedPeer))
    }

    private func loadPostboxMessage(_ messageID: MessageId) async -> Result<Message?, RayTelegramError> {
        let event = await rgAwaitNoErrorSignal(self.context.account.postbox.transaction { transaction in
            return transaction.getMessage(messageID)
        })
        if Task.isCancelled {
            return .failure(.cancelled)
        }
        guard await self.isValid() else {
            return .failure(.forbidden("runtime access is no longer valid"))
        }
        switch event {
        case let .value(message):
            return .success(message)
        case .completed:
            return .failure(.failed("Postbox did not return a message result"))
        }
    }

    private func validateReadableMessage(
        ref: RayTelegramMessageRef,
        chat: RGRayActorChat,
        requireOwn: Bool
    ) async -> Result<(RayTelegramMessage, MessageId, Message), RayTelegramError> {
        let readResult = await RGRayActionChecks.resolveMessage(
            reader: self.reader,
            ref: ref,
            chat: chat.resolved,
            requireOwn: requireOwn
        )
        if Task.isCancelled {
            return .failure(.cancelled)
        }
        guard await self.isValid() else {
            return .failure(.forbidden("runtime access is no longer valid"))
        }
        let readMessage: RayTelegramMessage
        switch readResult {
        case let .failure(error):
            return .failure(error)
        case let .success(value):
            readMessage = value
        }
        guard let messageID = self.engineMessageID(for: ref) else {
            return .failure(.unsupported("only Telegram cloud messages are supported"))
        }
        let storedResult = await self.loadPostboxMessage(messageID)
        let maybeStored: Message?
        switch storedResult {
        case let .failure(error):
            return .failure(error)
        case let .success(value):
            maybeStored = value
        }
        guard let stored = maybeStored else {
            return .failure(.notFound)
        }
        guard stored.id == messageID else {
            return .failure(.failed("message identity mismatch"))
        }
        if stored.flags.contains(.Failed) || stored.flags.contains(.Unsent) {
            return .failure(.unavailable)
        }
        if stored.flags.contains(.CopyProtected) {
            return .failure(.protected(reason: "message has protected content"))
        }
        if stored.media.contains(where: { $0 is TelegramMediaAction }) {
            return .failure(.forbidden("service messages cannot be used for this action"))
        }
        if requireOwn && stored.flags.contains(.Incoming) {
            return .failure(.forbidden("only your own messages can be changed"))
        }
        guard RGRayActionThread.matches(
            storedThreadID: stored.threadId,
            referenceThreadID: ref.threadID,
            chatThreadID: chat.resolved.threadID,
            isForum: chat.resolved.info.isForum
        ) else {
            return .failure(.forbidden("message belongs to another thread"))
        }
        if let error = await self.runtimeError() {
            return .failure(error)
        }
        return .success((readMessage, messageID, stored))
    }

    private func validateReply(_ reply: RayTelegramMessageRef?, chat: RGRayActorChat) async -> Result<(MessageId, RayTelegramMessage)?, RayTelegramError> {
        guard let reply else {
            return .success(nil)
        }
        if let denial = RGRayActionPolicy.replyThreadDenial(reply: reply, peerID: chat.resolved.peerID, threadID: chat.resolved.threadID, isForum: chat.resolved.info.isForum) {
            return .failure(.forbidden(denial))
        }
        switch await self.validateReadableMessage(ref: reply, chat: chat, requireOwn: false) {
        case let .failure(error):
            return .failure(error)
        case let .success(value):
            return .success((value.1, value.0))
        }
    }

    private func validateDraftBasics(_ request: RayTelegramDraftRequest) -> RayTelegramError? {
        guard request.chat.accountID == self.accountID else {
            return .forbidden("request account does not match the runtime account")
        }
        if let threadID = request.chat.threadID, threadID <= 0 {
            return .failed("invalid thread id")
        }
        guard !request.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .failed("draft text must not be empty")
        }
        guard request.text.utf16.count <= 4096 else {
            return .failed("draft text is too long")
        }
        if let reply = request.replyTo {
            guard reply.accountID == self.accountID else {
                return .forbidden("reply account does not match the runtime account")
            }
            if let denial = RGRayActionPolicy.replyThreadDenial(reply: reply, peerID: request.chat.peerID, threadID: request.chat.threadID) {
                return .forbidden(denial)
            }
            guard reply.namespace == Namespaces.Message.Cloud, reply.messageID > 0 else {
                return .unsupported("only Telegram cloud messages can be replied to")
            }
        }
        return nil
    }

    private func loadChatInterfaceState(enginePeerID: PeerId, threadID: Int64?) async -> Result<ChatInterfaceState, RayTelegramError> {
        let rawEvent = await rgAwaitNoErrorSignal(self.context.account.postbox.transaction { transaction -> Bool in
            if let threadID {
                return transaction.getPeerChatThreadInterfaceState(enginePeerID, threadId: threadID)?.data != nil
            }
            return transaction.getPeerChatInterfaceState(enginePeerID)?.data != nil
        })
        if Task.isCancelled {
            return .failure(.cancelled)
        }
        guard await self.isValid() else {
            return .failure(.forbidden("runtime access is no longer valid"))
        }
        let rawHasData: Bool
        switch rawEvent {
        case let .value(value):
            rawHasData = value
        case .completed:
            return .failure(.failed("chat interface state could not be read"))
        }
        let event = await rgAwaitNoErrorSignal(self.context.engine.peers.getOpaqueChatInterfaceState(peerId: enginePeerID, threadId: threadID))
        if Task.isCancelled {
            return .failure(.cancelled)
        }
        guard await self.isValid() else {
            return .failure(.forbidden("runtime access is no longer valid"))
        }
        let opaque: OpaqueChatInterfaceState?
        switch event {
        case let .value(value):
            opaque = value
        case .completed:
            return .failure(.failed("chat interface state could not be read"))
        }
        if let opaque, let data = opaque.opaqueData {
            guard (try? EngineDecoder.decode(ChatInterfaceState.self, from: data)) != nil else {
                return .failure(.failed("chat interface state cannot be decoded safely"))
            }
        }
        if let opaque {
            return .success(ChatInterfaceState.parse(opaque))
        }
        if rawHasData {
            return .failure(.failed("chat interface state cannot be decoded safely"))
        }
        return .success(ChatInterfaceState())
    }

    /// Reads the stored interface state without admission/cancellation checks. Used only after a
    /// write to confirm what actually landed; it never changes state.
    private func readChatInterfaceStateAfterEffect(enginePeerID: PeerId, threadID: Int64?) async -> ChatInterfaceState? {
        let event = await rgAwaitNoErrorSignal(self.context.engine.peers.getOpaqueChatInterfaceState(peerId: enginePeerID, threadId: threadID))
        guard case let .value(opaque?) = event else {
            return nil
        }
        if let data = opaque.opaqueData {
            guard (try? EngineDecoder.decode(ChatInterfaceState.self, from: data)) != nil else {
                return nil
            }
        }
        return ChatInterfaceState.parse(opaque)
    }

    // MARK: Drafts

    public func draftPreview(_ request: RayTelegramDraftRequest) async -> Result<RayTelegramDraftPreview, RayTelegramError> {
        if let error = await self.authorizationError(requireMutation: false) {
            return .failure(error)
        }
        if let error = self.validateDraftBasics(request) {
            return .failure(error)
        }
        let chat: RGRayActorChat
        switch await self.validateChat(peerID: request.chat.peerID, threadID: request.chat.threadID, requireWrite: true) {
        case let .failure(error):
            return .failure(error)
        case let .success(value):
            chat = value
        }
        let replyMessage: RayTelegramMessage?
        switch await self.validateReply(request.replyTo, chat: chat) {
        case let .failure(error):
            return .failure(error)
        case let .success(value):
            replyMessage = value?.1
        }
        let stateResult = await self.loadChatInterfaceState(enginePeerID: chat.enginePeerID, threadID: chat.resolved.threadID)
        let state: ChatInterfaceState
        switch stateResult {
        case let .failure(error):
            return .failure(error)
        case let .success(value):
            state = value
        }
        let fingerprint = rgDraftFingerprint(state)
        if fingerprint.hasContent && fingerprint.hasUnsafeContent {
            return .failure(.unsupported("the existing draft contains attachments, rich content, formatting or edit/forward state and cannot be replaced safely"))
        }
        let existingDigest = fingerprint.hasContent ? fingerprint.digest() : nil
        let existingText: String? = fingerprint.hasContent ? fingerprint.text : nil
        let binding = RGRayActionBinding.make(
            effectKind: RGRayActionToolName.writeDraft,
            accountID: self.accountID,
            peerID: chat.resolved.peerID,
            threadID: chat.resolved.threadID,
            replyTo: request.replyTo,
            draftVersion: existingDigest ?? "none"
        )
        let replyDescription = request.replyTo.map { ref in
            return RGRayActionFormatting.replyDescription(ref: ref, message: replyMessage)
        }
        let preview = RayTelegramDraftPreview(
            chat: RayTelegramChatRef(accountID: self.accountID, peerID: chat.resolved.peerID, threadID: chat.resolved.threadID),
            recipientName: chat.resolved.info.title,
            chatTitle: chat.resolved.info.title,
            threadTitle: RGRayActionFormatting.threadTitle(threadID: chat.resolved.threadID),
            replyTo: request.replyTo,
            replyToDescription: replyDescription,
            text: request.text,
            targetBinding: binding,
            existingDraftText: existingText,
            existingDraftDigest: existingDigest
        )
        if let error = await self.runtimeError() {
            return .failure(error)
        }
        return .success(preview)
    }

    public func writeDraft(_ request: RayTelegramDraftRequest) async -> Result<RayTelegramDraftResult, RayTelegramError> {
        if let error = await self.authorizationError(requireMutation: true) {
            return .failure(error)
        }
        if let error = self.validateDraftBasics(request) {
            return .failure(error)
        }
        let chat: RGRayActorChat
        switch await self.validateChat(peerID: request.chat.peerID, threadID: request.chat.threadID, requireWrite: true) {
        case let .failure(error):
            return .failure(error)
        case let .success(value):
            chat = value
        }
        switch await self.validateReply(request.replyTo, chat: chat) {
        case let .failure(error):
            return .failure(error)
        case .success:
            break
        }
        let currentResult = await self.loadChatInterfaceState(enginePeerID: chat.enginePeerID, threadID: chat.resolved.threadID)
        let currentState: ChatInterfaceState
        switch currentResult {
        case let .failure(error):
            return .failure(error)
        case let .success(value):
            currentState = value
        }
        let currentFingerprint = rgDraftFingerprint(currentState)
        let currentDigest = currentFingerprint.hasContent ? currentFingerprint.digest() : nil
        if let error = await self.runtimeError() {
            return .failure(error)
        }
        if currentDigest != request.expectedDraftDigest {
            return .success(RayTelegramDraftResult(
                written: false,
                conflict: true,
                existingDraftDigest: currentDigest,
                note: "the Telegram draft changed; refresh the preview before approving again"
            ))
        }
        if currentFingerprint.hasContent && !request.allowReplaceExisting {
            return .success(RayTelegramDraftResult(
                written: false,
                conflict: true,
                existingDraftDigest: currentDigest,
                note: "an existing draft is never replaced without explicit replace_existing=true"
            ))
        }
        if currentFingerprint.hasContent && currentFingerprint.hasUnsafeContent {
            return .failure(.unsupported("the existing draft contains attachments, rich content or edit/forward state and cannot be replaced safely"))
        }
        if Task.isCancelled {
            return .failure(.cancelled)
        }
        if let error = await self.authorizationError(requireMutation: true) {
            return .failure(error)
        }
        // Revalidate chat protection/scope/write permission and the reply target immediately before
        // handing the update to Telegram; the closure below checks the draft digest once more.
        let finalChat: RGRayActorChat
        switch await self.validateChat(peerID: request.chat.peerID, threadID: request.chat.threadID, requireWrite: true) {
        case let .failure(error):
            return .failure(error)
        case let .success(value):
            finalChat = value
        }
        let finalReplyMessageID: MessageId?
        switch await self.validateReply(request.replyTo, chat: finalChat) {
        case let .failure(error):
            return .failure(error)
        case let .success(value):
            finalReplyMessageID = value?.0
        }
        if Task.isCancelled {
            return .failure(.cancelled)
        }

        // Expected post-write fingerprint for the exact plain-text draft and reply target we are
        // about to write; all other draft-relevant fields must remain unchanged.
        var expectedState = currentState.withUpdatedComposeInputState(ChatTextInputState(inputText: NSAttributedString(string: request.text)))
        if let finalReplyMessageID {
            expectedState = expectedState.withUpdatedReplyMessageSubject(ChatInterfaceState.ReplyMessageSubject(messageId: finalReplyMessageID, quote: nil, innerSubject: nil))
        } else {
            expectedState = expectedState.withUpdatedReplyMessageSubject(nil)
        }
        let expectedFingerprint = rgDraftFingerprint(expectedState)

        let outcomeBox = RGRayDraftUpdateOutcomeBox()
        let expectedDigest = request.expectedDraftDigest
        let allowReplaceExisting = request.allowReplaceExisting
        let newText = request.text
        let timestamp = Int32(Date().timeIntervalSince1970)
        let signal = ChatInterfaceState.updateDraftAtomically(
            engine: self.context.engine,
            peerId: finalChat.enginePeerID,
            threadId: finalChat.resolved.threadID,
            { state in
                let fingerprint = rgDraftFingerprint(state)
                let digest = fingerprint.hasContent ? fingerprint.digest() : nil
                if digest != expectedDigest {
                    outcomeBox.set(RGRayDraftUpdateOutcome(
                        written: false,
                        conflict: true,
                        existingDraftDigest: digest,
                        unsafe: false,
                        note: "the Telegram draft changed; refresh the preview before approving again"
                    ))
                    return nil
                }
                if fingerprint.hasContent && !allowReplaceExisting {
                    outcomeBox.set(RGRayDraftUpdateOutcome(
                        written: false,
                        conflict: true,
                        existingDraftDigest: digest,
                        unsafe: false,
                        note: "an existing draft is never replaced without explicit replace_existing=true"
                    ))
                    return nil
                }
                if fingerprint.hasContent && fingerprint.hasUnsafeContent {
                    outcomeBox.set(RGRayDraftUpdateOutcome(
                        written: false,
                        conflict: false,
                        existingDraftDigest: digest,
                        unsafe: true,
                        note: "the existing draft contains attachments, rich content, formatting or edit/forward state and cannot be replaced safely"
                    ))
                    return nil
                }
                var updated = state.withUpdatedComposeInputState(ChatTextInputState(inputText: NSAttributedString(string: newText)))
                if let finalReplyMessageID {
                    updated = updated.withUpdatedReplyMessageSubject(ChatInterfaceState.ReplyMessageSubject(messageId: finalReplyMessageID, quote: nil, innerSubject: nil))
                } else {
                    updated = updated.withUpdatedReplyMessageSubject(nil)
                }
                updated = updated.withUpdatedTimestamp(timestamp)
                outcomeBox.set(RGRayDraftUpdateOutcome(
                    written: true,
                    conflict: false,
                    existingDraftDigest: digest,
                    unsafe: false,
                    note: nil
                ))
                return updated
            }
        )
        let writeEvent = await rgAwaitNoErrorSignal(signal)
        let cancelledAfterEffect = Task.isCancelled
        let validAfterEffect = await self.isValid()
        guard let outcome = outcomeBox.current() else {
            return .failure(.failed("draft update produced no result"))
        }
        if outcome.written {
            guard case .value(true) = writeEvent else {
                return .failure(.failed("draft update could not be committed"))
            }
        }
        if outcome.unsafe {
            return .failure(.unsupported(outcome.note ?? "the existing draft cannot be replaced safely"))
        }
        if outcome.conflict {
            if cancelledAfterEffect {
                return .failure(.cancelled)
            }
            return .success(RayTelegramDraftResult(
                written: false,
                conflict: true,
                existingDraftDigest: outcome.existingDraftDigest,
                note: outcome.note
            ))
        }
        guard outcome.written else {
            return .failure(.failed(outcome.note ?? "the draft was not written"))
        }
        // Confirm what actually landed in Postbox: a silently skipped write or a later concurrent
        // writer must not be reported as our successful write.
        let storedAfterEffect = await self.readChatInterfaceStateAfterEffect(enginePeerID: finalChat.enginePeerID, threadID: finalChat.resolved.threadID)
        let afterFingerprint = storedAfterEffect.map { rgDraftFingerprint($0) }
        let replyMatches: Bool
        if let finalReplyMessageID {
            replyMatches = storedAfterEffect?.replyMessageSubject?.messageId == finalReplyMessageID
                && storedAfterEffect?.replyMessageSubject?.quote == nil
                && storedAfterEffect?.replyMessageSubject?.innerSubject == nil
        } else {
            replyMatches = storedAfterEffect?.replyMessageSubject == nil
        }
        let contentMatches = storedAfterEffect != nil
            && afterFingerprint == expectedFingerprint
            && afterFingerprint?.composeIsPlainText == true
        if !contentMatches || !replyMatches {
            if cancelledAfterEffect {
                return .failure(.cancelled)
            }
            return .success(RayTelegramDraftResult(
                written: false,
                conflict: true,
                existingDraftDigest: afterFingerprint.flatMap { $0.hasContent ? $0.digest() : nil },
                note: "the draft write could not be confirmed; refresh the preview before approving again"
            ))
        }
        var note = "Черновик записан в состояние ввода Telegram и поставлен в очередь синхронизации; сообщение не отправлено."
        if cancelledAfterEffect {
            note += " Отмена запрошена после начала записи; черновик уже мог записаться, не повторяйте без проверки."
        }
        if !validAfterEffect {
            note += " Допуск изменился во время записи; проверьте черновик перед повторной попыткой."
        }
        return .success(RayTelegramDraftResult(
            written: true,
            conflict: false,
            existingDraftDigest: outcome.existingDraftDigest,
            note: note
        ))
    }

    // MARK: Send, reply, schedule

    public func sendMessage(_ request: RayTelegramSendRequest) async -> Result<RayTelegramSendResult, RayTelegramError> {
        if request.scheduleDate != nil {
            return .failure(.unsupported("sendMessage cannot include a schedule date"))
        }
        return await self.performSend(request, isScheduled: false)
    }

    public func scheduleMessage(_ request: RayTelegramSendRequest) async -> Result<RayTelegramSendResult, RayTelegramError> {
        guard request.scheduleDate != nil else {
            return .failure(.failed("scheduleMessage requires a schedule date"))
        }
        return await self.performSend(request, isScheduled: true)
    }

    private func performSend(_ request: RayTelegramSendRequest, isScheduled: Bool) async -> Result<RayTelegramSendResult, RayTelegramError> {
        guard request.chat.accountID == self.accountID else {
            return .failure(.forbidden("request account does not match the runtime account"))
        }
        if let threadID = request.chat.threadID, threadID <= 0 {
            return .failure(.failed("invalid thread id"))
        }
        guard !request.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .failure(.failed("message text must not be empty"))
        }
        guard request.text.utf16.count <= 4096 else {
            return .failure(.failed("message text is too long"))
        }
        guard !request.operationID.rawValue.isEmpty, request.operationID.rawValue != "op-unknown" else {
            return .failure(.forbidden("a real operation id is required"))
        }
        guard let parsedEffectKey = RGRayEffectKeyParser.parse(request.effectKey),
              parsedEffectKey.operationID == request.operationID.rawValue else {
            return .failure(.forbidden("a real operation id and matching approved effect key are required"))
        }
        let expectedEffectKind = isScheduled ? RGRayActionToolName.schedule : (request.replyTo == nil ? RGRayActionToolName.send : RGRayActionToolName.reply)
        guard parsedEffectKey.effectKind == expectedEffectKind else {
            return .failure(.forbidden("approved effect kind does not match this action"))
        }
        guard !request.silent else {
            return .failure(.unsupported("silent sending is not supported by this action"))
        }
        if let reply = request.replyTo {
            guard reply.accountID == self.accountID else {
                return .failure(.forbidden("reply account does not match the runtime account"))
            }
            if let denial = RGRayActionPolicy.replyThreadDenial(reply: reply, peerID: request.chat.peerID, threadID: request.chat.threadID) {
                return .failure(.forbidden(denial))
            }
            guard reply.namespace == Namespaces.Message.Cloud, reply.messageID > 0 else {
                return .failure(.unsupported("only Telegram cloud messages can be replied to"))
            }
        }
        if isScheduled {
            guard let scheduleDate = request.scheduleDate else {
                return .failure(.failed("scheduleMessage requires a schedule date"))
            }
            let timestamp = scheduleDate.timeIntervalSince1970
            guard timestamp > 0, timestamp <= TimeInterval(Int32.max) else {
                return .failure(.failed("scheduled time is out of Telegram range"))
            }
        } else if request.scheduleDate != nil {
            return .failure(.unsupported("sendMessage cannot include a schedule date"))
        }
        let scheduleAtForDigest: Int64? = isScheduled ? request.scheduleDate.map { Int64($0.timeIntervalSince1970) } : nil
        guard let expectedArgumentsDigest = RGRayActionSendArguments.digest(
            peerID: request.chat.peerID,
            threadID: request.chat.threadID,
            replyTo: request.replyTo,
            text: request.text,
            scheduleAt: scheduleAtForDigest
        ), parsedEffectKey.argumentsDigest == expectedArgumentsDigest else {
            return .failure(.forbidden("approved arguments digest does not match this action"))
        }
        let duplicate = self.withStateLock {
            let found = self.inFlightEffectKeys.contains(request.effectKey) || self.usedEffectKeys.contains(request.effectKey)
            if !found {
                self.inFlightEffectKeys.insert(request.effectKey)
            }
            return found
        }
        if duplicate {
            return .failure(.ambiguous("this effect is already in progress or was already submitted"))
        }
        var didStartEffect = false
        defer {
            self.withStateLock {
                self.inFlightEffectKeys.remove(request.effectKey)
                if didStartEffect {
                    self.usedEffectKeys.insert(request.effectKey)
                }
            }
        }
        if let error = await self.authorizationError(requireMutation: true) {
            return .failure(error)
        }
        let chat: RGRayActorChat
        switch await self.validateChat(peerID: request.chat.peerID, threadID: request.chat.threadID, requireWrite: true) {
        case let .failure(error):
            return .failure(error)
        case let .success(value):
            chat = value
        }
        switch await self.validateReply(request.replyTo, chat: chat) {
        case let .failure(error):
            return .failure(error)
        case .success:
            break
        }
        var scheduleTime: Int32?
        if let scheduleDate = request.scheduleDate {
            guard scheduleDate.timeIntervalSince1970 > Date().timeIntervalSince1970 else {
                return .failure(.failed("the scheduled time is now in the past"))
            }
            let rawTimestamp = Int64(scheduleDate.timeIntervalSince1970)
            guard rawTimestamp > 0, rawTimestamp <= Int64(Int32.max), let exact = Int32(exactly: rawTimestamp) else {
                return .failure(.failed("scheduled time is out of Telegram range"))
            }
            scheduleTime = exact
        }
        var bindingExtras: [(String, String)] = []
        if scheduleTime != nil, let scheduleDate = request.scheduleDate {
            bindingExtras.append(("scheduleAt", String(Int64(scheduleDate.timeIntervalSince1970))))
        }
        let expectedBinding = RGRayActionBinding.make(
            effectKind: expectedEffectKind,
            accountID: self.accountID,
            peerID: request.chat.peerID,
            threadID: request.chat.threadID,
            replyTo: request.replyTo,
            extras: bindingExtras
        )
        guard parsedEffectKey.targetBinding == expectedBinding else {
            return .failure(.forbidden("approved target binding does not match this action"))
        }
        if Task.isCancelled {
            return .failure(.cancelled)
        }
        if let error = await self.authorizationError(requireMutation: true) {
            return .failure(error)
        }
        // Revalidate protection, scope, write permission and the reply target once more after the
        // final await, immediately before handing the message to Telegram.
        let finalChat: RGRayActorChat
        switch await self.validateChat(peerID: request.chat.peerID, threadID: request.chat.threadID, requireWrite: true) {
        case let .failure(error):
            return .failure(error)
        case let .success(value):
            finalChat = value
        }
        let finalReply: MessageId?
        switch await self.validateReply(request.replyTo, chat: finalChat) {
        case let .failure(error):
            return .failure(error)
        case let .success(value):
            finalReply = value?.0
        }
        if Task.isCancelled {
            return .failure(.cancelled)
        }
        let replySubject = finalReply.map { messageID in
            return EngineMessageReplySubject(messageId: messageID, quote: nil, innerSubject: nil)
        }
        var attributes: [MessageAttribute] = []
        if let scheduleTime {
            attributes.append(OutgoingScheduleInfoMessageAttribute(scheduleTime: scheduleTime, repeatPeriod: nil))
        }
        // Ray origin marker: kept separate from isPluginOrigin (reserved for the plugin host).
        // The notification flag survives the outgoing attribute whitelist immediately; the custom
        // attribute carrying turnID is attached to the stored message below.
        attributes.append(contentsOf: RGRayOriginTracking.originAttributes(turnID: request.originTurnID.rawValue))
        let message = EnqueueMessage.message(
            text: request.text,
            attributes: attributes,
            inlineStickers: [:],
            mediaReference: nil,
            threadId: finalChat.resolved.threadID,
            replyToMessageId: replySubject,
            replyToStoryId: nil,
            localGroupingKey: nil,
            correlationId: nil,
            bubbleUpEmojiOrStickersets: []
        )
        didStartEffect = true
        let signal = enqueueMessages(
            account: self.context.account,
            peerId: finalChat.enginePeerID,
            messages: [message],
            isPluginOrigin: false
        )
        let event = await rgAwaitNoErrorSignal(signal)
        let cancelledAfterEffect = Task.isCancelled
        let validAfterEffect = await self.isValid()
        var trailingNote = ""
        if cancelledAfterEffect {
            trailingNote += " Отмена запрошена после постановки в очередь Telegram; не повторяйте отправку автоматически."
        }
        if !validAfterEffect {
            trailingNote += " Допуск изменился после постановки в очередь; проверьте чат перед любыми действиями."
        }
        switch event {
        case .completed:
            return .success(RayTelegramSendResult(
                localMessageIDs: [],
                status: .unknown,
                note: "Telegram не вернул результат постановки в очередь; проверьте чат, не повторяйте автоматически." + trailingNote
            ))
        case let .value(maybeMessageIDs):
            let messageIDs = maybeMessageIDs.compactMap { $0 }
            guard !messageIDs.isEmpty else {
                return .failure(.failed("Telegram не принял сообщение в локальную очередь; не повторяйте отправку слепо." + trailingNote))
            }
            let localIDs = messageIDs.map { self.formatLocalMessageID($0) }
            for messageID in messageIDs {
                let globalID = await self.attachRayOrigin(messageID: messageID, turnID: request.originTurnID.rawValue)
                let localID = self.formatLocalMessageID(messageID)
                self.withStateLock {
                    self.trackedSends[localID] = RGRayTrackedSend(
                        peerID: messageID.peerId,
                        messageID: messageID,
                        globalID: globalID,
                        scheduled: scheduleTime != nil
                    )
                }
            }
            let note = "Сообщение поставлено в локальную очередь Telegram. Локальный id не подтверждает доставку; проверьте статус или чат." + trailingNote
            return .success(RayTelegramSendResult(
                localMessageIDs: localIDs,
                status: .queued,
                note: note
            ))
        }
    }

    /// Attaches the custom Ray origin attribute (with turnID) to the stored local message and
    /// returns its globally unique id. The initial enqueue already carries the whitelisted
    /// NotificationInfo flag; direct Postbox update is needed because the outgoing/forward
    /// attribute filters drop custom attributes before local storage.
    private func attachRayOrigin(messageID: MessageId, turnID: String?) async -> Int64? {
        let event = await rgAwaitNoErrorSignal(self.context.account.postbox.transaction { transaction -> Int64? in
            guard let stored = transaction.getMessage(messageID) else {
                return nil
            }
            let globalID = stored.globallyUniqueId
            let hasOriginAttribute = stored.attributes.contains(where: { $0 is RGRayOriginMessageAttribute })
            let existingTurnID = RGRayOriginMessageAttribute.originTurnID(in: stored.attributes)
            let hasRayFlag = stored.attributes.contains(where: { attribute in
                guard let notification = attribute as? NotificationInfoMessageAttribute else {
                    return false
                }
                return notification.flags.contains(.rayOrigin)
            })
            if !hasOriginAttribute || existingTurnID != turnID || !hasRayFlag {
                transaction.updateMessage(messageID, update: { current in
                    var attributes = current.attributes.filter { !($0 is RGRayOriginMessageAttribute) }
                    if let index = attributes.firstIndex(where: { $0 is NotificationInfoMessageAttribute }),
                       let notification = attributes[index] as? NotificationInfoMessageAttribute,
                       !notification.flags.contains(.rayOrigin) {
                        let mergedFlags = NotificationInfoMessageAttributeFlags(rawValue: notification.flags.rawValue | NotificationInfoMessageAttributeFlags.rayOrigin.rawValue)
                        attributes[index] = NotificationInfoMessageAttribute(flags: mergedFlags)
                    } else if !attributes.contains(where: { ($0 as? NotificationInfoMessageAttribute)?.flags.contains(.rayOrigin) == true }) {
                        attributes.append(NotificationInfoMessageAttribute(flags: .rayOrigin))
                    }
                    attributes.append(RGRayOriginMessageAttribute(turnID: turnID))
                    let forwardInfo = current.forwardInfo.flatMap(StoreMessageForwardInfo.init)
                    return .update(StoreMessage(id: current.id, customStableId: nil, globallyUniqueId: current.globallyUniqueId, groupingKey: current.groupingKey, threadId: current.threadId, timestamp: current.timestamp, flags: StoreMessageFlags(current.flags), tags: current.tags, globalTags: current.globalTags, localTags: current.localTags, forwardInfo: forwardInfo, authorId: current.author?.id, text: current.text, attributes: attributes, media: current.media))
                })
            }
            return globalID
        })
        if case let .value(value) = event {
            return value
        }
        return nil
    }

    private func formatLocalMessageID(_ messageID: MessageId) -> String {
        return "\(messageID.peerId.toInt64()):\(messageID.namespace):\(messageID.id)"
    }

    public func deliveryStatus(localMessageID: String) async -> RayTelegramDeliveryStatus {
        if Task.isCancelled {
            return .unknown
        }
        guard self.context.account.id.rg.stringValue == self.accountID.rawValue,
              self.snapshot.accountID == self.accountID,
              self.reader.accountID == self.accountID else {
            return .unknown
        }
        guard await self.isValid() else {
            return .unknown
        }
        let tracked = self.withStateLock {
            let found = self.trackedSends[localMessageID]
            return found
        }
        guard let tracked else {
            return .unknown
        }
        let event = await rgAwaitNoErrorSignal(self.context.account.postbox.transaction { transaction -> RayTelegramDeliveryStatus in
            func status(for message: Message) -> RayTelegramDeliveryStatus {
                if message.flags.contains(.Failed) {
                    return .failed
                }
                if message.flags.contains(.Unsent) || message.flags.contains(.Sending) {
                    return .queued
                }
                if message.id.namespace == Namespaces.Message.Cloud {
                    if tracked.scheduled && message.attributes.contains(where: { $0 is OutgoingScheduleInfoMessageAttribute }) {
                        return .queued
                    }
                    return .sent
                }
                if message.id.namespace == Namespaces.Message.ScheduledCloud || message.id.namespace == Namespaces.Message.ScheduledLocal {
                    return .queued
                }
                return .queued
            }
            if let local = transaction.getMessage(tracked.messageID) {
                return status(for: local)
            }
            if let globalID = tracked.globalID,
               let mappedID = transaction.messageIdForGloballyUniqueMessageId(peerId: tracked.peerID, id: globalID),
               let mapped = transaction.getMessage(mappedID) {
                return status(for: mapped)
            }
            return .unknown
        })
        if Task.isCancelled {
            return .unknown
        }
        guard await self.isValid() else {
            return .unknown
        }
        switch event {
        case let .value(status):
            return status
        case .completed:
            return .unknown
        }
    }

    // MARK: Navigation

    public func openMessage(_ ref: RayTelegramMessageRef) async -> Result<Void, RayTelegramError> {
        if let error = await self.authorizationError(requireMutation: true) {
            return .failure(error)
        }
        guard ref.accountID == self.accountID else {
            return .failure(.forbidden("message reference belongs to another account"))
        }
        guard let messageID = self.engineMessageID(for: ref) else {
            return .failure(.unsupported("only Telegram cloud messages can be opened"))
        }
        let chat: RGRayActorChat
        switch await self.validateChat(peerID: ref.peerID, threadID: ref.threadID, requireWrite: false) {
        case let .failure(error):
            return .failure(error)
        case let .success(value):
            chat = value
        }
        switch await self.validateReadableMessage(ref: ref, chat: chat, requireOwn: false) {
        case let .failure(error):
            return .failure(error)
        case .success:
            break
        }
        if Task.isCancelled {
            return .failure(.cancelled)
        }
        let result = await MainActor.run { () -> Result<Void, RayTelegramError> in
            if Task.isCancelled {
                return .failure(.cancelled)
            }
            guard let navigationController = self.context.sharedContext.mainWindow?.viewController as? NavigationController else {
                return .failure(.unavailable)
            }
            if let threadID = ref.threadID {
                guard chat.resolved.info.isForum else {
                    return .failure(.unsupported("opening a forum topic is not available for this chat"))
                }
                let _ = self.context.sharedContext.navigateToForumThread(
                    context: self.context,
                    peerId: chat.enginePeerID,
                    threadId: threadID,
                    messageId: messageID,
                    navigationController: navigationController,
                    activateInput: nil,
                    scrollToEndIfExists: false,
                    keepStack: .always,
                    animated: true
                ).startStandalone()
                return .success(())
            }
            self.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(
                navigationController: navigationController,
                context: self.context,
                chatLocation: .peer(chat.enginePeer),
                subject: .message(
                    id: .id(messageID),
                    highlight: ChatControllerSubject.MessageHighlight(quote: nil),
                    timecode: nil,
                    setupReply: false
                ),
                keepStack: .always,
                useExisting: true
            ))
            return .success(())
        }
        switch result {
        case .failure:
            return result
        case .success:
            let validAfterEffect = await self.isValid()
            if !validAfterEffect {
                return .failure(.network("navigation was performed, but runtime access changed before confirmation; do not repeat automatically"))
            }
            return .success(())
        }
    }

    public func openChat(_ chat: RayTelegramChatRef) async -> Result<Void, RayTelegramError> {
        if let error = await self.authorizationError(requireMutation: true) {
            return .failure(error)
        }
        guard chat.accountID == self.accountID else {
            return .failure(.forbidden("chat reference belongs to another account"))
        }
        let resolvedChat: RGRayActorChat
        switch await self.validateChat(peerID: chat.peerID, threadID: chat.threadID, requireWrite: false) {
        case let .failure(error):
            return .failure(error)
        case let .success(value):
            resolvedChat = value
        }
        if Task.isCancelled {
            return .failure(.cancelled)
        }
        let result = await MainActor.run { () -> Result<Void, RayTelegramError> in
            if Task.isCancelled {
                return .failure(.cancelled)
            }
            guard let navigationController = self.context.sharedContext.mainWindow?.viewController as? NavigationController else {
                return .failure(.unavailable)
            }
            if let threadID = chat.threadID {
                guard resolvedChat.resolved.info.isForum else {
                    return .failure(.unsupported("opening a forum topic is not available for this chat"))
                }
                let _ = self.context.sharedContext.navigateToForumThread(
                    context: self.context,
                    peerId: resolvedChat.enginePeerID,
                    threadId: threadID,
                    messageId: nil,
                    navigationController: navigationController,
                    activateInput: nil,
                    scrollToEndIfExists: false,
                    keepStack: .always,
                    animated: true
                ).startStandalone()
                return .success(())
            }
            self.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(
                navigationController: navigationController,
                context: self.context,
                chatLocation: .peer(resolvedChat.enginePeer)
            ))
            return .success(())
        }
        switch result {
        case .failure:
            return result
        case .success:
            let validAfterEffect = await self.isValid()
            if !validAfterEffect {
                return .failure(.network("navigation was performed, but runtime access changed before confirmation; do not repeat automatically"))
            }
            return .success(())
        }
    }

    // MARK: Second queue actions

    public func setReaction(_ request: RayTelegramReactionRequest) async -> Result<Void, RayTelegramError> {
        if let error = await self.authorizationError(requireMutation: true) {
            return .failure(error)
        }
        guard request.message.accountID == self.accountID else {
            return .failure(.forbidden("message reference belongs to another account"))
        }
        let normalizedReaction = request.reaction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedReaction.isEmpty, normalizedReaction == request.reaction, normalizedReaction.count <= 64 else {
            return .failure(.failed("invalid reaction"))
        }
        let lowered = normalizedReaction.lowercased()
        guard lowered != "stars" && lowered != "star" && lowered != "paid" else {
            return .failure(.forbidden("paid reactions are not allowed"))
        }
        let chat: RGRayActorChat
        switch await self.validateChat(peerID: request.message.peerID, threadID: request.message.threadID, requireWrite: false) {
        case let .failure(error):
            return .failure(error)
        case let .success(value):
            chat = value
        }
        switch await self.validateReadableMessage(ref: request.message, chat: chat, requireOwn: false) {
        case let .failure(error):
            return .failure(error)
        case .success:
            break
        }
        guard canSendReactionsToPeer(chat.enginePeer, ignoreDefault: false) else {
            return .failure(.forbidden("reactions are not allowed in this chat"))
        }
        if Task.isCancelled {
            return .failure(.cancelled)
        }
        if let error = await self.authorizationError(requireMutation: true) {
            return .failure(error)
        }
        if Task.isCancelled {
            return .failure(.cancelled)
        }
        // Reactions require reaction permission, not message-sending permission. Revalidate the chat
        // and message immediately before the local optimistic update and its background sync.
        let finalChat: RGRayActorChat
        switch await self.validateChat(peerID: request.message.peerID, threadID: request.message.threadID, requireWrite: false) {
        case let .failure(error):
            return .failure(error)
        case let .success(value):
            finalChat = value
        }
        let finalValidated: (RayTelegramMessage, MessageId, Message)
        switch await self.validateReadableMessage(ref: request.message, chat: finalChat, requireOwn: false) {
        case let .failure(error):
            return .failure(error)
        case let .success(value):
            finalValidated = value
        }
        guard canSendReactionsToPeer(finalChat.enginePeer, ignoreDefault: false) else {
            return .failure(.forbidden("reactions are not allowed in this chat"))
        }
        if Task.isCancelled {
            return .failure(.cancelled)
        }
        await rgAwaitCompletion(updateMessageReactionsInteractively(
            account: self.context.account,
            messageIds: [finalValidated.1],
            reactions: [.builtin(request.reaction)],
            isLarge: false,
            storeAsRecentlyUsed: false,
            add: false
        ))
        let validAfterEffect = await self.isValid()
        if !validAfterEffect {
            return .failure(.network("reaction may have been applied locally and queued, but runtime access changed before confirmation; do not retry automatically, check the message in Telegram"))
        }
        return .success(())
    }

    public func editMessage(_ request: RayTelegramEditRequest) async -> Result<Void, RayTelegramError> {
        if let error = await self.authorizationError(requireMutation: true) {
            return .failure(error)
        }
        guard request.message.accountID == self.accountID else {
            return .failure(.forbidden("message reference belongs to another account"))
        }
        guard !request.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .failure(.failed("message text must not be empty"))
        }
        guard request.text.utf16.count <= 4096 else {
            return .failure(.failed("message text is too long"))
        }
        let chat: RGRayActorChat
        switch await self.validateChat(peerID: request.message.peerID, threadID: request.message.threadID, requireWrite: true) {
        case let .failure(error):
            return .failure(error)
        case let .success(value):
            chat = value
        }
        switch await self.validateReadableMessage(ref: request.message, chat: chat, requireOwn: true) {
        case let .failure(error):
            return .failure(error)
        case .success:
            break
        }
        if Task.isCancelled {
            return .failure(.cancelled)
        }
        if let error = await self.authorizationError(requireMutation: true) {
            return .failure(error)
        }
        if Task.isCancelled {
            return .failure(.cancelled)
        }
        let finalChat: RGRayActorChat
        switch await self.validateChat(peerID: request.message.peerID, threadID: request.message.threadID, requireWrite: true) {
        case let .failure(error):
            return .failure(error)
        case let .success(value):
            finalChat = value
        }
        let finalValidated: (RayTelegramMessage, MessageId, Message)
        switch await self.validateReadableMessage(ref: request.message, chat: finalChat, requireOwn: true) {
        case let .failure(error):
            return .failure(error)
        case let .success(value):
            finalValidated = value
        }
        if Task.isCancelled {
            return .failure(.cancelled)
        }
        let signal = self.context.engine.messages.requestEditMessage(
            messageId: finalValidated.1,
            text: request.text,
            media: .keep,
            entities: TextEntitiesMessageAttribute(entities: []),
            richText: nil,
            inlineStickers: [:],
            disableUrlPreview: false
        )
        let event = await rgAwaitErrorSignal(signal, map: { result -> Bool? in
            if case let .done(value) = result {
                return value
            }
            return nil
        })
        let validAfterEffect = await self.isValid()
        switch event {
        case .completed:
            return .failure(.network("Telegram edit result is unknown; do not retry automatically, check the message"))
        case let .failed(error):
            return .failure(self.mapEditError(error))
        case let .value(done):
            if done {
                if !validAfterEffect {
                    return .failure(.network("edit was confirmed by Telegram, but runtime access changed before completion; do not retry automatically, review the message in Telegram"))
                }
                return .success(())
            }
            return .failure(.failed("Telegram did not confirm the edit"))
        }
    }

    private func mapEditError(_ error: RequestEditMessageError) -> RayTelegramError {
        switch error {
        case .generic:
            return .failed("Telegram failed to edit the message")
        case .restricted:
            return .forbidden("editing this message is restricted")
        case .textTooLong:
            return .failed("message text is too long")
        case .invalidGrouping:
            return .unsupported("this grouped message cannot be edited as text")
        }
    }

    public func forwardMessage(_ request: RayTelegramForwardRequest) async -> Result<Void, RayTelegramError> {
        if let error = await self.authorizationError(requireMutation: true) {
            return .failure(error)
        }
        guard request.source.accountID == self.accountID, request.destination.accountID == self.accountID else {
            return .failure(.forbidden("forward request belongs to another account"))
        }
        if let threadID = request.destination.threadID, threadID <= 0 {
            return .failure(.failed("invalid destination thread id"))
        }
        let sourceChat: RGRayActorChat
        switch await self.validateChat(peerID: request.source.peerID, threadID: request.source.threadID, requireWrite: false) {
        case let .failure(error):
            return .failure(error)
        case let .success(value):
            sourceChat = value
        }
        switch await self.validateReadableMessage(ref: request.source, chat: sourceChat, requireOwn: false) {
        case let .failure(error):
            return .failure(error)
        case .success:
            break
        }
        switch await self.validateChat(peerID: request.destination.peerID, threadID: request.destination.threadID, requireWrite: true) {
        case let .failure(error):
            return .failure(error)
        case .success:
            break
        }
        if Task.isCancelled {
            return .failure(.cancelled)
        }
        if let error = await self.authorizationError(requireMutation: true) {
            return .failure(error)
        }
        if Task.isCancelled {
            return .failure(.cancelled)
        }
        let finalSourceChat: RGRayActorChat
        switch await self.validateChat(peerID: request.source.peerID, threadID: request.source.threadID, requireWrite: false) {
        case let .failure(error):
            return .failure(error)
        case let .success(value):
            finalSourceChat = value
        }
        let finalSource: (RayTelegramMessage, MessageId, Message)
        switch await self.validateReadableMessage(ref: request.source, chat: finalSourceChat, requireOwn: false) {
        case let .failure(error):
            return .failure(error)
        case let .success(value):
            finalSource = value
        }
        let finalDestination: RGRayActorChat
        switch await self.validateChat(peerID: request.destination.peerID, threadID: request.destination.threadID, requireWrite: true) {
        case let .failure(error):
            return .failure(error)
        case let .success(value):
            finalDestination = value
        }
        if Task.isCancelled {
            return .failure(.cancelled)
        }
        let signal = enqueueMessages(
            account: self.context.account,
            peerId: finalDestination.enginePeerID,
            messages: [
                EnqueueMessage.forward(
                    source: finalSource.1,
                    threadId: finalDestination.resolved.threadID,
                    grouping: .none,
                    attributes: RGRayOriginTracking.originAttributes(turnID: nil),
                    correlationId: nil
                )
            ],
            isPluginOrigin: false
        )
        let event = await rgAwaitNoErrorSignal(signal)
        let validAfterEffect = await self.isValid()
        switch event {
        case .completed:
            return .failure(.network("Telegram forward result is unknown; do not retry automatically, check the destination chat"))
        case let .value(maybeMessageIDs):
            let messageIDs = maybeMessageIDs.compactMap { $0 }
            guard !messageIDs.isEmpty else {
                return .failure(.network("Telegram did not report a queued forward; do not retry automatically, check the destination chat"))
            }
            for messageID in messageIDs {
                let _ = await self.attachRayOrigin(messageID: messageID, turnID: nil)
            }
            if !validAfterEffect {
                return .failure(.network("forward was queued locally, but runtime access changed before confirmation; do not retry automatically, check the destination chat"))
            }
            return .success(())
        }
    }

    public func deleteMessages(_ request: RayTelegramDeleteRequest) async -> Result<Void, RayTelegramError> {
        if let error = await self.authorizationError(requireMutation: true) {
            return .failure(error)
        }
        guard !request.messages.isEmpty, request.messages.count <= 20 else {
            return .failure(.failed("between 1 and 20 messages must be specified"))
        }
        var seen = Set<RayTelegramMessageRef>()
        for ref in request.messages {
            guard ref.accountID == self.accountID else {
                return .failure(.forbidden("message reference belongs to another account"))
            }
            guard seen.insert(ref).inserted else {
                return .failure(.failed("duplicate message reference"))
            }
        }
        guard let first = request.messages.first else {
            return .failure(.failed("no messages to delete"))
        }
        for ref in request.messages {
            guard ref.peerID == first.peerID, ref.threadID == first.threadID else {
                return .failure(.forbidden("all messages must belong to the same chat and thread"))
            }
        }
        let chat: RGRayActorChat
        switch await self.validateChat(peerID: first.peerID, threadID: first.threadID, requireWrite: false) {
        case let .failure(error):
            return .failure(error)
        case let .success(value):
            chat = value
        }
        var initialMessageIDs: [MessageId] = []
        for ref in request.messages {
            switch await self.validateReadableMessage(ref: ref, chat: chat, requireOwn: true) {
            case let .failure(error):
                return .failure(error)
            case let .success(value):
                initialMessageIDs.append(value.1)
            }
        }
        // Re-check ownership, protection, thread identity and existence for every target in one
        // transaction. The final validation below runs after this await and before the effect.
        let refs = request.messages
        let chatThreadID = chat.resolved.threadID
        let isForum = chat.resolved.info.isForum
        let verifyEvent = await rgAwaitNoErrorSignal(self.context.account.postbox.transaction { transaction -> Bool in
            for (index, messageID) in initialMessageIDs.enumerated() {
                guard index < refs.count else {
                    return false
                }
                let ref = refs[index]
                guard let message = transaction.getMessage(messageID),
                      !message.flags.contains(.Incoming),
                      !message.flags.contains(.Failed),
                      !message.flags.contains(.Unsent),
                      !message.flags.contains(.CopyProtected),
                      !message.media.contains(where: { $0 is TelegramMediaAction }),
                      RGRayActionThread.matches(
                          storedThreadID: message.threadId,
                          referenceThreadID: ref.threadID,
                          chatThreadID: chatThreadID,
                          isForum: isForum
                      ) else {
                    return false
                }
            }
            return true
        })
        switch verifyEvent {
        case let .value(value):
            guard value else {
                return .failure(.failed("one of the messages is no longer available for deletion"))
            }
        case .completed:
            return .failure(.failed("Telegram message verification returned no result"))
        }
        let finalChat: RGRayActorChat
        switch await self.validateChat(peerID: first.peerID, threadID: first.threadID, requireWrite: false) {
        case let .failure(error):
            return .failure(error)
        case let .success(value):
            finalChat = value
        }
        var messageIDs: [MessageId] = []
        for ref in request.messages {
            switch await self.validateReadableMessage(ref: ref, chat: finalChat, requireOwn: true) {
            case let .failure(error):
                return .failure(error)
            case let .success(value):
                messageIDs.append(value.1)
            }
        }
        if Task.isCancelled {
            return .failure(.cancelled)
        }
        let deletionType: InteractiveMessagesDeletionType = finalChat.enginePeerID == self.context.account.peerId ? .forLocalPeer : .forEveryone
        let signal = self.context.engine.messages.deleteMessagesInteractively(messageIds: messageIDs, type: deletionType)
        _ = await rgAwaitNoErrorSignal(signal)
        let validAfterEffect = await self.isValid()
        if !validAfterEffect {
            return .failure(.network("deletion may have been queued locally, but runtime access changed before confirmation; do not retry automatically, check the chat in Telegram"))
        }
        return .success(())
    }

    public func setArchived(_ request: RayTelegramChatStateRequest) async -> Result<Void, RayTelegramError> {
        if let error = await self.authorizationError(requireMutation: true) {
            return .failure(error)
        }
        guard request.chat.accountID == self.accountID else {
            return .failure(.forbidden("chat reference belongs to another account"))
        }
        guard request.chat.threadID == nil else {
            return .failure(.unsupported("archive is only supported for whole chats, not topics"))
        }
        let chat: RGRayActorChat
        switch await self.validateChat(peerID: request.chat.peerID, threadID: nil, requireWrite: false) {
        case let .failure(error):
            return .failure(error)
        case let .success(value):
            chat = value
        }
        guard chat.enginePeerID != self.context.account.peerId else {
            return .failure(.forbidden("Saved Messages cannot be archived"))
        }
        if Task.isCancelled {
            return .failure(.cancelled)
        }
        if let error = await self.authorizationError(requireMutation: true) {
            return .failure(error)
        }
        if Task.isCancelled {
            return .failure(.cancelled)
        }
        let finalChat: RGRayActorChat
        switch await self.validateChat(peerID: request.chat.peerID, threadID: nil, requireWrite: false) {
        case let .failure(error):
            return .failure(error)
        case let .success(value):
            finalChat = value
        }
        guard finalChat.enginePeerID != self.context.account.peerId else {
            return .failure(.forbidden("Saved Messages cannot be archived"))
        }
        if Task.isCancelled {
            return .failure(.cancelled)
        }
        let group: EngineChatList.Group = request.value ? .archive : .root
        await rgAwaitCompletion(self.context.engine.peers.updatePeersGroupIdInteractively(peerIds: [finalChat.enginePeerID], groupId: group))
        let validAfterEffect = await self.isValid()
        if !validAfterEffect {
            return .failure(.network("archive change may have been applied locally, but runtime access changed before confirmation; do not retry automatically, check the chat"))
        }
        return .success(())
    }

    public func setPinned(_ request: RayTelegramPinRequest) async -> Result<Void, RayTelegramError> {
        if let error = await self.authorizationError(requireMutation: true) {
            return .failure(error)
        }
        guard request.message.accountID == self.accountID else {
            return .failure(.forbidden("message reference belongs to another account"))
        }
        let chat: RGRayActorChat
        switch await self.validateChat(peerID: request.message.peerID, threadID: request.message.threadID, requireWrite: false) {
        case let .failure(error):
            return .failure(error)
        case let .success(value):
            chat = value
        }
        switch await self.validateReadableMessage(ref: request.message, chat: chat, requireOwn: false) {
        case let .failure(error):
            return .failure(error)
        case .success:
            break
        }
        if Task.isCancelled {
            return .failure(.cancelled)
        }
        if let error = await self.authorizationError(requireMutation: true) {
            return .failure(error)
        }
        if Task.isCancelled {
            return .failure(.cancelled)
        }
        let finalChat: RGRayActorChat
        switch await self.validateChat(peerID: request.message.peerID, threadID: request.message.threadID, requireWrite: false) {
        case let .failure(error):
            return .failure(error)
        case let .success(value):
            finalChat = value
        }
        let finalValidated: (RayTelegramMessage, MessageId, Message)
        switch await self.validateReadableMessage(ref: request.message, chat: finalChat, requireOwn: false) {
        case let .failure(error):
            return .failure(error)
        case let .success(value):
            finalValidated = value
        }
        if Task.isCancelled {
            return .failure(.cancelled)
        }
        let update: PinnedMessageUpdate
        if request.pinned {
            update = .pin(id: finalValidated.1, silent: false, forThisPeerOnlyIfPossible: false)
        } else {
            update = .clear(id: finalValidated.1)
        }
        let event = await rgAwaitErrorSignal(
            self.context.engine.messages.requestUpdatePinnedMessage(peerId: finalChat.enginePeerID, update: update),
            map: { _ -> Bool? in return true }
        )
        let validAfterEffect = await self.isValid()
        switch event {
        case let .value(done):
            if done {
                if !validAfterEffect {
                    return .failure(.network("pin change was confirmed by Telegram, but runtime access changed before completion; do not retry automatically, review the chat in Telegram"))
                }
                return .success(())
            }
            return .failure(.failed("Telegram did not update the pinned message"))
        case .failed:
            return .failure(.failed("Telegram rejected or failed to update the pinned message"))
        case .completed:
            return .failure(.network("Telegram pin update result is unknown; do not retry automatically, check the chat"))
        }
    }

    public func setMuted(_ request: RayTelegramChatStateRequest) async -> Result<Void, RayTelegramError> {
        if let error = await self.authorizationError(requireMutation: true) {
            return .failure(error)
        }
        guard request.chat.accountID == self.accountID else {
            return .failure(.forbidden("chat reference belongs to another account"))
        }
        if let threadID = request.chat.threadID, threadID <= 0 {
            return .failure(.failed("invalid thread id"))
        }
        let chat: RGRayActorChat
        switch await self.validateChat(peerID: request.chat.peerID, threadID: request.chat.threadID, requireWrite: false) {
        case let .failure(error):
            return .failure(error)
        case let .success(value):
            chat = value
        }
        if request.chat.threadID != nil && !chat.resolved.info.isForum {
            return .failure(.unsupported("muting a topic requires a forum chat"))
        }
        if let threadID = chat.resolved.threadID {
            let checkPeerID = chat.enginePeerID
            let topicEvent = await rgAwaitNoErrorSignal(self.context.account.postbox.transaction { transaction -> Bool in
                guard let info = transaction.getMessageHistoryThreadInfo(peerId: checkPeerID, threadId: threadID),
                      info.data.get(MessageHistoryThreadData.self) != nil else {
                    return false
                }
                return true
            })
            switch topicEvent {
            case let .value(value):
                guard value else {
                    return .failure(.notFound)
                }
            case .completed:
                return .failure(.failed("forum topic verification returned no result"))
            }
        }
        // Revalidate the chat, topic type and runtime admission after the topic lookup, then hand
        // the notification change to Telegram without any further awaits in between.
        let finalChat: RGRayActorChat
        switch await self.validateChat(peerID: request.chat.peerID, threadID: request.chat.threadID, requireWrite: false) {
        case let .failure(error):
            return .failure(error)
        case let .success(value):
            finalChat = value
        }
        if request.chat.threadID != nil && !finalChat.resolved.info.isForum {
            return .failure(.unsupported("muting a topic requires a forum chat"))
        }
        if Task.isCancelled {
            return .failure(.cancelled)
        }
        let interval: Int32 = request.value ? Int32.max : 0
        let event = await rgAwaitNoErrorSignal(self.context.engine.peers.updatePeerMuteSetting(
            peerId: finalChat.enginePeerID,
            threadId: finalChat.resolved.threadID,
            muteInterval: interval
        ))
        let validAfterEffect = await self.isValid()
        switch event {
        case .value, .completed:
            if !validAfterEffect {
                return .failure(.network("notification change may have been applied locally and queued for Telegram, but runtime access changed before confirmation; do not retry automatically, check the chat"))
            }
            return .success(())
        }
    }
}
