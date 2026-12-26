import Foundation
import AccountContext
import TelegramCore
import SwiftSignalKit
import RGCore
import RayContracts
import RayCore
import RayProviders
import RayStorage
import RayWeb

/// One runtime at a time. The runtime owns the per-account SQLCipher store and enforces the
/// account-switch rule: switching the primary account cancels the active turn, closes the old
/// database after the turn finalizes, and drops late events through the generation check.
public final class RGRayRuntime: @unchecked Sendable {
    public static let shared = RGRayRuntime()

    private let lock = NSLock()
    private var storages: [String: RayStorage] = [:]
    private var pendingOpens: [String: Task<RayStorage, Error>] = [:]
    private var basePaths: [String: String] = [:]
    private var memoryStores: [String: RayMemoryConversationStore] = [:]
    private var knownProfiles: [String: [RayProfile]] = [:]
    private var removedAccounts = Set<String>()
    private var activeAccount: String?
    private var activeTask: Task<Void, Never>?
    private var reservedGeneration: Int?
    private var generation: Int = 0
    private var capabilityGenerations: [String: Int] = [:]
    private var accessRevisions: [String: Int] = [:]
    private var invalidationObservers: [UUID: (String) -> Void] = [:]
    private var selectionDisposable: Disposable?
    private weak var observedSharedContext: SharedAccountContext?

    private init() {}

    // MARK: - Account selection

    /// Subscribes to the primary account, including a switch without a replacement root and logout
    /// to nil. Called once from the feature registration on the main thread.
    public func activate(context: AccountContext) {
        assert(Thread.isMainThread)
        if self.observedSharedContext === context.sharedContext {
            return
        }
        self.observedSharedContext = context.sharedContext
        self.selectionDisposable?.dispose()
        self.setActiveAccount(context.account.id.rg)
        self.selectionDisposable = (context.sharedContext.activeAccountContexts |> deliverOnMainQueue).start(next: { [weak self] selection in
            self?.setActiveAccount(selection.primary?.account.id.rg)
        })
    }

    private func setActiveAccount(_ accountID: RGAccountID?) {
        let previous: String?
        let task: Task<Void, Never>?
        let isSame: Bool
        var observers: [(String) -> Void] = []
        self.lock.lock()
        isSame = self.activeAccount == accountID?.stringValue
        previous = self.activeAccount
        task = self.activeTask
        if !isSame {
            self.memoryStores.removeAll()
            self.activeAccount = accountID?.stringValue
            self.generation += 1
            self.activeTask = nil
            if let key = accountID?.stringValue {
                self.capabilityGenerations[key, default: 0] += 1
                self.accessRevisions[key, default: 0] += 1
            }
            if let previous, previous != accountID?.stringValue {
                // The account we leave must never accept a token issued before the switch.
                self.capabilityGenerations[previous, default: 0] += 1
                self.accessRevisions[previous, default: 0] += 1
            }
            observers = Array(self.invalidationObservers.values)
        }
        self.lock.unlock()

        guard !isSame else { return }
        // An empty key means every account's in-memory scope is invalid (account switch/logout).
        for observer in observers {
            observer("")
        }
        task?.cancel()
        if let previous {
            Task { [weak self] in
                await task?.value
                self?.closeIfInactive(previous)
            }
        }
    }

    private func closeIfInactive(_ key: String) {
        let storage: RayStorage? = self.locked {
            guard self.activeAccount != key else { return nil }
            return self.storages.removeValue(forKey: key)
        }
        storage?.close()
    }

    public func generation(accountID: RGAccountID) -> Int {
        return self.locked {
            return self.activeAccount == accountID.stringValue ? self.generation : -1
        }
    }

    public func isCurrent(accountID: RGAccountID, generation: Int) -> Bool {
        return self.locked {
            return self.activeAccount == accountID.stringValue && self.generation == generation
        }
    }

    // MARK: - Access revision and invalidation (Alpha 0.2)

    /// Observers are called on the thread that invalidated the access; an empty key means every
    /// account in memory was invalidated (account switch or logout). Keep the callback cheap and
    /// hop to the main queue if it touches UI.
    public func addInvalidationObserver(_ observer: @escaping (String) -> Void) -> UUID {
        let token = UUID()
        self.locked {
            self.invalidationObservers[token] = observer
        }
        return token
    }

    public func removeInvalidationObserver(_ token: UUID) {
        self.locked {
            self.invalidationObservers[token] = nil
        }
    }

    /// Current capability generation and access revision of the active account. Nil when another
    /// account is active.
    public func accessState(accountID: RGAccountID) -> (capabilityGeneration: Int, accessRevision: Int)? {
        return self.locked {
            guard self.activeAccount == accountID.stringValue else {
                return nil
            }
            return (self.capabilityGenerations[accountID.stringValue] ?? 0, self.accessRevisions[accountID.stringValue] ?? 0)
        }
    }

    /// Invalidates every admission of one account: bumps the capability generation and access
    /// revision, cancels the active turn and clears the RAM conversations of this account. Does
    /// not touch saved profiles or the account's database. Observers learn about the change.
    public func invalidateAccess(accountID: RGAccountID) {
        let key = accountID.stringValue
        var task: Task<Void, Never>?
        var observers: [(String) -> Void] = []
        self.locked {
            self.capabilityGenerations[key, default: 0] += 1
            self.accessRevisions[key, default: 0] += 1
            if self.activeAccount == key {
                self.generation += 1
                task = self.activeTask
                self.activeTask = nil
            }
            let memoryKeys = self.memoryStores.keys.filter { $0.hasPrefix(key + "|") }
            for memoryKey in memoryKeys {
                self.memoryStores[memoryKey] = nil
            }
            observers = Array(self.invalidationObservers.values)
        }
        task?.cancel()
        for observer in observers {
            observer(key)
        }
    }

    /// A token capturing the live admission state of this profile. The closure given to the
    /// adapters, context engine and runner calls `isValidAccess(_:)` after each await.
    public func validityToken(accountID: RGAccountID, profile: RayProfile, accessSettings: RGRayAccessSettings) -> RGRayValidityToken? {
        return self.locked {
            guard self.activeAccount == accountID.stringValue, !self.removedAccounts.contains(accountID.stringValue) else {
                return nil
            }
            return RGRayValidityToken(
                accountID: accountID,
                capabilityGeneration: self.capabilityGenerations[accountID.stringValue] ?? 0,
                accessRevision: self.accessRevisions[accountID.stringValue] ?? 0,
                profileID: profile.id.rawValue,
                baseURL: profile.baseURL,
                model: profile.model,
                policyFingerprint: accessSettings.fingerprint(profileID: profile.id, baseURL: profile.baseURL),
                keepHistory: RGRaySettings.keepHistory.value(for: accountID)
            )
        }
    }

    /// Live check used by `RayValidityCheck`. It re-reads the settings and the runtime state on
    /// every call: account, capability, access revision, selected profile, address, model, enabled
    /// switch and every permission switch must still match.
    public func isValidAccess(_ token: RGRayValidityToken) -> Bool {
        guard RGRaySettings.isEnabled.value(for: token.accountID) else {
            return false
        }
        guard RGRaySettings.activeProfile.value(for: token.accountID) == token.profileID else {
            return false
        }
        guard RGRaySettings.keepHistory.value(for: token.accountID) == token.keepHistory else {
            return false
        }
        let liveSettings = RGRaySettings.accessSettings(for: token.accountID)
        guard liveSettings.fingerprint(profileID: RayProfileID(token.profileID), baseURL: token.baseURL) == token.policyFingerprint else {
            return false
        }
        return self.locked {
            guard self.activeAccount == token.accountID.stringValue,
                  !self.removedAccounts.contains(token.accountID.stringValue),
                  (self.capabilityGenerations[token.accountID.stringValue] ?? 0) == token.capabilityGeneration,
                  (self.accessRevisions[token.accountID.stringValue] ?? 0) == token.accessRevision else {
                return false
            }
            guard let profiles = self.knownProfiles[token.accountID.stringValue],
                  let profile = profiles.first(where: { $0.id.rawValue == token.profileID }),
                  profile.baseURL == token.baseURL,
                  profile.model == token.model else {
                return false
            }
            return true
        }
    }

    // MARK: - Turn ownership

    /// An explicitly cancelled task may still be finalizing its journal.
    public func isBusy(accountID: RGAccountID) -> Bool {
        self.locked { self.activeAccount == accountID.stringValue && (self.reservedGeneration == self.generation || self.activeTask?.isCancelled == false) }
    }

    public func beginTurn(accountID: RGAccountID) -> (token: Int, previous: Task<Void, Never>?)? {
        var task: Task<Void, Never>?
        let result: Int? = self.locked {
            guard self.activeAccount == accountID.stringValue, self.reservedGeneration != self.generation, self.activeTask?.isCancelled != false else {
                return nil
            }
            task = self.activeTask
            self.activeTask = nil
            self.generation += 1
            self.reservedGeneration = self.generation
            return self.generation
        }
        guard let result else { return nil }
        return (result, task)
    }

    public func registerActiveTurn(accountID: RGAccountID, generation: Int, task: Task<Void, Never>) {
        let accepted = self.locked { () -> Bool in
            guard self.activeAccount == accountID.stringValue, self.generation == generation else {
                return false
            }
            self.reservedGeneration = nil
            self.activeTask = task
            return true
        }
        if !accepted {
            task.cancel()
        }
    }

    /// Cancels only an actual active turn; a call without a turn does not invalidate a later one.
    public func cancelActiveTurn(accountID: RGAccountID) {
        var task: Task<Void, Never>?
        self.locked {
            guard self.activeAccount == accountID.stringValue, let current = self.activeTask else {
                return
            }
            task = current
            // Keep the task until the next turn or account switch can await its writes.
            self.generation += 1
        }
        task?.cancel()
    }

    public func finishTurn(accountID: RGAccountID, generation: Int) {
        self.locked {
            if self.activeAccount == accountID.stringValue, self.generation == generation {
                self.reservedGeneration = nil
                self.activeTask = nil
            }
        }
    }

    // MARK: - Storage

    public func storage(accountID: RGAccountID, basePath: String) async throws -> RayStorage {
        let key = accountID.stringValue
        let rayID = self.rayID(accountID)
        // Each opener publishes or closes its own handle exactly once. Waiters never close it.
        let opening: Task<RayStorage, Error> = try self.locked {
            guard self.activeAccount == key, !self.removedAccounts.contains(key) else {
                throw CancellationError()
            }
            if let existing = self.storages[key] {
                return Task { existing }
            }
            if let pending = self.pendingOpens[key] { return pending }
            self.basePaths[key] = basePath
            let task = Task.detached(priority: .userInitiated) { [self] () throws -> RayStorage in
                let storage: RayStorage
                do {
                    storage = try RayStorage.open(accountID: rayID, basePath: basePath)
                } catch {
                    self.locked { self.pendingOpens[key] = nil }
                    throw error
                }
                let accepted = self.locked {
                    self.pendingOpens[key] = nil
                    guard self.activeAccount == key, !self.removedAccounts.contains(key) else { return false }
                    self.storages[key] = storage
                    return true
                }
                guard accepted else {
                    storage.close()
                    throw CancellationError()
                }
                return storage
            }
            self.pendingOpens[key] = task
            return task
        }
        do {
            let storage = try await opening.value
            try Task.checkCancellation()
            guard self.locked({ self.activeAccount == key && self.storages[key] === storage }) else {
                throw CancellationError()
            }
            return storage
        } catch let failure as RayStorageError {
            throw RayStorageFailure(storage: failure)
        }
    }

    public func closeAll() {
        let all = self.locked { () -> [RayStorage] in
            let values = Array(self.storages.values)
            self.storages.removeAll()
            return values
        }
        for storage in all {
            storage.close()
        }
    }

    /// Memory store for an ephemeral dialog. It disappears with the process.
    public func memoryStore(accountID: RGAccountID, sessionID: RaySessionID) -> RayMemoryConversationStore {
        let key = accountID.stringValue + "|" + sessionID.rawValue
        return self.locked {
            if let store = self.memoryStores[key] {
                return store
            }
            let store = RayMemoryConversationStore()
            self.memoryStores[key] = store
            return store
        }
    }

    // MARK: - Profiles

    public func profiles(accountID: RGAccountID, basePath: String) async throws -> [RayProfile] {
        let storage = try await self.storage(accountID: accountID, basePath: basePath)
        let profiles = try await storage.listProfiles()
        self.locked {
            self.knownProfiles[accountID.stringValue] = profiles
        }
        return profiles
    }

    public func activeProfile(accountID: RGAccountID, basePath: String) async throws -> RayProfile? {
        let profiles = try await self.profiles(accountID: accountID, basePath: basePath)
        let activeID = RGRaySettings.activeProfile.value(for: accountID)
        if !activeID.isEmpty, let profile = profiles.first(where: { $0.id.rawValue == activeID }) {
            return profile
        }
        return profiles.first
    }

    /// Creates the first profile on the first opening of the settings. Returns the selected profile,
    /// not merely the first one: the settings, the check and the chat must agree.
    public func ensureDefaultProfile(accountID: RGAccountID, basePath: String) async throws -> RayProfile {
        let profiles = try await self.profiles(accountID: accountID, basePath: basePath)
        let activeID = RGRaySettings.activeProfile.value(for: accountID)
        if let selected = profiles.first(where: { $0.id.rawValue == activeID }) {
            return selected
        }
        if let first = profiles.first {
            let storage = try await self.storage(accountID: accountID, basePath: basePath)
            try await storage.revokeMemoryGrants()
            RGRaySettings.activeProfile.set(first.id.rawValue, for: accountID)
            return first
        }
        let profile = RayProfile(
            id: RayProfileID("profile-\(UUID().uuidString.lowercased())"),
            name: RGAppStrings.Ray.Settings.profile,
            baseURL: "",
            model: "",
            streaming: true,
            toolsMode: .auto,
            temperature: nil,
            maxOutputTokens: nil,
            systemPrompt: RayProfile.defaultSystemPrompt,
            maxIterations: 20
        )
        let storage = try await self.storage(accountID: accountID, basePath: basePath)
        try await storage.saveProfile(profile)
        RGRaySettings.activeProfile.set(profile.id.rawValue, for: accountID)
        return profile
    }

    public func save(profile: RayProfile, accountID: RGAccountID, basePath: String) async throws {
        let storage = try await self.storage(accountID: accountID, basePath: basePath)
        try await storage.saveProfile(profile)
        self.locked {
            let current = (self.knownProfiles[accountID.stringValue] ?? []).filter { $0.id != profile.id }
            self.knownProfiles[accountID.stringValue] = current + [profile]
        }
    }

    public func delete(profile: RayProfile, accountID: RGAccountID, basePath: String) async throws {
        let storage = try await self.storage(accountID: accountID, basePath: basePath)
        try await storage.deleteProfile(id: profile.id)
        RayKeychain.deleteProviderSecret(account: self.rayID(accountID), profileID: profile.id, baseURL: profile.baseURL)
        self.locked {
            self.knownProfiles[accountID.stringValue] = (self.knownProfiles[accountID.stringValue] ?? []).filter { $0.id != profile.id }
        }
        if RGRaySettings.activeProfile.value(for: accountID) == profile.id.rawValue {
            RGRaySettings.activeProfile.set("", for: accountID)
        }
    }

    // MARK: - Secrets

    public func deleteSecret(for profile: RayProfile, accountID: RGAccountID) {
        RayKeychain.deleteProviderSecret(account: self.rayID(accountID), profileID: profile.id, baseURL: profile.baseURL)
    }

    public func secret(for profile: RayProfile, accountID: RGAccountID) -> String? {
        return RayKeychain.providerSecret(account: self.rayID(accountID), profileID: profile.id, baseURL: profile.baseURL)
    }

    @discardableResult
    public func setSecret(_ secret: String, for profile: RayProfile, accountID: RGAccountID) -> Bool {
        return RayKeychain.setProviderSecret(secret, account: self.rayID(accountID), profileID: profile.id, baseURL: profile.baseURL)
    }

    // MARK: - Web search

    public func webConfiguration(accountID: RGAccountID) -> RayWebConfiguration {
        let rayID = self.rayID(accountID)
        let backend = RGRaySettings.webBackend.value(for: accountID)
        return RayWebConfiguration(
            backend: backend.isEmpty ? nil : backend,
            braveApiKey: RayKeychain.webSearchSecret(account: rayID, name: "brave"),
            tavilyApiKey: RayKeychain.webSearchSecret(account: rayID, name: "tavily"),
            searxngURL: RGRaySettings.webSearxngURL.value(for: accountID),
            websiteBlocklist: RGRaySettings.decodeWebBlocklist(RGRaySettings.webBlocklist.value(for: accountID))
        )
    }

    public func webSecret(accountID: RGAccountID, name: String) -> String? {
        return RayKeychain.webSearchSecret(account: self.rayID(accountID), name: name)
    }

    @discardableResult
    public func setWebSecret(_ secret: String, accountID: RGAccountID, name: String) -> Bool {
        return RayKeychain.setWebSearchSecret(secret, account: self.rayID(accountID), name: name)
    }

    // MARK: - Provider and transport

    public func transportPolicy() -> RayTransportPolicy {
        var proxy: RayProxyConfiguration?
        if let current = RGNetwork.shared.proxyProvider?() {
            switch current {
            case let .socks5(host, port, username, password):
                proxy = RayProxyConfiguration(host: host, port: port, username: username, password: password)
            }
        }
        let direct = RGNetwork.shared.isDirectConnectionAllowedProvider?() ?? true
        return RayTransportPolicy(proxy: proxy, directConnectionAllowed: direct)
    }

    public func makeProvider(profile: RayProfile, secret: String?) throws -> RayModelProvider {
        guard !profile.isLocal else {
            throw RayProviderFailure(kind: .unsupported, detail: "local provider is not implemented")
        }
        guard let baseURL = try? RayAPIURL.normalizeBaseURL(profile.baseURL).get() else {
            throw RayProviderFailure(kind: .invalidResponse, detail: "bad base url")
        }
        return RayOpenAICompatibleProvider(
            baseURL: baseURL,
            apiKey: secret ?? "",
            model: profile.model,
            streaming: profile.streaming,
            toolsMode: profile.toolsMode,
            transport: self.transportPolicy()
        )
    }

    public func makeRunner(profile: RayProfile, store: RayConversationStore, accountID: RGAccountID, retention: RayRetention) throws -> RayAgentRunner {
        guard let secret = self.secret(for: profile, accountID: accountID), !secret.isEmpty else {
            throw RayProviderFailure(kind: .unauthorized)
        }
        let url = try RayAPIURL.normalizeBaseURL(profile.baseURL).get()
        let provider = try self.makeProvider(profile: profile, secret: secret)
        let webTools: [RayTool] = RGRaySettings.allowWebSearch.value(for: accountID)
            ? RayWebTools.make(configuration: self.webConfiguration(accountID: accountID), transport: self.transportPolicy())
            : []
        let registry = RayToolRegistry(tools: RayBuiltinTools.all() + webTools)
        let allowedToolNames = RayBuiltinTools.names.union(webTools.map { $0.definition.name })
        let authorization = RayAuthorization(allowedToolNames: allowedToolNames, allowedOrigins: [.owner, .tool, .system], allowNetwork: true)
        let trusted = RayTrustedContext(
            accountID: self.rayID(accountID),
            audience: .ownerPrivate,
            retention: retention,
            origin: .owner,
            authorization: authorization,
            baseURL: profile.baseURL,
            capabilityGeneration: 1
        )
        return RayAgentRunner(
            profile: profile,
            provider: provider,
            registry: registry,
            store: store,
            trusted: trusted,
            configuration: RayAgentRunner.Configuration(maxIterations: profile.maxIterations),
            requiredScope: RaySessionScope(profile: profile, baseURL: url)
        )
    }

    // MARK: - Account removal

    public func removeAccount(_ accountID: RGAccountID, basePath: String?) {
        let key = accountID.stringValue
        var task: Task<Void, Never>?
        var storage: RayStorage?
        var path: String?
        var profiles: [RayProfile] = []
        var pending: Task<RayStorage, Error>?
        var observers: [(String) -> Void] = []
        self.locked {
            self.removedAccounts.insert(key)
            pending = self.pendingOpens[key]
            if self.activeAccount == key {
                self.activeAccount = nil
                self.generation += 1
                task = self.activeTask
                self.activeTask = nil
            }
            self.capabilityGenerations[key] = nil
            self.accessRevisions[key] = nil
            storage = self.storages.removeValue(forKey: key)
            path = basePath ?? self.basePaths[key]
            self.basePaths[key] = nil
            profiles = self.knownProfiles[key] ?? []
            self.knownProfiles[key] = nil
            let memoryKeys = self.memoryStores.keys.filter { $0.hasPrefix(key + "|") }
            for memoryKey in memoryKeys {
                self.memoryStores[memoryKey] = nil
            }
            observers = Array(self.invalidationObservers.values)
        }
        task?.cancel()
        for observer in observers {
            observer(key)
        }

        let finalStorage = storage
        let finalPath = path
        let finalProfiles = profiles
        let finish: @Sendable () -> Void = { [rayID = self.rayID(accountID)] in
            finalStorage?.close()
            let addresses = Array(Set(finalProfiles.map(\.baseURL).filter { !$0.isEmpty }))
            if let finalPath {
                RayStorage.removeAllData(accountID: rayID, basePath: finalPath, profileIDs: finalProfiles.map(\.id), addresses: addresses)
            } else {
                RayKeychain.deleteAccount(rayID, profileIDs: finalProfiles.map(\.id), addresses: addresses)
            }
            RayKeychain.deleteProviderSecrets(account: rayID)
            RayKeychain.deleteWebSearchSecrets(account: rayID)
        }

        if task == nil && pending == nil {
            finish()
        } else {
            Task { [task, pending] in
                await task?.value
                _ = await pending?.result
                finish()
            }
        }
    }

    // MARK: - Helpers

    private func rayID(_ accountID: RGAccountID) -> RayAccountID {
        return RayAccountID(accountID.stringValue)
    }

    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        self.lock.lock()
        defer { self.lock.unlock() }
        return try body()
    }
}

public struct RGRayValidityToken: Equatable, Sendable {
    public let accountID: RGAccountID
    public let capabilityGeneration: Int
    public let accessRevision: Int
    public let profileID: String
    public let baseURL: String
    public let model: String
    public let policyFingerprint: String
    public let keepHistory: Bool

    public init(accountID: RGAccountID, capabilityGeneration: Int, accessRevision: Int, profileID: String, baseURL: String, model: String, policyFingerprint: String, keepHistory: Bool) {
        self.accountID = accountID
        self.capabilityGeneration = capabilityGeneration
        self.accessRevision = accessRevision
        self.profileID = profileID
        self.baseURL = baseURL
        self.model = model
        self.policyFingerprint = policyFingerprint
        self.keepHistory = keepHistory
    }
}

public struct RayStorageFailure: Error, Equatable, Sendable {
    public let storage: RayStorageError

    public init(storage: RayStorageError) {
        self.storage = storage
    }

    public var localizedDescription: String {
        return self.storage.safeMessage
    }
}
