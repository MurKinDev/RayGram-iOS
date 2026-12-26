import Foundation
import UIKit
import AccountContext
import ChatListUI
import Display
import Postbox
import TelegramCore
import TelegramPresentationData
import SwiftSignalKit
import RGCore
import RGFeaturesShared
import RayContracts
import RayCore
import RayProviders
import RayStorage
import RayContext
import RayMemory
import RayPeople
import RaySkills
import RaySubagents
import RayWeb
import RGRayReads
import RGRayActions

// MARK: - Public scope types

/// Identifies the source chat/topic. A new invocation does not resume a previous question.
public struct RGRayChatScope: Equatable, Sendable {
    public let accountID: RayAccountID
    public let peerID: Int64
    public let threadID: Int64?
    public let selectedMessages: [RayTelegramMessageRef]

    public init(accountID: RayAccountID, peerID: Int64, threadID: Int64?, selectedMessages: [RayTelegramMessageRef] = []) {
        self.accountID = accountID
        self.peerID = peerID
        self.threadID = threadID
        self.selectedMessages = selectedMessages
    }
}

public enum RGRayPanelScope: Equatable, Sendable {
    case chat(RGRayChatScope)
    case global

    public var chatScope: RGRayChatScope? {
        if case let .chat(scope) = self {
            return scope
        }
        return nil
    }
}

public struct RGRayConsentOffer: Equatable, Sendable {
    public let profileID: RayProfileID
    public let baseURL: String
    public let normalizedAddress: String
    public let model: String

    public init(profileID: RayProfileID, baseURL: String, normalizedAddress: String, model: String) {
        self.profileID = profileID
        self.baseURL = baseURL
        self.normalizedAddress = normalizedAddress
        self.model = model
    }
}

// MARK: - Session manager

/// A scope constrains access. It does not identify a conversation: every quick invocation
/// starts blank. Only an explicit resume or the chat-list row reattaches to an existing run.
@MainActor
public final class RGRayChatSessionManager {
    public static let shared = RGRayChatSessionManager()
    private var recent: [RGRayChatConversation] = []
    private var primary: [RGAccountID: RGRayChatConversation] = [:]
    private var invalidationToken: UUID?

    private init() {
        self.invalidationToken = RGRayRuntime.shared.addInvalidationObserver { [weak self] key in
            if Thread.isMainThread {
                MainActor.assumeIsolated { self?.handleInvalidation(accountKey: key) }
            } else {
                Task { @MainActor [weak self] in self?.handleInvalidation(accountKey: key) }
            }
        }
    }

    public func conversation(scope: RGRayPanelScope, accountID: RGAccountID) -> RGRayChatConversation {
        if case .global = scope, let current = primary[accountID], current.canDisplay {
            return current
        }
        let result = fresh(scope: scope, accountID: accountID)
        if case .global = scope {
            result.shouldRestore = true
            promote(result)
        }
        return result
    }

    func fresh(scope: RGRayPanelScope, accountID: RGAccountID) -> RGRayChatConversation {
        let item = RGRayChatConversation(key: Self.key(scope: scope, accountID: accountID), accountID: accountID, rayAccountID: RayAccountID(accountID.stringValue), scope: scope)
        recent.insert(item, at: 0)
        if recent.count > 20 {
            recent = recent.enumerated().compactMap { index, item in
                if index < 20 || item.hasActiveWork || self.primary[item.accountID] === item || item.hasObservers { return item }
                if item.memoryAccess != nil { item.invalidate() }
                return nil
            }
        }
        return item
    }

    func freshMemory(accountID: RGAccountID, access: RayMemoryAccess) -> RGRayChatConversation {
        let item = self.fresh(scope: .global, accountID: accountID)
        item.memoryAccess = access
        return item
    }

    /// Never invalidate an unrelated chat or its live approval when a fact is edited.
    func forgetMemoryDialogs(_ domain: RayMemoryDomain) {
        let items = self.recent.filter { $0.memoryAccess?.domain == domain }
        for item in items {
            item.invalidate()
            if self.primary[item.accountID] === item {
                self.primary.removeValue(forKey: item.accountID)
            }
        }
        self.recent.removeAll { $0.memoryAccess?.domain == domain }
    }

    func promote(_ item: RGRayChatConversation) {
        if !recent.contains(where: { $0 === item }) { recent.insert(item, at: 0) }
        primary[item.accountID] = item
    }

    func history(account: RGAccountID) -> [RGRayChatConversation] {
        recent.filter { $0.accountID == account && $0.canDisplay && ($0.state.userText != nil || !$0.transcript.isEmpty) }
    }

    public func existingConversation(scope: RGRayPanelScope, accountID: RGAccountID) -> RGRayChatConversation? {
        history(account: accountID).first { $0.key == Self.key(scope: scope, accountID: accountID) }
    }

    private func handleInvalidation(accountKey: String) {
        let affected = recent.filter { accountKey.isEmpty || $0.accountID.stringValue == accountKey }
        for item in affected {
            item.invalidate()
            primary.removeValue(forKey: item.accountID)
        }
        recent.removeAll { accountKey.isEmpty || $0.accountID.stringValue == accountKey }
    }

    func track(_ item: RGRayChatConversation) {
        if !recent.contains(where: { $0 === item }) { recent.insert(item, at: 0) }
        if case .global = item.scope { promote(item) }
    }

    fileprivate static func key(scope: RGRayPanelScope, accountID: RGAccountID) -> String {
        RGRaySessionDomain.scopeKey(account: accountID.stringValue, peer: scope.chatScope?.peerID, thread: scope.chatScope?.threadID)
    }
}

// MARK: - Conversation

/// Owns the runner, producer and state of one chat/topic while the turn is alive, including while
/// the panel is closed. All mutations happen on the main actor; model work runs in the runner and
/// its stream is consumed by a task registered with `RGRayRuntime`.
@MainActor
public final class RGRayChatConversation {
    public let accountID: RGAccountID
    public let rayAccountID: RayAccountID
    public let key: String

    public private(set) var state: RGRayTurnState
    public private(set) var verifiedChatTitle: String?

    private(set) var scope: RGRayPanelScope
    fileprivate(set) var memoryAccess: RayMemoryAccess?
    private(set) var sentFacts: [RayMemoryItem] = []
    private(set) var memoryUnavailable = false
    private(set) var memoryUnconfirmed = false
    fileprivate var shouldRestore = false
    private(set) var transcript: [(owner: Bool, text: String)] = []
    var questionDraft = ""
    private(set) var skillSuggestion: RaySkillRecipe?
    private var skillPatterns: [RaySkillRecipe: Int] = [:]
    func dismissSkillSuggestion() {
        self.skillSuggestion = nil
        self.notify()
    }
    private(set) var selectedPersonOnly = false

    func restrictToSelectedPerson() {
        guard scope.chatScope != nil, activeSession == nil, !hasActiveWork else { return }
        selectedPersonOnly = true
    }
    let openedAt = Date()
    var storedID: RaySessionID? { activeSession?.id }
    var canDisplay: Bool {
        guard !invalidated, RGRaySettings.isEnabled.value(for: accountID), RGRayRuntime.shared.generation(accountID: accountID) >= 0 else { return false }
        if let chat = scope.chatScope {
            return !Self.isProtectedOrInvalid(accountID: accountID, peerID: chat.peerID)
        }
        return true
    }

    /// Legacy panel IDs carry no reliable peer/topic provenance. Only bind sessions
    /// made by this UI, for this exact scope and effective Telegram permissions.
    private func sessionPrefix(profile: RayProfile, telegram: Bool) -> String {
        let settings = RGRaySettings.accessSettings(for: accountID)
        let rights = telegram ? settings.fingerprint(profileID: profile.id, baseURL: profile.baseURL) : "personal"
        let suffix = selectedPersonOnly ? "|selected-person" : ""
        return RGRaySessionDomain.scopedPrefix(digest: RayDigest.sha256(key + "|" + rights + suffix))
    }

    private func diskScope(context: AccountContext) async -> (RaySessionScope, String, Bool)? {
        guard memoryAccess == nil, canDisplay, context.account.id.rg == accountID, RGRaySettings.keepHistory.value(for: accountID),
              let profile = try? await RGRayRuntime.shared.activeProfile(accountID: accountID, basePath: context.account.basePath),
              let url = try? RayAPIURL.normalizeBaseURL(profile.baseURL).get() else { return nil }
        let policy = RGRaySettings.accessSettings(for: accountID).policy(profileID: profile.id, baseURL: profile.baseURL, currentPeerID: self.scope.chatScope?.peerID)
        let telegram: Bool
        if scope.chatScope != nil {
            await verifyScope(context: context)
            guard verifiedChatTitle != nil, policy.allowCurrentChat, policy.allowContextTransfer else { return nil }
            telegram = true
        } else {
            telegram = policy.allowContextTransfer && policy.allowSearchOutsideCurrentChat
        }
        guard !telegram || policy.allowStorage, canDisplay, !Task.isCancelled,
              RGRaySettings.activeProfile.value(for: accountID) == profile.id.rawValue else { return nil }
        return (RaySessionScope(profile: profile, baseURL: url), sessionPrefix(profile: profile, telegram: telegram), telegram)
    }

    func storedDialogs(context: AccountContext) async -> [RaySession] {
        guard let (binding, prefix, _) = await diskScope(context: context),
              let storage = try? await RGRayRuntime.shared.storage(accountID: accountID, basePath: context.account.basePath),
              let sessions = try? await storage.listSessions(profileID: binding.profileID, baseURL: binding.baseURL),
              canDisplay else { return [] }
        return sessions.filter { $0.id.rawValue.hasPrefix(prefix) && $0.retention == .persistent && $0.messageCount > 0 }
    }

    func restoreIfNeeded(context: AccountContext, requested: RaySessionID? = nil) async {
        guard memoryAccess == nil, shouldRestore || requested != nil else { return }
        shouldRestore = false
        guard let revision = RGRayRuntime.shared.accessState(accountID: accountID)?.accessRevision,
              let (binding, prefix, telegram) = await diskScope(context: context),
              let storage = try? await RGRayRuntime.shared.storage(accountID: accountID, basePath: context.account.basePath),
              let sessions = try? await storage.listSessions(profileID: binding.profileID, baseURL: binding.baseURL),
              let session = sessions.first(where: { $0.id.rawValue.hasPrefix(prefix) && $0.retention == .persistent && $0.messageCount > 0 && (requested == nil || requested == $0.id) }),
              let messages = try? await storage.messages(in: session.id),
              self.canDisplay, !Task.isCancelled, self.state.status == .idle, self.activeSession == nil,
              RGRayRuntime.shared.accessState(accountID: accountID)?.accessRevision == revision,
              RGRaySettings.activeProfile.value(for: accountID) == binding.profileID.rawValue else { return }
        activeSession = ActiveSession(id: session.id, scope: binding, telegram: telegram, retention: .persistent, isPersistent: true, accessRevision: revision)
        sessionStore = storage
        for message in messages where !message.text.isEmpty && (message.role == .user || message.role == .assistant) {
            transcript.append((message.role == .user, message.text))
        }
        notify()
    }

    fileprivate var hasObservers: Bool { !self.observers.isEmpty }
    private var observers: [UUID: (RGRayTurnState) -> Void] = [:]

    private var runner: RayAgentRunner?
    private var producer: Task<Void, Never>?
    private var consumeTask: Task<Void, Never>?
    private(set) var isPluginRewrite = false

    /// Wait for finishTurn to release the account reservation before a repair.
    func waitForPluginTurn() async -> Bool {
        let version = self.runVersion
        await self.consumeTask?.value
        return version == self.runVersion && self.isPluginRewrite && self.canDisplay && !self.stopped
    }

    var pluginTurnIsCurrent: Bool {
        guard self.isPluginRewrite, self.canDisplay, !self.stopped, !self.hasActiveWork,
              self.state.status == .done, let token = self.validityToken else { return false }
        return RGRayRuntime.shared.isValidAccess(token)
    }

    func showPluginDiagnostic(_ diagnostic: String) {
        self.state.appendPluginDiagnostic(diagnostic)
        self.notify()
    }
    private var runVersion: Int = 0
    private var stopped: Bool = false
    private var invalidated: Bool = false
    private var validityToken: RGRayValidityToken?
    private var verifyVersion: Int = 0
    private var expiryTask: Task<Void, Never>?

    private struct ActiveSession {
        let id: RaySessionID
        let scope: RaySessionScope
        let telegram: Bool
        let retention: RayRetention
        let isPersistent: Bool
        let accessRevision: Int
    }
    private var activeSession: ActiveSession?
    private var sessionStore: (any RayConversationStore)?

    // Failure message codes; the panel maps them to localized strings. Never contain chat content.
    public enum FailureCode {
        public static let skill = "skillUnavailable"
        public static let disabled = "disabled"
        public static let noProfile = "noProfile"
        public static let noKey = "noKey"
        public static let invalidURL = "invalidURL"
        public static let accountUnavailable = "accountUnavailable"
    }

    init(key: String, accountID: RGAccountID, rayAccountID: RayAccountID, scope: RGRayPanelScope) {
        self.key = key
        self.accountID = accountID
        self.rayAccountID = rayAccountID
        self.scope = scope
        self.state = RGRayTurnState(accountID: rayAccountID)
    }

    // MARK: Observation

    public func addObserver(_ observer: @escaping (RGRayTurnState) -> Void) -> UUID {
        let token = UUID()
        self.observers[token] = observer
        observer(self.state)
        return token
    }

    public func removeObserver(_ token: UUID) {
        self.observers[token] = nil
    }

    private func accepts(_ scope: RGRayPanelScope) -> Bool {
        if let chat = scope.chatScope, chat.accountID != self.rayAccountID { return false }
        return self.key == RGRayChatSessionManager.key(scope: scope, accountID: self.accountID)
    }

    public func updateScope(_ scope: RGRayPanelScope) {
        guard self.scope != scope, self.accepts(scope) else { return }
        self.scope = scope
    }

    private func notify() {
        let snapshot = self.state
        for observer in Array(self.observers.values) {
            observer(snapshot)
        }
    }

    public var hasActiveWork: Bool {
        return self.state.turnActive || self.consumeTask != nil || self.producer != nil || self.state.hasPendingApproval
    }

    // MARK: Verification of the chat context (display only, never publishes protected data)

    /// Asks the reader for the minimal chat info and checks the app and model-level protection
    /// before the panel shows any chat title or scope note. The strict admission checks happen again
    /// in `performRun` for every turn.
    public func verifyScope(context: AccountContext) async {
        self.verifyVersion += 1
        let version = self.verifyVersion
        guard case let .chat(chatScope) = self.scope else {
            self.applyVerification(title: nil, note: nil, version: version)
            return
        }
        guard context.account.id.rg == self.accountID,
              RGRaySettings.isEnabled.value(for: self.accountID),
              chatScope.accountID == self.rayAccountID else {
            self.applyVerification(title: nil, note: .chatUnavailable, version: version)
            return
        }
        let settings = RGRaySettings.accessSettings(for: self.accountID)
        let profile = try? await RGRayRuntime.shared.activeProfile(accountID: self.accountID, basePath: context.account.basePath)
        guard self.verifyVersion == version else { return }
        let profileID = profile?.id ?? RayProfileID("")
        let baseURL = profile?.baseURL ?? ""
        let policy = settings.policy(profileID: profileID, baseURL: baseURL, currentPeerID: chatScope.peerID)
        guard policy.allowCurrentChat else {
            self.applyVerification(title: nil, note: .chatNotAllowed, version: version)
            return
        }
        guard policy.allowContextTransfer else {
            self.applyVerification(title: nil, note: .contextTransferDisabled, version: version)
            return
        }
        guard let runtimeState = RGRayRuntime.shared.accessState(accountID: self.accountID) else {
            self.applyVerification(title: nil, note: .chatUnavailable, version: version)
            return
        }
        guard !Self.isProtectedOrInvalid(accountID: self.accountID, peerID: chatScope.peerID) else {
            self.applyVerification(title: nil, note: .chatProtected, version: version)
            return
        }

        let refs = Self.selectedRefs(scope: chatScope, accountID: self.rayAccountID)
        let fingerprint = settings.fingerprint(profileID: profileID, baseURL: baseURL)
        let accountID = self.accountID
        let protectedPeerID = chatScope.peerID
        let isValid: RayValidityCheck = { @Sendable in
            guard RGRaySettings.isEnabled.value(for: accountID),
                  RGRayRuntime.shared.accessState(accountID: accountID) != nil,
                  RGRaySettings.accessSettings(for: accountID).fingerprint(profileID: profileID, baseURL: baseURL) == fingerprint else {
                return false
            }
            return !RGRayChatConversation.isProtectedOrInvalid(accountID: accountID, peerID: protectedPeerID)
        }
        let minimalInfo = RayTelegramChatInfo(
            peerID: chatScope.peerID,
            type: Self.clientChatType(for: chatScope.peerID),
            title: "",
            protection: RayTelegramChatProtection(isSecretChat: Self.isSecretPeer(chatScope.peerID)),
            isCurrent: true
        )
        let initial = RayClientContextSnapshot(
            accountID: self.rayAccountID,
            capabilityGeneration: runtimeState.capabilityGeneration,
            currentChat: minimalInfo,
            currentThreadID: chatScope.threadID,
            selectedMessages: refs,
            draftDigest: nil,
            capturedAt: Date(),
            accessRevision: runtimeState.accessRevision
        )
        let reader = RGRayReader(context: context, snapshot: initial, policy: policy, isValid: isValid)
        let chatRef = RayTelegramChatRef(accountID: self.rayAccountID, peerID: chatScope.peerID, threadID: chatScope.threadID)

        let infoResult = await reader.chatInfo(chatRef)
        try? Task.checkCancellation()
        guard !Task.isCancelled, self.verifyVersion == version else { return }
        let stillValid = await isValid()
        guard self.verifyVersion == version else { return }
        guard stillValid else {
            self.applyVerification(title: nil, note: .chatUnavailable, version: version)
            return
        }
        guard !Self.isProtectedOrInvalid(accountID: accountID, peerID: chatScope.peerID) else {
            self.applyVerification(title: nil, note: .chatProtected, version: version)
            return
        }

        switch infoResult {
        case let .success(info):
            let protection = await reader.protection(of: chatRef)
            guard !Task.isCancelled, self.verifyVersion == version else { return }
            let validAfterProtection = await isValid()
            guard self.verifyVersion == version else { return }
            guard validAfterProtection else {
                self.applyVerification(title: nil, note: .chatUnavailable, version: version)
                return
            }
            guard info.peerID == chatScope.peerID else {
                self.applyVerification(title: nil, note: .chatUnavailable, version: version)
                return
            }
            if protection.isRestrictedForRay || info.protection.isRestrictedForRay || info.type == .secretChat {
                self.applyVerification(title: nil, note: .chatProtected, version: version)
                return
            }
            guard info.canReadHistory else {
                self.applyVerification(title: nil, note: .chatNotAllowed, version: version)
                return
            }
            guard !Self.isProtectedOrInvalid(accountID: accountID, peerID: chatScope.peerID) else {
                self.applyVerification(title: nil, note: .chatProtected, version: version)
                return
            }
            self.applyVerification(title: info.title, note: nil, version: version)
        case let .failure(error):
            self.applyVerification(title: nil, note: Self.scopeNote(for: error), version: version)
        }
    }

    private func applyVerification(title: String?, note: RGRayScopeNote?, version: Int) {
        guard self.verifyVersion == version else { return }
        if note != nil && (self.state.status != .idle || !self.transcript.isEmpty) && !self.state.status.isInvalidated {
            // The chat got protected or lost its grant while an earlier answer was still in memory:
            // clear the sensitive text and the cards instead of only showing a note.
            self.invalidate()
            return
        }
        self.verifiedChatTitle = title
        self.state.setScopeNote(note)
        self.notify()
    }

    // MARK: Consent

    /// The offer shown by the panel and the settings screen only when the owner granted local
    /// reading but there is no valid explicit consent for the selected profile and address.
    public static func loadConsentOffer(context: AccountContext) async -> RGRayConsentOffer? {
        let accountID = context.account.id.rg
        guard RGRaySettings.isEnabled.value(for: accountID) else { return nil }
        let settings = RGRaySettings.accessSettings(for: accountID)
        guard settings.allowCurrentChat || settings.allowSearchOutsideCurrentChat else { return nil }
        guard let profile = try? await RGRayRuntime.shared.activeProfile(accountID: accountID, basePath: context.account.basePath) else {
            return nil
        }
        let model = profile.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty, case .success = RayAPIURL.normalizeBaseURL(profile.baseURL) else {
            return nil
        }
        let key = settings.consentKey(profileID: profile.id, baseURL: profile.baseURL)
        if settings.allowContextTransfer && settings.hasConsent(for: key) {
            return nil
        }
        return RGRayConsentOffer(
            profileID: profile.id,
            baseURL: profile.baseURL,
            normalizedAddress: RGRayAccessSettings.normalizeAddress(profile.baseURL),
            model: model
        )
    }

    public func grantTransferConsent(_ offer: RGRayConsentOffer) {
        guard RGRaySettings.isEnabled.value(for: self.accountID) else { return }
        RGRaySettings.grantTransferConsent(profileID: offer.profileID, baseURL: offer.baseURL, for: self.accountID)
        RGRayRuntime.shared.invalidateAccess(accountID: self.accountID)
    }

    // MARK: Sending

    /// Starts a turn. Returns false for a repeated tap, an empty prompt or a state with a pending
    /// approval. Everything before the first await is synchronous on the main actor, so two taps
    /// cannot enqueue the same turn twice.
    @discardableResult
    public func send(text: String, scope: RGRayPanelScope, context: AccountContext, allowArchive: Bool = false) -> Bool {
        self.send(text: text, scope: scope, context: context, allowArchive: allowArchive, mediaApproval: nil)
    }

    func send(text: String, scope: RGRayPanelScope, context: AccountContext, allowArchive: Bool, mediaApproval: RGRayValidityToken?, pluginInstructions: String? = nil) -> Bool {
        let prompt = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, self.accepts(scope), !RGRayRuntime.shared.isBusy(accountID: self.accountID) else { return false }
        guard self.memoryAccess == nil || (self.canDisplay && scope.chatScope == nil && !self.state.status.isInvalidated) else { return false }
        RGRayPulse.shared.cancel()
        self.updateScope(scope)
        if self.invalidated || self.state.status.isInvalidated {
            guard !self.hasActiveWork else { return false }
            self.resetForReopen()
        }
        let previousState = self.state
        guard self.state.beginSend(prompt) else {
            return false
        }
        self.isPluginRewrite = pluginInstructions != nil
        self.sentFacts = []
        self.skillSuggestion = nil
        self.memoryUnavailable = false
        self.memoryUnconfirmed = false
        RGRayChatSessionManager.shared.track(self)
        if let question = previousState.userText {
            transcript.append((true, question))
            if !previousState.displayText.isEmpty { transcript.append((false, previousState.displayText)) }
        }
        self.questionDraft = ""
        self.invalidated = false
        self.stopped = false
        self.runVersion += 1
        self.verifyVersion += 1
        self.expiryTask?.cancel()
        self.expiryTask = nil
        let version = self.runVersion
        self.notify()

        guard context.account.id.rg == self.accountID else {
            self.state.applyFailure(RayFailure(reason: .configuration, message: FailureCode.accountUnavailable))
            self.notify()
            return true
        }
        guard let reservation = RGRayRuntime.shared.beginTurn(accountID: self.accountID) else {
            self.state.applyFailure(RayFailure(reason: .configuration, message: FailureCode.accountUnavailable))
            self.notify()
            return true
        }
        let accountID = self.accountID
        let turnToken = reservation.token
        let previous = reservation.previous
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await previous?.value
            defer {
                RGRayRuntime.shared.finishTurn(accountID: accountID, generation: turnToken)
            }
            do {
                try await self.performRun(runVersion: version, turnToken: turnToken, scope: scope, text: prompt, context: context, allowArchive: allowArchive, mediaApproval: mediaApproval, pluginInstructions: pluginInstructions)
            } catch is CancellationError {
                if self.runVersion == version && !self.invalidated {
                    if RGRayRuntime.shared.accessState(accountID: accountID) == nil {
                        // The account is no longer active (switch or logout): never keep its data.
                        self.invalidate()
                    } else if self.state.turnActive && !self.stopped {
                        self.state.markCancelled()
                        self.notify()
                    }
                }
            } catch let failure as RayFailure {
                if self.runVersion == version && !self.invalidated && !self.stopped {
                    self.state.applyFailure(failure)
                    self.notify()
                }
            } catch let failure as RayStorageFailure {
                if self.runVersion == version && !self.invalidated && !self.stopped {
                    self.state.applyFailure(RayFailure(reason: .storage, message: failure.localizedDescription))
                    self.notify()
                }
            } catch let failure as RayProviderFailure {
                if self.runVersion == version && !self.invalidated && !self.stopped {
                    self.state.applyFailure(Self.rayFailure(for: failure))
                    self.notify()
                }
            } catch {
                if self.runVersion == version && !self.invalidated && !self.stopped {
                    self.state.applyFailure(RayFailure(reason: .invalidResponse, message: "invalidResponse"))
                    self.notify()
                }
            }
            if self.runVersion == version {
                self.producer = nil
                self.runner = nil
                self.consumeTask = nil
                if !self.invalidated && self.state.turnActive {
                    if self.stopped {
                        self.state.markCancelled()
                    } else {
                        self.state.applyFailure(RayFailure(reason: .interrupted, message: "interrupted"))
                    }
                    self.notify()
                }
            }
        }
        self.consumeTask = task
        RGRayRuntime.shared.registerActiveTurn(accountID: self.accountID, generation: turnToken, task: task)
        return true
    }

    private func resetForReopen() {
        self.skillPatterns.removeAll()
        self.skillSuggestion = nil
        guard !self.hasActiveWork else { return }
        self.invalidated = false
        self.stopped = false
        self.verifyVersion += 1
        self.expiryTask?.cancel()
        self.expiryTask = nil
        self.sourceSnapshot = nil
        self.sourcePolicy = nil
        self.validityToken = nil
        self.runner = nil
        self.producer = nil
        self.consumeTask = nil
        self.activeSession = nil
        self.sessionStore = nil
        self.verifiedChatTitle = nil
        self.state = RGRayTurnState(accountID: self.rayAccountID)
    }

    // MARK: Turn execution

    private func performRun(runVersion: Int, turnToken: Int, scope: RGRayPanelScope, text: String, context: AccountContext, allowArchive: Bool, mediaApproval: RGRayValidityToken?, pluginInstructions: String?) async throws {
        try self.checkLocalRun(runVersion)
        guard RGRaySettings.isEnabled.value(for: self.accountID) else {
            throw RayFailure(reason: .configuration, message: FailureCode.disabled)
        }
        guard context.account.id.rg == self.accountID else {
            throw RayFailure(reason: .configuration, message: FailureCode.accountUnavailable)
        }

        let profile: RayProfile
        do {
            var selected = try await RGRayRuntime.shared.ensureDefaultProfile(accountID: self.accountID, basePath: context.account.basePath)
            if let pluginInstructions {
                selected.systemPrompt = pluginInstructions
                selected.toolsMode = .disabled
            }
            profile = selected
        } catch let failure as RayStorageFailure {
            throw RayFailure(reason: .storage, message: failure.localizedDescription)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw RayFailure(reason: .configuration, message: FailureCode.noProfile)
        }
        try self.checkLocalRun(runVersion)
        guard RGRayRuntime.shared.isCurrent(accountID: self.accountID, generation: turnToken) else {
            throw CancellationError()
        }

        let model = profile.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else {
            throw RayFailure(reason: .configuration, message: FailureCode.noProfile)
        }
        guard let secret = RGRayRuntime.shared.secret(for: profile, accountID: self.accountID), !secret.isEmpty else {
            throw RayFailure(reason: .configuration, message: FailureCode.noKey)
        }
        guard case let .success(url) = RayAPIURL.normalizeBaseURL(profile.baseURL) else {
            throw RayFailure(reason: .configuration, message: FailureCode.invalidURL)
        }

        let accessSettings = RGRaySettings.accessSettings(for: self.accountID)
        guard let validityToken = RGRayRuntime.shared.validityToken(accountID: self.accountID, profile: profile, accessSettings: accessSettings),
              let runtimeState = RGRayRuntime.shared.accessState(accountID: self.accountID) else {
            self.handleValidityLoss(runVersion: runVersion)
            throw CancellationError()
        }
        if pluginInstructions != nil, let previous = self.validityToken, previous != validityToken {
            self.handleValidityLoss(runVersion: runVersion)
            throw CancellationError()
        }
        self.validityToken = validityToken
        let accountID = self.accountID
        let protectedPeerID = scope.chatScope?.peerID
        let isValid: RayValidityCheck = { @Sendable in
            guard RGRayRuntime.shared.isCurrent(accountID: accountID, generation: turnToken) else {
                return false
            }
            guard RGRayRuntime.shared.isValidAccess(validityToken) else {
                return false
            }
            if let protectedPeerID, RGRayChatConversation.isProtectedOrInvalid(accountID: accountID, peerID: protectedPeerID) {
                return false
            }
            return true
        }
        try await self.checkActive(runVersion: runVersion, turnToken: turnToken, isValid: isValid)

        let storage: RayStorage
        do {
            storage = try await RGRayRuntime.shared.storage(accountID: self.accountID, basePath: context.account.basePath)
        } catch let failure as RayStorageFailure {
            throw RayFailure(reason: .storage, message: failure.localizedDescription)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw RayFailure(reason: .storage, message: "storage")
        }
        try await self.checkActive(runVersion: runVersion, turnToken: turnToken, isValid: isValid)

        let memoryAccess = self.memoryAccess
        let command = RGRaySourceCommand.parse(text)
        if let command {
            guard memoryAccess == nil, allowArchive, !command.sharesFile || mediaApproval == validityToken else {
                throw RGRayMedia.unavailable
            }
        }
        let sessionScope = RaySessionScope(profile: profile, baseURL: url)
        var policy = accessSettings.policy(profileID: profile.id, baseURL: profile.baseURL, currentPeerID: self.scope.chatScope?.peerID)
        if pluginInstructions != nil {
            guard case .global = scope, memoryAccess == nil, !allowArchive else { throw CancellationError() }
            policy.allowContextTransfer = false
            policy.allowStorage = false
            policy.allowSearchOutsideCurrentChat = false
            policy.allowMutatingActions = false
            policy.allowedPeerIDs = []
        }
        if selectedPersonOnly {
            guard policy.allowCurrentChat, policy.allowContextTransfer, scope.chatScope != nil else { throw CancellationError() }
            policy.allowSearchOutsideCurrentChat = false
            policy.allowedPeerIDs = []
        }
        if let memoryAccess {
            guard case .global = scope, RGRaySettings.keepHistory.value(for: accountID),
                  memoryAccess.permits(profile, accountID: self.rayAccountID, normalizedURL: sessionScope.baseURL),
                  try await storage.memoryAccess(memoryAccess.domain) == memoryAccess else {
                self.invalidate()
                throw CancellationError()
            }
            try await self.checkActive(runVersion: runVersion, turnToken: turnToken, isValid: isValid)
            // Independent grant for owner facts. No Telegram snapshot or actions in this mode.
            policy = RGRayAccessSettings.memoryPolicy(from: policy)
        }
        if command != nil { policy.allowSearchOutsideCurrentChat = false; policy.allowMutatingActions = false }
        if memoryAccess == nil && policy.allowContextTransfer && policy.allowSearchOutsideCurrentChat {
            let index = await RGRayReader.chatIndex(context: context, excluding: accessSettings.excludedPeerIDs)
            try await self.checkActive(runVersion: runVersion, turnToken: turnToken, isValid: isValid)
            policy.allowedPeerIDs = Set(index.ordered).subtracting(accessSettings.excludedPeerIDs)
            policy.chatOrder = index.ordered
            policy.unreadOrder = index.unread
            policy.personalOrder = index.personal
        }
        var finalSnapshot: RayClientContextSnapshot? = nil
        var selection: [RayTelegramMessage] = []
        var scopeNote: RGRayScopeNote? = nil
        var chatTitle: String? = nil

        if let chatScope = scope.chatScope {
            if chatScope.accountID != self.rayAccountID {
                scopeNote = .chatUnavailable
            } else if !policy.allowCurrentChat {
                scopeNote = .chatNotAllowed
            } else if !policy.allowContextTransfer {
                scopeNote = .contextTransferDisabled
            } else if Self.isProtectedOrInvalid(accountID: self.accountID, peerID: chatScope.peerID) {
                scopeNote = .chatProtected
            } else {
                let refs = Self.selectedRefs(scope: chatScope, accountID: self.rayAccountID)
                let minimalInfo = RayTelegramChatInfo(
                    peerID: chatScope.peerID,
                    type: Self.clientChatType(for: chatScope.peerID),
                    title: "",
                    protection: RayTelegramChatProtection(isSecretChat: Self.isSecretPeer(chatScope.peerID)),
                    isCurrent: true
                )
                let initial = RayClientContextSnapshot(
                    accountID: self.rayAccountID,
                    capabilityGeneration: runtimeState.capabilityGeneration,
                    currentChat: minimalInfo,
                    currentThreadID: chatScope.threadID,
                    selectedMessages: refs,
                    draftDigest: nil,
                    capturedAt: Date(),
                    accessRevision: runtimeState.accessRevision
                )
                let reader = RGRayReader(context: context, snapshot: initial, policy: policy, isValid: isValid)
                let chatRef = RayTelegramChatRef(accountID: self.rayAccountID, peerID: chatScope.peerID, threadID: chatScope.threadID)
                let infoResult = await reader.chatInfo(chatRef)
                try await self.checkActive(runVersion: runVersion, turnToken: turnToken, isValid: isValid)
                if Self.isProtectedOrInvalid(accountID: self.accountID, peerID: chatScope.peerID) {
                    scopeNote = .chatProtected
                } else {
                    switch infoResult {
                    case let .success(info):
                        let protection = await reader.protection(of: chatRef)
                        try await self.checkActive(runVersion: runVersion, turnToken: turnToken, isValid: isValid)
                        if Self.isProtectedOrInvalid(accountID: self.accountID, peerID: chatScope.peerID) {
                            scopeNote = .chatProtected
                        } else if info.peerID != chatScope.peerID {
                            scopeNote = .chatUnavailable
                        } else if protection.isRestrictedForRay || info.protection.isRestrictedForRay || info.type == .secretChat {
                            scopeNote = .chatProtected
                        } else if !info.canReadHistory {
                            scopeNote = .chatNotAllowed
                        } else {
                            // Even the selected IDs enter the provider prompt. Validate individual
                            // messages before publishing them, not only the containing chat.
                            let reads = await reader.readMessages(refs)
                            selection = reads.compactMap(\.message)
                            try await self.checkActive(runVersion: runVersion, turnToken: turnToken, isValid: isValid)
                            let verifiedRefs = reads.compactMap { item -> RayTelegramMessageRef? in
                                guard item.status == "ok", let message = item.message,
                                      message.isReadable, !message.isPaid else { return nil }
                                return message.ref
                            }
                            guard verifiedRefs.count == refs.count, refs.count == chatScope.selectedMessages.count,
                                  zip(refs, verifiedRefs).allSatisfy({ pair in
                                      let (requested, actual) = pair
                                      return requested.accountID == actual.accountID && requested.peerID == actual.peerID
                                          && requested.namespace == actual.namespace && requested.messageID == actual.messageID
                                          && (requested.threadID == nil || requested.threadID == actual.threadID)
                                  }) else {
                                self.invalidate()
                                return
                            }
                            let combined = Self.combinedProtection(info.protection, protection)
                            let verifiedInfo = RayTelegramChatInfo(
                                peerID: info.peerID,
                                type: info.type,
                                title: info.title,
                                username: info.username,
                                isForum: info.isForum,
                                isMuted: info.isMuted,
                                isArchived: info.isArchived,
                                isPinned: info.isPinned,
                                participantsCount: info.participantsCount,
                                unreadCount: info.unreadCount,
                                canSendMessages: info.canSendMessages,
                                canReadHistory: info.canReadHistory,
                                protection: combined,
                                restrictions: info.restrictions,
                                isCurrent: true
                            )
                            finalSnapshot = RayClientContextSnapshot(
                                accountID: self.rayAccountID,
                                capabilityGeneration: runtimeState.capabilityGeneration,
                                currentChat: verifiedInfo,
                                currentThreadID: chatScope.threadID,
                                selectedMessages: verifiedRefs,
                                draftDigest: nil,
                                capturedAt: Date(),
                                accessRevision: runtimeState.accessRevision
                            )
                            chatTitle = info.title
                        }
                    case let .failure(error):
                        scopeNote = Self.scopeNote(for: error)
                    }
                }
            }
        }

        if scope.chatScope != nil && finalSnapshot == nil && (self.sourceSnapshot != nil || (policy.allowCurrentChat && policy.allowContextTransfer)) {
            // Never reuse a previous chat transcript after a failed protection check.
            self.applyVerification(title: nil, note: scopeNote ?? .chatUnavailable, version: self.verifyVersion)
            throw CancellationError()
        }
        if case .global = scope, policy.allowContextTransfer,
           policy.allowSearchOutsideCurrentChat {
            finalSnapshot = RayClientContextSnapshot(
                accountID: self.rayAccountID, capabilityGeneration: runtimeState.capabilityGeneration,
                currentChat: nil, currentThreadID: nil, selectedMessages: [], draftDigest: nil,
                capturedAt: Date(), accessRevision: runtimeState.accessRevision
            )
        }
        self.sourceSnapshot = finalSnapshot
        self.sourcePolicy = finalSnapshot == nil ? nil : policy
        self.chatTitle = chatTitle
        self.verifiedChatTitle = chatTitle
        self.state.setScopeNote(scopeNote)
        self.notify()

        // Build the tool set from verified capabilities only; never from model arguments.
        let webTools: [RayTool] = pluginInstructions == nil && RGRaySettings.allowWebSearch.value(for: self.accountID)
            ? RayWebTools.make(
                configuration: RGRayRuntime.shared.webConfiguration(accountID: self.accountID),
                transport: RGRayRuntime.shared.transportPolicy()
            )
            : []
        let builtins = pluginInstructions == nil ? RayBuiltinTools.all() + webTools : []
        var builtinNames = builtins.map { $0.definition.name }
        var tools: [RayTool] = builtins
        if allowArchive, memoryAccess == nil, RGRaySettings.keepHistory.value(for: self.accountID),
           policy.allowStorage, policy.allowContextTransfer {
            let archiveScope = RayArchiveScope(
                accountID: self.rayAccountID,
                profileID: profile.id,
                baseURL: sessionScope.baseURL,
                sessionPrefix: self.sessionPrefix(profile: profile, telegram: finalSnapshot != nil)
            )
            tools.append(RGRayArchiveSearchTool(storage: storage, scope: archiveScope, isValid: isValid))
            builtinNames.append(RGRayArchiveSearchTool.toolName)
        }
        var readToolNames: [String] = []
        var actionToolNames: [String] = []
        if let snapshot = finalSnapshot, RGRayAccessSettings.includeTelegramTools(policy: policy) {
            let reader = RGRayReader(context: context, snapshot: snapshot, policy: policy, folderPredicate: {
                chatListFilterPredicate(filter: $0, accountPeerId: $1)
            }, isValid: isValid)
            var readTools = RGRayReadTools.make(reader: reader)
            let actor = RGRayActor(context: context, snapshot: snapshot, policy: policy, reader: reader, isValid: isValid)
            let candidates = RGRayActionTools.make(actions: actor, reader: reader)
            readTools += candidates.filter { $0.definition.effectClass == .localRead && !$0.definition.requiresConfirmation }
            let actionTools = policy.allowMutatingActions ? candidates.filter { $0.definition.effectClass.isMutating || $0.definition.requiresConfirmation } : []
            readToolNames = readTools.map { $0.definition.name }
            actionToolNames = actionTools.map { $0.definition.name }
            tools.append(contentsOf: readTools)
            tools.append(contentsOf: actionTools)
        }
        let authorization = RGRayAccessSettings.authorization(
            policy: policy,
            builtinNames: builtinNames,
            readToolNames: readToolNames,
            actionToolNames: actionToolNames
        )
        var registry = RayToolRegistry(tools: tools)

        // Conversation retention: Telegram-derived content never goes to disk without allowStorage;
        // the ephemeral transcript lives in RAM while the account DB still holds the redacted journal.
        let retention = RGRayAccessSettings.retention(
            keepHistory: pluginInstructions == nil && RGRaySettings.keepHistory.value(for: self.accountID),
            allowStorage: policy.allowStorage,
            hasTelegramScope: finalSnapshot != nil
        )
        // Long-term facts are persistent. Keep all derivative text (including summaries)
        // in a dedicated RAM store, so ordinary history cannot resurrect a forgotten fact.
        let desiredPersistent = retention == .persistent && memoryAccess == nil
        let canLearn = command == nil && allowArchive && desiredPersistent && policy.allowStorage && policy.allowContextTransfer
        var skillsIndex: String?
        var selectedSkill: RaySkill?
        var skillSnapshot: RaySkillSnapshot?
        if RaySkillCatalog.teaching(text) != nil || (!canLearn && RaySkillCatalog.explicit(text)) {
            throw RayFailure(reason: .configuration, message: FailureCode.skill)
        }
        if canLearn {
            let domain = RayMemoryDomain(accountID: self.rayAccountID, profileID: profile.id, baseURL: sessionScope.baseURL)
            do {
                let saved = try await storage.skills(domain)
                let selected = try saved.catalog.resolve(text)
                let available = Set(registry.definitions(for: authorization, toolsMode: profile.toolsMode).map(\.name))
                    .intersection(policy.enabledTools.isEmpty ? Set(readToolNames) : policy.enabledTools)
                skillsIndex = try saved.catalog.wire(selected: selected, available: available,
                    current: finalSnapshot?.currentChat != nil, accountWide: policy.allowSearchOutsideCurrentChat && !policy.allowedPeerIDs.isEmpty)
                if let selected {
                    // The registry itself is narrowed: neither a model nor a saved
                    // instruction can opt into writes or additional capabilities.
                    let scoped: [RayTool] = tools.compactMap { tool in
                        guard selected.recipe.tools.contains(tool.definition.name), tool.definition.effectClass == .localRead else { return nil }
                        if selected.recipe.accountWide && tool.definition.name == "tg_history" { return nil }
                        return RGRaySkillTool(wrapped: tool, recipe: selected.recipe, folder: selected.folder)
                    }
                    registry = RayToolRegistry(tools: scoped)
                    selectedSkill = selected
                    skillSnapshot = saved
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw RayFailure(reason: .configuration, message: FailureCode.skill)
            }
        }
        let accessRevision = runtimeState.accessRevision

        var chosenID: RaySessionID?
        var chosenStore: (any RayConversationStore)?
        if let current = self.activeSession,
           current.telegram == (finalSnapshot != nil),
           current.retention == retention,
           current.scope == sessionScope,
           current.accessRevision == accessRevision,
           current.isPersistent == desiredPersistent {
            let candidateStore: any RayConversationStore
            if desiredPersistent {
                candidateStore = storage
            } else {
                candidateStore = self.sessionStore ?? RayMemoryConversationStore()
            }
            do {
                if try await candidateStore.session(id: current.id) != nil {
                    chosenID = current.id
                    chosenStore = candidateStore
                }
            } catch let failure as RayStorageFailure {
                throw RayFailure(reason: .storage, message: failure.localizedDescription)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw RayFailure(reason: .storage, message: "storage")
            }
        }
        try await self.checkActive(runVersion: runVersion, turnToken: turnToken, isValid: isValid)

        if chosenID == nil || chosenStore == nil {
            let newID = RGRaySessionDomain.newScopedID(prefix: memoryAccess?.sessionPrefix ?? self.sessionPrefix(profile: profile, telegram: finalSnapshot != nil))
            let newStore: any RayConversationStore
            if desiredPersistent {
                newStore = storage
            } else {
                newStore = RayMemoryConversationStore()
            }
            let title = chatTitle ?? RGAppStrings.Ray.Chat.title
            let session = RaySession(
                id: newID,
                title: title,
                createdAt: Date(),
                updatedAt: Date(),
                retention: retention,
                messageCount: 0,
                profileID: profile.id,
                baseURL: sessionScope.baseURL
            )
            do {
                try await newStore.createSession(session)
            } catch let failure as RayStorageFailure {
                throw RayFailure(reason: .storage, message: failure.localizedDescription)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw RayFailure(reason: .storage, message: "storage")
            }
            chosenID = newID
            chosenStore = newStore
        }
        try await self.checkActive(runVersion: runVersion, turnToken: turnToken, isValid: isValid)
        guard let sessionID = chosenID, let store = chosenStore else {
            throw RayFailure(reason: .configuration, message: FailureCode.accountUnavailable)
        }
        self.activeSession = ActiveSession(
            id: sessionID,
            scope: sessionScope,
            telegram: finalSnapshot != nil,
            retention: retention,
            isPersistent: desiredPersistent,
            accessRevision: accessRevision
        )
        self.sessionStore = store

        let provider: RayModelProvider
        do {
            provider = try RGRayRuntime.shared.makeProvider(profile: profile, secret: secret)
        } catch let failure as RayProviderFailure {
            throw Self.rayFailure(for: failure)
        } catch {
            throw RayFailure(reason: .configuration, message: "provider")
        }
        try await self.checkActive(runVersion: runVersion, turnToken: turnToken, isValid: isValid)

        let trusted = RayTrustedContext(
            accountID: self.rayAccountID,
            audience: .ownerPrivate,
            retention: retention,
            origin: .owner,
            authorization: authorization,
            baseURL: memoryAccess == nil ? profile.baseURL : sessionScope.baseURL,
            capabilityGeneration: finalSnapshot?.capabilityGeneration ?? runtimeState.capabilityGeneration,
            accessPolicy: policy
        )
        var memory: RayTurnMemory?
        var receipt: (@Sendable ([RayMemoryItem]) -> Void)?
        var unconfirmed: (@Sendable () -> Void)?
        var requestValidity = isValid
        var configuration = RayAgentRunner.Configuration(maxIterations: profile.maxIterations)
        if pluginInstructions != nil {
            configuration.emptyResponseRetries = 0
            configuration.maxIterations = 1
        }
        var sources: String?
        let mayReadSelection = policy.allowContextTransfer && policy.allowCurrentChat && finalSnapshot?.currentChat != nil
            && authorization.allows(tool: "tg_read_messages") && profile.toolsMode != .disabled
        if let command {
            guard policy.allowContextTransfer else { throw RGRayMedia.unavailable }
            registry = RayToolRegistry(tools: [])
            configuration.emptyResponseRetries = 0
            configuration.maxIterations = 1
            if command == .analyze {
                let parts = command.arguments(text).components(separatedBy: "\n---\n")
                let task = parts.first ?? ""
                let inputs: [RaySource]
                if scope.chatScope?.selectedMessages.isEmpty == false {
                    guard mayReadSelection, parts.count == 1, selection.count == scope.chatScope?.selectedMessages.count else {
                        throw RGRayMedia.unavailable
                    }
                    inputs = selection.map { RaySource(source: "[[tg:\($0.ref.modelReference)]]", text: $0.displayText) }
                } else {
                    inputs = parts.dropFirst().enumerated().map { RaySource(source: "#\($0.offset + 1)", text: $0.element) }
                }
                do {
                    let answers = try await RaySubagents().run(parent: sessionID, task: task, sources: inputs,
                        provider: provider, store: desiredPersistent ? storage : nil, valid: isValid)
                    sources = try RaySource.block(answers.sources)
                    configuration.branchUsage = answers.usage
                } catch is CancellationError {
                    throw CancellationError()
                } catch let error as RayProviderFailure {
                    throw error
                } catch {
                    throw RayFailure(reason: .configuration, message: "analysisUnavailable")
                }
            } else {
                guard mayReadSelection, let snapshot = finalSnapshot else { throw RGRayMedia.unavailable }
                let reader = RGRayReader(context: context, snapshot: snapshot, policy: policy, isValid: isValid)
                let input = try await RGRayMedia.load(snapshot.selectedMessages, reader: reader, command: command,
                    text: text, locale: Locale(identifier: Locale.preferredLanguages.first ?? Locale.current.identifier), model: profile.model)
                sources = try RaySource.block(input.excerpts)
                configuration.media = input.media
                let checks = input.checks
                requestValidity = { @Sendable in
                    guard await isValid() else { return false }
                    for check in checks {
                        guard await check() else { return false }
                    }
                    return await isValid()
                }
            }
        } else if selectedSkill == nil, mayReadSelection, (1...6).contains(selection.count) {
            // Reuse the already verified selection without another model round trip.
            let items = selection.map { message -> RaySource in
                let content = message.displayText
                return RaySource(source: "[[tg:\(message.ref.modelReference)]]",
                    text: String(content.prefix(1200)) + (content.count > 1200 ? " [truncated]" : ""))
            }
            sources = try RaySource.block(items)
        }
        if let skillSnapshot, let selectedSkill {
            guard selectedSkill.recipe.tools.isEmpty || profile.toolsMode == .enabled || provider.supportsTools else {
                throw RayFailure(reason: .configuration, message: FailureCode.skill)
            }
            requestValidity = { @Sendable in
                guard await isValid(), let current = try? await storage.skills(skillSnapshot.domain),
                      current.revision == skillSnapshot.revision else { return false }
                return await isValid()
            }
        }
        if let memoryAccess {
            let source = RayBoundMemory(store: storage, access: memoryAccess) { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, self.runVersion == runVersion, !self.invalidated else { return }
                    self.memoryUnavailable = true
                    self.notify()
                }
            }
            requestValidity = { @Sendable [weak self] in
                guard await isValid(), !Task.isCancelled,
                      let current = try? await storage.memoryAccess(memoryAccess.domain),
                      current == memoryAccess, let self else { return false }
                do {
                    try await self.checkLocalRun(runVersion)
                } catch {
                    return false
                }
                return await isValid()
            }
            memory = try await RayTurnMemory.load(access: memoryAccess, sessionID: sessionID,
                profile: profile, trusted: trusted, query: text, provider: source, isValid: requestValidity)
            unconfirmed = { @Sendable [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, self.runVersion == runVersion, !self.invalidated,
                          RGRayRuntime.shared.isValidAccess(validityToken) else { return }
                    self.memoryUnconfirmed = true
                    self.notify()
                }
            }
            receipt = { @Sendable [weak self] items in
                Task { @MainActor [weak self] in
                    guard let self, self.runVersion == runVersion, !self.invalidated,
                          RGRayRuntime.shared.isValidAccess(validityToken) else { return }
                    let previousCount = self.sentFacts.count
                    for item in items where !self.sentFacts.contains(where: { $0.id == item.id }) {
                        self.sentFacts.append(item)
                    }
                    if self.sentFacts.count != previousCount { self.notify() }
                }
            }
        }
        let journal: any RayEffectJournalStore
        let approvals: any RayApprovalStore
        if memoryAccess != nil || pluginInstructions != nil {
            let transient = RayPrivateJournal()
            journal = transient
            approvals = transient
        } else {
            journal = storage
            approvals = storage
        }
        let services = RayRunServices(
            context: RayContextEngine(memory: memory, skillsIndex: skillsIndex, sources: sources),
            snapshot: finalSnapshot,
            journal: journal,
            approvals: approvals,
            memoryUnconfirmed: unconfirmed,
            memorySent: receipt,
            isValid: requestValidity
        )
        let runner = RayAgentRunner(
            profile: profile,
            provider: provider,
            registry: registry,
            store: store,
            trusted: trusted,
            configuration: configuration,
            requiredScope: sessionScope,
            services: services
        )

        try await self.checkActive(runVersion: runVersion, turnToken: turnToken, isValid: isValid)
        guard self.runVersion == runVersion, !self.invalidated, !self.stopped, !Task.isCancelled else {
            throw CancellationError()
        }
        if sources != nil, mayReadSelection {
            self.state.confirmSelection(selection.map(\.ref))
        }
        self.runner = runner
        let operationID = RayUUIDGenerator().operationID()
        let started = runner.startRun(sessionID: sessionID, userText: text, operationID: operationID)
        let events = started.events
        let producer = started.producer
        self.producer = producer

        var sawFinished = false
        var pattern: RaySkillRecipe?
        do {
            for try await event in events {
                if self.runVersion != runVersion || self.invalidated || self.stopped {
                    break
                }
                try self.checkLocalRun(runVersion)
                let valid = await isValid()
                if self.stopped || self.invalidated || self.runVersion != runVersion || Task.isCancelled {
                    if self.stopped {
                        break
                    }
                    throw CancellationError()
                }
                guard valid else {
                    self.handleValidityLoss(runVersion: runVersion)
                    throw CancellationError()
                }
                if canLearn, selectedSkill == nil, case let .toolStarted(call) = event, pattern == nil {
                    switch call.name {
                    case "tg_unread" where scope.chatScope == nil: pattern = .unread
                    case "tg_history" where scope.chatScope != nil: pattern = .summary
                    case "tg_search":
                        switch call.arguments.objectValue?["mode"]?.stringValue {
                        case "activity": pattern = .period
                        case "pending": pattern = .pending
                        default: if scope.chatScope != nil { pattern = .agreements }
                        }
                    default: break
                    }
                }
                if case let .finished(result) = event {
                    sawFinished = true
                    if let pattern, result.outcome == .done {
                        let count = self.skillPatterns[pattern, default: 0]
                        if count >= 0 {
                            let suggest = count > 0 || result.iterations >= 10
                            self.skillPatterns[pattern] = suggest ? -1 : count + 1
                            if suggest { self.skillSuggestion = pattern }
                        }
                    }
                }
                self.state.apply(event)
                self.scheduleExpiry()
                self.notify()
            }
        } catch is CancellationError {
            producer.cancel()
            await producer.value
            throw CancellationError()
        } catch let failure as RayFailure {
            producer.cancel()
            await producer.value
            throw failure
        } catch {
            producer.cancel()
            await producer.value
            throw RayFailure(reason: .invalidResponse, message: "invalidResponse")
        }
        if self.stopped {
            producer.cancel()
        }
        await producer.value
        if self.runVersion == runVersion {
            self.producer = nil
            self.runner = nil
        }
        if !sawFinished && self.runVersion == runVersion && !self.invalidated && !self.stopped && !Task.isCancelled {
            self.state.applyFailure(RayFailure(reason: .interrupted, message: "interrupted"))
            self.notify()
        }
    }

    private func checkLocalRun(_ runVersion: Int) throws {
        try Task.checkCancellation()
        guard self.runVersion == runVersion, !self.invalidated, !self.stopped else {
            throw CancellationError()
        }
    }

    private func checkActive(runVersion: Int, turnToken: Int, isValid: @escaping RayValidityCheck) async throws {
        try self.checkLocalRun(runVersion)
        guard RGRayRuntime.shared.isCurrent(accountID: self.accountID, generation: turnToken) else {
            self.handleValidityLoss(runVersion: runVersion)
            throw CancellationError()
        }
        let valid = await isValid()
        guard valid, self.runVersion == runVersion, !self.invalidated, !self.stopped else {
            if !valid {
                self.handleValidityLoss(runVersion: runVersion)
            }
            throw CancellationError()
        }
    }

    private func handleValidityLoss(runVersion: Int) {
        guard self.runVersion == runVersion, !self.invalidated else { return }
        RGRayRuntime.shared.invalidateAccess(accountID: self.accountID)
        self.invalidate()
    }

    // MARK: Stop, invalidation, reopen

    /// Stops the active turn as a separate explicit action. Pending cards are cancelled; partial
    /// text stays visible.
    public func stop() {
        guard self.state.turnActive || self.state.hasPendingApproval || self.consumeTask != nil else { return }
        self.stopped = true
        self.state.markCancelled()
        self.producer?.cancel()
        self.consumeTask?.cancel()
        RGRayRuntime.shared.cancelActiveTurn(accountID: self.accountID)
        self.notify()
    }

    /// Account, profile, address, permission, protection or scope change: stop the turn, withdraw
    /// pending cards and clear sensitive in-memory content. No data or approval is restored later.
    public func invalidate() {
        self.skillSuggestion = nil
        self.skillPatterns.removeAll()
        let hadContent = self.state.status != .idle
            || self.state.turnActive
            || self.state.hasPendingApproval
            || !self.state.approvals.isEmpty
            || self.state.userText != nil
            || !self.state.streamingText.isEmpty
            || self.state.finalText != nil
            || !self.state.archivedAssistantTexts.isEmpty
            || !self.state.tools.isEmpty
            || !self.state.sources.isEmpty
            || !self.state.archiveSources.isEmpty
            || self.state.failure != nil
            || self.state.compaction != nil
            || self.state.usage != nil
            || self.state.result != nil
        self.runVersion += 1
        self.verifyVersion += 1
        self.expiryTask?.cancel()
        self.expiryTask = nil
        self.sentFacts = []
        self.memoryUnavailable = false
        self.memoryUnconfirmed = false
        self.transcript.removeAll()
        self.questionDraft = ""
        self.invalidated = true
        self.stopped = false
        let cards = self.state.pendingApprovals.map { $0.card }
        if let runner = self.runner {
            for card in cards {
                Task { @MainActor in
                    _ = try? await runner.respond(to: card, input: .decide(.withdraw))
                }
            }
        }
        self.producer?.cancel()
        self.consumeTask?.cancel()
        self.producer = nil
        self.consumeTask = nil
        self.runner = nil
        self.sourceSnapshot = nil
        self.sourcePolicy = nil
        self.validityToken = nil
        self.activeSession = nil
        self.sessionStore = nil
        self.verifiedChatTitle = nil
        if self.memoryAccess != nil || hadContent || self.state.status.isInvalidated {
            self.state.invalidate()
        } else {
            // A bare scope note or verified title is not sensitive content: return to a clean
            // idle state instead of showing the "access changed" banner after granting consent.
            self.state = RGRayTurnState(accountID: self.rayAccountID)
        }
        self.notify()
    }

    // MARK: Approvals

    /// Sends an explicit approve or deny once. The state locks the card synchronously before the
    /// first await, so a double tap cannot send two decisions. A stale or resolved card is ignored.
    public func respond(cardID: RayApprovalID, decision: RayApprovalDecisionKind) {
        guard decision == .approve || decision == .deny else { return }
        guard let runner = self.runner else { return }
        guard let card = self.state.beginDecision(cardID: cardID, kind: decision, at: Date()) else {
            if self.state.approval(cardID: cardID)?.isExpired == true {
                self.expireDueCards()
            }
            self.notify()
            return
        }
        self.notify()
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let outcome = try await runner.respond(to: card, input: .decide(decision))
                if self.stopped || self.invalidated || self.state.status.isInvalidated {
                    self.state.cancelDecision(cardID: cardID)
                } else {
                    self.state.finishDecision(cardID: cardID, originalVersion: card.version, outcome: outcome)
                }
            } catch {
                self.state.cancelDecision(cardID: cardID)
            }
            self.scheduleExpiry()
            self.notify()
        }
    }

    /// Sends an edited text. The runner keeps only the text change and produces a fresh preview via
    /// `.approvalRequired`; the old card is locked until that preview arrives and requires a new
    /// explicit confirmation.
    public func submitEdit(cardID: RayApprovalID, text: String) {
        guard let runner = self.runner else { return }
        guard let card = self.state.beginEdit(cardID: cardID, text: text, at: Date()) else {
            if self.state.approval(cardID: cardID)?.isExpired == true {
                self.expireDueCards()
            }
            self.notify()
            return
        }
        self.notify()
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let outcome = try await runner.respond(to: card, input: .editText(text))
                if self.stopped || self.invalidated || self.state.status.isInvalidated {
                    self.state.cancelDecision(cardID: cardID)
                } else {
                    self.state.finishDecision(cardID: cardID, originalVersion: card.version, outcome: outcome)
                }
            } catch {
                self.state.cancelDecision(cardID: cardID)
            }
            self.scheduleExpiry()
            self.notify()
        }
    }

    /// Sends one `.expire` decision for every card whose deadline passed. Cards locked by another
    /// decision or awaiting an edited preview are skipped until that decision resolves.
    public func expireDueCards(now: Date = Date()) {
        let cards = self.state.expiredCards(at: now)
        guard !cards.isEmpty else { return }
        self.notify()
        guard let runner = self.runner else {
            for card in cards {
                self.state.cancelDecision(cardID: card.id)
            }
            self.notify()
            return
        }
        for card in cards {
            Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    let outcome = try await runner.respond(to: card, input: .decide(.expire))
                    if self.stopped || self.invalidated || self.state.status.isInvalidated {
                        self.state.cancelDecision(cardID: card.id)
                    } else {
                        self.state.finishDecision(cardID: card.id, originalVersion: card.version, outcome: outcome)
                    }
                } catch {
                    self.state.cancelDecision(cardID: card.id)
                }
                self.scheduleExpiry()
                self.notify()
            }
        }
    }

    /// Cancels a local edit without sending a decision; the original card becomes actionable again.
    public func cancelEdit(cardID: RayApprovalID) {
        guard let approval = self.state.approval(cardID: cardID), approval.isEditing, approval.inFlightDecision == nil else {
            return
        }
        self.state.cancelDecision(cardID: cardID)
        self.notify()
    }

    /// Schedules the single `.expire` decision for the nearest pending deadline. Each wake-up
    /// re-checks the state, so a resolved or replaced card is never expired twice.
    private func scheduleExpiry() {
        self.expiryTask?.cancel()
        self.expiryTask = nil
        let deadlines = self.state.approvals
            .filter { $0.resolvedOutcome == nil && !$0.isExpired }
            .map { $0.card.deadline }
        guard let earliest = deadlines.min() else { return }
        let delay = max(0.0, earliest.timeIntervalSinceNow)
        let clamped = min(delay, 3600.0)
        self.expiryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0.0, clamped) * 1_000_000_000.0))
            guard !Task.isCancelled else { return }
            self?.expireDueCards()
            self?.scheduleExpiry()
        }
    }

    // MARK: Sources navigation

    /// Opens only a message confirmed by a successful tool result of this account after live
    /// rechecks. A plain-text or unconfirmed link is never opened.
    public func openLink(_ ref: RayTelegramMessageRef, context: AccountContext) {
        guard ref.accountID == self.rayAccountID, self.state.confirms(ref) else { return }
        guard context.account.id.rg == self.accountID else { return }
        guard let token = self.validityToken else { return }
        let accountID = self.accountID
        let rayAccountID = self.rayAccountID
        let stillValid: () -> Bool = {
            guard context.account.id.rg == accountID,
                  ref.accountID == rayAccountID,
                  RGRaySettings.isEnabled.value(for: accountID),
                  RGRayRuntime.shared.isValidAccess(token),
                  !RGRayChatConversation.isProtectedOrInvalid(accountID: accountID, peerID: ref.peerID) else {
                return false
            }
            return true
        }
        guard stillValid() else { return }
        guard let navigationController = context.sharedContext.mainWindow?.viewController as? NavigationController else { return }
        guard let snapshot = self.sourceSnapshot else { return }
        guard let policy = self.sourcePolicy else { return }
        let reader = RGRayReader(context: context, snapshot: snapshot, policy: policy, isValid: {
            RGRayRuntime.shared.isValidAccess(token)
        })
        Task { [weak self] in
            guard let item = await reader.readMessages([ref]).first,
                  item.status == "ok", let message = item.message, message.ref == ref,
                  message.isReadable, !message.isPaid, stillValid(),
                  self?.validityToken == token, self?.state.confirms(ref) == true else { return }
            RGRayLinkNavigator.open(ref: ref, context: context, navigationController: navigationController, validate: stillValid)
        }
    }

    /// Reopens the stored Ray dialog containing a confirmed archived message. The reference is
    /// accepted only when it was confirmed by an archive tool result, the session still matches the
    /// active account/profile/address and the current permitted session prefix, and the message
    /// sequence exists in that dialog. Returns nil without changing anything otherwise.
    func restoreDialog(for ref: RayArchiveReference, context: AccountContext) async -> RGRayChatConversation? {
        guard let token = self.validityToken, RGRayRuntime.shared.isValidAccess(token),
              self.state.confirmsArchive(ref), self.canDisplay, self.memoryAccess == nil, !self.invalidated,
              context.account.id.rg == self.accountID,
              RGRaySettings.isEnabled.value(for: self.accountID),
              RGRaySettings.keepHistory.value(for: self.accountID),
              RGRayRuntime.shared.accessState(accountID: self.accountID) != nil else {
            return nil
        }
        guard let (binding, prefix, _) = await diskScope(context: context),
              !prefix.isEmpty, ref.sessionID.rawValue.hasPrefix(prefix),
              let storage = try? await RGRayRuntime.shared.storage(accountID: self.accountID, basePath: context.account.basePath),
              RGRayRuntime.shared.accessState(accountID: self.accountID) != nil,
              RGRaySettings.activeProfile.value(for: self.accountID) == binding.profileID.rawValue else {
            return nil
        }
        let archive = RayArchiveScope(accountID: rayAccountID, profileID: binding.profileID, baseURL: binding.baseURL, sessionPrefix: prefix)
        guard (try? await storage.containsArchiveReference(ref, scope: archive)) == true else { return nil }
        guard self.state.confirmsArchive(ref), self.canDisplay, !self.invalidated,
              RGRayRuntime.shared.accessState(accountID: self.accountID) != nil,
              RGRaySettings.activeProfile.value(for: self.accountID) == binding.profileID.rawValue else {
            return nil
        }
        let item = RGRayChatSessionManager.shared.fresh(scope: self.scope, accountID: self.accountID)
        if selectedPersonOnly { item.restrictToSelectedPerson() }
        await item.restoreIfNeeded(context: context, requested: ref.sessionID)
        guard item.storedID == ref.sessionID, item.canDisplay,
              (try? await storage.containsArchiveReference(ref, scope: archive)) == true,
              self.validityToken == token, RGRayRuntime.shared.isValidAccess(token),
              self.state.confirmsArchive(ref), self.canDisplay else {
            item.invalidate()
            return nil
        }
        return item
    }

    func findPeople(_ query: String, context: AccountContext) async throws -> ([RayPersonCandidate], RGRayValidityToken) {
        guard case .global = scope, memoryAccess == nil, canDisplay, context.account.id.rg == accountID,
              RGRaySettings.keepHistory.value(for: accountID), !query.isEmpty, query.count <= 80,
              let profile = try await RGRayRuntime.shared.activeProfile(accountID: accountID, basePath: context.account.basePath),
              let state = RGRayRuntime.shared.accessState(accountID: accountID) else { throw RayPeopleError.denied }
        let settings = RGRaySettings.accessSettings(for: accountID)
        var policy = settings.policy(profileID: profile.id, baseURL: profile.baseURL)
        guard policy.allowSearchOutsideCurrentChat, policy.allowStorage, policy.allowCurrentChat, policy.allowContextTransfer,
              let token = RGRayRuntime.shared.validityToken(accountID: accountID, profile: profile, accessSettings: settings) else {
            throw RayPeopleError.denied
        }
        let index = await RGRayReader.chatIndex(context: context, excluding: settings.excludedPeerIDs)
        let peers = Array(index.ordered.lazy.filter {
            $0 != context.account.peerId.toInt64() && Self.peerId(fromLegacy: $0)?.namespace == Namespaces.Peer.CloudUser
        }.prefix(500))
        guard !peers.isEmpty else { return ([], token) }
        let snapshot = RayClientContextSnapshot(accountID: rayAccountID, capabilityGeneration: state.capabilityGeneration,
            currentChat: nil, currentThreadID: nil, selectedMessages: [], draftDigest: nil, capturedAt: Date(), accessRevision: state.accessRevision)
        let storage = try await RGRayRuntime.shared.storage(accountID: accountID, basePath: context.account.basePath)
        var matches: [RayPersonCandidate] = []
        for offset in stride(from: 0, to: peers.count, by: 50) {
            let batch = Array(peers.dropFirst(offset).prefix(50))
            policy.allowedPeerIDs = Set(batch)
            policy.chatOrder = batch
            let reader = RGRayReader(context: context, snapshot: snapshot, policy: policy, isValid: { RGRayRuntime.shared.isValidAccess(token) })
            guard !Task.isCancelled, RGRayRuntime.shared.isValidAccess(token),
                  case let .success(page) = await reader.listChats(limit: 50, offset: 0) else { throw RayPeopleError.denied }
            let chats = page.chats.filter { $0.type == .privateChat && $0.canReadHistory && !$0.protection.isRestrictedForRay }
            let ids = Set(chats.map(\.peerID)).intersection(policy.allowedPeerIDs)
            if !ids.isEmpty {
                let cards = try await storage.people(scope: RayPeopleScope(accountID: rayAccountID, allowedPeerIDs: ids), limit: 50)
                let aliases = Dictionary(uniqueKeysWithValues: cards.map { ($0.peerID, $0.aliases) })
                let people = chats.map { RayPerson(peerID: $0.peerID, displayName: $0.title, username: $0.username,
                                                   aliases: aliases[$0.peerID] ?? [], updatedAt: Date()) }
                matches += RayPersonResolver.resolve(query: query, people: people, allowedPeerIDs: ids)
            }
        }
        guard canDisplay, !Task.isCancelled, RGRayRuntime.shared.isValidAccess(token) else { throw RayPeopleError.denied }
        var seen = Set<Int64>()
        let ordered = matches.sorted {
            $0.score == $1.score ? $0.person.peerID < $1.person.peerID : $0.score > $1.score
        }.filter { seen.insert($0.person.peerID).inserted && !Self.isProtectedOrInvalid(accountID: accountID, peerID: $0.person.peerID) }
        return (Array(ordered.prefix(5)), token)
    }

    func peopleBinding(context: AccountContext) async throws -> RGRayPeopleBinding {
        let account = self.accountID
        guard let chat = self.scope.chatScope, chat.accountID == self.rayAccountID,
              chat.threadID == nil, chat.peerID != context.account.peerId.toInt64(),
              let (session, _, telegram) = await diskScope(context: context), telegram,
              let profile = try await RGRayRuntime.shared.activeProfile(accountID: account, basePath: context.account.basePath),
              session.profileID == profile.id, RayEndpoint.address(profile.baseURL) == session.baseURL,
              let state = RGRayRuntime.shared.accessState(accountID: account) else { throw RayPeopleError.denied }
        let settings = RGRaySettings.accessSettings(for: account)
        let policy = settings.policy(profileID: profile.id, baseURL: profile.baseURL, currentPeerID: chat.peerID)
        guard policy.allowCurrentChat, policy.allowStorage, policy.allowContextTransfer,
              RGRaySettings.keepHistory.value(for: account),
              let token = RGRayRuntime.shared.validityToken(accountID: account, profile: profile, accessSettings: settings) else {
            throw RayPeopleError.denied
        }
        let valid: @Sendable () -> Bool = {
            RGRayRuntime.shared.isValidAccess(token) && !RGRayChatConversation.isProtectedOrInvalid(accountID: account, peerID: chat.peerID)
        }
        let snapshot = RayClientContextSnapshot(accountID: chat.accountID, capabilityGeneration: state.capabilityGeneration,
            currentChat: RayTelegramChatInfo(peerID: chat.peerID, type: .privateChat, title: "", protection: RayTelegramChatProtection(), isCurrent: true),
            currentThreadID: nil, selectedMessages: Self.selectedRefs(scope: chat, accountID: chat.accountID),
            draftDigest: nil, capturedAt: Date(), accessRevision: state.accessRevision)
        let reader = RGRayReader(context: context, snapshot: snapshot, policy: policy, isValid: { valid() })
        let ref = RayTelegramChatRef(accountID: chat.accountID, peerID: chat.peerID, threadID: nil)
        guard case let .success(info) = await reader.chatInfo(ref), info.type == .privateChat,
              info.peerID == chat.peerID, info.canReadHistory, !info.protection.isRestrictedForRay,
              !(await reader.protection(of: ref)).isRestrictedForRay, valid() else { throw RayPeopleError.denied }
        let storage = try await RGRayRuntime.shared.storage(accountID: account, basePath: context.account.basePath)
        guard valid(), canDisplay, !Task.isCancelled else { throw RayPeopleError.denied }
        return RGRayPeopleBinding(store: storage, reader: reader, info: info, owner: context.account.peerId.toInt64(),
            scope: RayPeopleScope(accountID: chat.accountID, allowedPeerIDs: [chat.peerID]),
            selected: chat.selectedMessages.count == 1 ? snapshot.selectedMessages.first : nil, valid: valid)
    }

    // MARK: Helpers

    private var sourcePolicy: RayAccessPolicy?
    private var sourceSnapshot: RayClientContextSnapshot?
    private var chatTitle: String?

    private static func selectedRefs(scope: RGRayChatScope, accountID: RayAccountID) -> [RayTelegramMessageRef] {
        var seen = Set<RayTelegramMessageRef>()
        var result: [RayTelegramMessageRef] = []
        for ref in scope.selectedMessages {
            guard ref.accountID == accountID,
                  ref.peerID == scope.peerID,
                  ref.threadID == scope.threadID else {
                continue
            }
            if seen.insert(ref).inserted {
                result.append(ref)
            }
        }
        return result
    }

    nonisolated private static func peerId(fromLegacy value: Int64) -> PeerId? {
        let key = RGLegacyKeys.peerKey(fromLegacyInt64: value)
        guard RGLegacyKeys.legacyInt64(of: key) == value else {
            return nil
        }
        return PeerId(rgKey: key)
    }

    nonisolated private static func isSecretPeer(_ peerID: Int64) -> Bool {
        guard let peer = self.peerId(fromLegacy: peerID) else { return true }
        return peer.namespace == Namespaces.Peer.SecretChat
    }

    /// Fail closed: an unparseable peer id or a chat protected by the app is treated as protected.
    nonisolated private static func isProtectedOrInvalid(accountID: RGAccountID, peerID: Int64) -> Bool {
        guard let peer = self.peerId(fromLegacy: peerID) else { return true }
        if peer.namespace == Namespaces.Peer.SecretChat {
            return true
        }
        return RGRaySettings.excludedPeers.value(for: accountID).contains(peer.rgKey) || RGChatProtection.isProtected(account: accountID, peerId: peer)
    }

    private static func clientChatType(for peerID: Int64) -> RayTelegramChatType {
        guard let peer = self.peerId(fromLegacy: peerID) else { return .unknown }
        let namespace = peer.namespace
        if namespace == Namespaces.Peer.CloudUser {
            return .privateChat
        } else if namespace == Namespaces.Peer.CloudGroup {
            return .group
        } else if namespace == Namespaces.Peer.CloudChannel {
            return .channel
        } else if namespace == Namespaces.Peer.SecretChat {
            return .secretChat
        }
        return .unknown
    }

    private static func combinedProtection(_ lhs: RayTelegramChatProtection, _ rhs: RayTelegramChatProtection) -> RayTelegramChatProtection {
        return RayTelegramChatProtection(
            isSecretChat: lhs.isSecretChat || rhs.isSecretChat,
            isProtectedByApp: lhs.isProtectedByApp || rhs.isProtectedByApp,
            isPasscodeProtected: lhs.isPasscodeProtected || rhs.isPasscodeProtected,
            hasAutoDelete: lhs.hasAutoDelete || rhs.hasAutoDelete,
            disallowsCopying: lhs.disallowsCopying || rhs.disallowsCopying,
            isBlocked: lhs.isBlocked || rhs.isBlocked,
            isHidden: lhs.isHidden || rhs.isHidden,
            reason: lhs.reason ?? rhs.reason
        )
    }

    private static func scopeNote(for error: RayTelegramError) -> RGRayScopeNote {
        switch error {
        case .protected(_):
            return .chatProtected
        case .forbidden(_):
            return .chatNotAllowed
        case .cancelled:
            return .chatUnavailable
        case .notFound, .unavailable, .noSelection, .ambiguous(_), .unsupported(_), .network(_), .failed(_):
            return .chatUnavailable
        }
    }

    private static func rayFailure(for failure: RayProviderFailure) -> RayFailure {
        switch failure.kind {
        case .unauthorized, .forbidden:
            return RayFailure(reason: .unauthorized, message: "unauthorized")
        case .rateLimited(_):
            return RayFailure(reason: .rateLimited, message: "rateLimited")
        case .modelUnavailable:
            return RayFailure(reason: .modelUnavailable, message: "modelUnavailable")
        case .server(_):
            return RayFailure(reason: .provider, message: "provider")
        case .timeout:
            return RayFailure(reason: .timeout, message: "timeout")
        case .transport:
            return RayFailure(reason: .provider, message: "transport")
        case .invalidResponse, .incompleteToolArguments:
            return RayFailure(reason: .invalidResponse, message: "invalidResponse")
        case .proxyRequired:
            return RayFailure(reason: .configuration, message: "proxy")
        case .cancelled:
            return RayFailure(reason: .cancelled, message: "cancelled")
        case .unsupported:
            return RayFailure(reason: .configuration, message: "unsupported")
        }
    }
}

// MARK: - Verified link navigation

/// Navigation actually lives in TelegramUI's `SharedAccountContext` conformance, declared by
/// `AccountContext`, so no feature depends on TelegramUI itself.
@MainActor
enum RGRayLinkNavigator {
    static func open(ref: RayTelegramMessageRef, context: AccountContext, navigationController: NavigationController, validate: @escaping () -> Bool) {
        let key = RGLegacyKeys.peerKey(fromLegacyInt64: ref.peerID)
        guard RGLegacyKeys.legacyInt64(of: key) == ref.peerID, validate() else { return }
        let peerId = PeerId(rgKey: key)
        let messageId = MessageId(peerId: peerId, namespace: ref.namespace, id: ref.messageID)
        let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
            |> deliverOnMainQueue).start(next: { peer in
                // The access state or chat protection may have changed while the peer was fetched.
                guard let peer, validate() else { return }
                if let threadID = ref.threadID, peer._asPeer().isForum {
                    let _ = context.sharedContext.navigateToForumThread(
                        context: context,
                        peerId: peer.id,
                        threadId: threadID,
                        messageId: messageId,
                        navigationController: navigationController,
                        activateInput: nil,
                        scrollToEndIfExists: false,
                        keepStack: .always,
                        animated: true
                    ).start()
                } else {
                    context.sharedContext.navigateToChatController(NavigateToChatControllerParams(
                        navigationController: navigationController,
                        context: context,
                        chatLocation: .peer(peer),
                        subject: .message(
                            id: .id(messageId),
                            highlight: ChatControllerSubject.MessageHighlight(quote: nil),
                            timecode: nil,
                            setupReply: false
                        ),
                        keepStack: .always,
                        useExisting: true
                    ))
                }
            })
    }
}
