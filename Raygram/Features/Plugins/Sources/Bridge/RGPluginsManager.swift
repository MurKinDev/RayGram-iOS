import Foundation
import UIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import AccountContext
import RGCore
import RGHooks

struct RGPluginImport {
    let metadata: RGPluginMetadata
    let code: String
    let sourceURL: URL?
    fileprivate let previousRecord: RGPluginRecord?

    var replacesExisting: Bool { self.previousRecord != nil }
}

private enum RGPluginManagerError: LocalizedError {
    case storageUnavailable
    case outdatedPreview
    case missingSource
    case requiresVersion(String)

    var errorDescription: String? {
        switch self {
        case .storageUnavailable: return "Plugin storage is unavailable."
        case .outdatedPreview: return "The installed plugin changed. Review the import again."
        case .missingSource: return "The installed plugin source is missing or invalid."
        case let .requiresVersion(version): return "This plugin requires RayGram \(version) or later."
        }
    }
}

struct RGPluginRoute {
    let id: String
    let runtime: RGPluginJSRuntime
    let grants: Set<RGPluginPermission>
}

/// Mutations and account/host UI state live on main. Core observers and bubble layouts get a
/// read-only routing snapshot and never take the UI or JavaScript queue synchronously.
final class RGPluginsManager {
    static let shared = RGPluginsManager()

    let logs = RGPluginLogStore()
    private let storage: RGPluginStorage?
    private let snapshotPromise = ValuePromise<[RGPluginSnapshot]>([], ignoreRepeated: true)
    private let safeModePromise = ValuePromise<Bool>(false, ignoreRepeated: true)
    private let settingsPipe = ValuePipe<String>()
    private let selection = MetaDisposable()
    private weak var sharedContext: SharedAccountContext?
    private var context: AccountContext?
    private weak var chat: ChatController?
    private var appActive = false
    private var refreshScheduled = false
    private var bootMarked = false
    private var forcedSafeMode = false
    private var selectionEpoch: UInt64 = 0

    private struct Entry {
        let token: UUID
        let route: RGPluginRoute
        var loaded: Bool
    }
    private var entries: [String: Entry] = [:]
    private var failures: [String: String] = [:]

    struct Routes {
        let generation: UInt64
        let selection: UInt64
        let context: ObjectIdentifier?
        let postboxIdentity: ObjectIdentifier?
        let account: ObjectIdentifier?
        let entries: [RGPluginRoute]
    }
    private let routes = Atomic(value: Routes(generation: 0, selection: 0, context: nil, postboxIdentity: nil, account: nil, entries: []))

    private init() {
        if let environment = RGCore.environment, environment.process.isApp {
            let root = URL(fileURLWithPath: environment.appGroupPath).appendingPathComponent("raygram/plugins", isDirectory: true)
            let storage = RGPluginStorage(paths: RGPluginPaths(rootDirectory: root.path))
            storage.bootstrap()
            let recoveredFromCrash = storage.consumeCrashDuringBootMarker()
            if recoveredFromCrash { storage.setSafeMode(true) }
            self.storage = storage
            self.forcedSafeMode = recoveredFromCrash
        } else {
            self.storage = nil
        }
        self.safeModePromise.set(self.forcedSafeMode || (self.storage?.isSafeMode ?? false))
        self.publishSnapshots()
        self.logs.addObserver { [weak self] _ in
            DispatchQueue.main.async { self?.scheduleSnapshotRefresh() }
        }
    }

    var snapshots: Signal<[RGPluginSnapshot], NoError> { self.snapshotPromise.get() }
    var safeMode: Signal<Bool, NoError> { self.safeModePromise.get() }
    var settingsReloads: Signal<String, NoError> { self.settingsPipe.signal() }

    func activate(context: AccountContext) {
        assert(Thread.isMainThread)
        guard self.storage != nil, self.sharedContext !== context.sharedContext else { return }
        self.sharedContext = context.sharedContext
        self.appActive = UIApplication.shared.applicationState == .active
        // Observe the primary, including changes without a replacement root and logout to nil.
        self.selection.set((context.sharedContext.activeAccountContexts |> deliverOnMainQueue).start(next: { [weak self] selection in
            self?.select(selection.primary)
        }))
    }

    func prepare(code: String, fileName: String?, sourceURL: URL?) throws -> RGPluginImport {
        guard let storage = self.storage else { throw RGPluginManagerError.storageUnavailable }
        let metadata = try RGPluginMetadataParser.parse(code: code, fallbackFileName: fileName)
        return RGPluginImport(metadata: metadata, code: code, sourceURL: sourceURL, previousRecord: storage.record(for: metadata.id))
    }

    func install(_ preview: RGPluginImport, completion: @escaping (Result<Void, Error>) -> Void) {
        assert(Thread.isMainThread)
        guard let storage = self.storage else {
            completion(.failure(RGPluginManagerError.storageUnavailable))
            return
        }
        let id = preview.metadata.id
        guard storage.record(for: id) == preview.previousRecord else {
            completion(.failure(RGPluginManagerError.outdatedPreview))
            return
        }
        // Revoke the old code before replacing it. Updates never inherit capability acceptance.
        self.stop(id)
        do {
            _ = try storage.savePlugin(metadata: preview.metadata, code: preview.code, enabled: false, sourceUrl: preview.sourceURL?.isFileURL == false ? preview.sourceURL?.absoluteString : nil)
            self.failures.removeValue(forKey: id)
            self.logs.clear(pluginId: id)
            self.publishSnapshots()
            completion(.success(()))
        } catch {
            if let record = storage.record(for: id), record.enabled {
                self.start(record)
            }
            self.publishSnapshots()
            completion(.failure(error))
        }
    }

    /// Enabling is called only after the UI confirms the installed metadata's requested grants.
    func setEnabled(_ id: String, enabled: Bool, expectedRecord: RGPluginRecord? = nil) {
        assert(Thread.isMainThread)
        guard let storage = self.storage, let record = storage.record(for: id),
              expectedRecord == nil || expectedRecord == record, record.enabled != enabled else { return }
        if !enabled { self.stop(id) }
        guard let updated = storage.setPluginEnabled(id, enabled: enabled) else {
            self.publishSnapshots()
            return
        }
        self.failures.removeValue(forKey: id)
        if enabled { self.start(updated) }
        self.publishSnapshots()
    }

    func setSafeMode(_ enabled: Bool) {
        assert(Thread.isMainThread)
        guard let storage = self.storage, (storage.isSafeMode || self.forcedSafeMode) != enabled else { return }
        if enabled { self.stopAll() }
        self.forcedSafeMode = enabled
        storage.setSafeMode(enabled)
        self.safeModePromise.set(storage.isSafeMode || self.forcedSafeMode)
        self.failures.removeAll()
        if !enabled && !storage.isSafeMode { self.startEnabled() }
        self.publishSnapshots()
    }

    func reload(_ id: String?) {
        assert(Thread.isMainThread)
        if let id {
            self.stop(id)
            self.failures.removeValue(forKey: id)
            if let record = self.storage?.record(for: id) { self.start(record) }
            self.settingsPipe.putNext(id)
        } else {
            self.stopAll()
            self.failures.removeAll()
            self.startEnabled()
        }
        self.publishSnapshots()
    }

    func remove(_ id: String) {
        assert(Thread.isMainThread)
        self.stop(id)
        self.storage?.deletePlugin(id)
        RGPluginSecretStore.clear(pluginID: id)
        self.failures.removeValue(forKey: id)
        self.logs.clear(pluginId: id)
        self.publishSnapshots()
    }

    func source(_ id: String) -> String? { self.storage?.readCode(for: id) }

    func settings(_ id: String, parent: String? = nil, completion: @escaping ([RGPluginSettingDescriptor]) -> Void) {
        assert(Thread.isMainThread)
        guard let entry = self.entries[id], entry.loaded else {
            completion([])
            return
        }
        entry.route.runtime.settingRows(parent: parent) { [weak self] rows in
            DispatchQueue.main.async {
                completion(self?.entries[id]?.token == entry.token && entry.route.runtime.isActive ? rows : [])
            }
        }
    }

    func value(_ id: String, key: String) -> RGJSONValue? { self.storage?.getSetting(pluginId: id, key: key) }

    func changeSetting(_ id: String, descriptor: RGPluginSettingDescriptor, value: RGJSONValue) {
        assert(Thread.isMainThread)
        guard let entry = self.entries[id], entry.loaded, entry.route.runtime.isActive,
              let key = descriptor.key, self.valid(value, for: descriptor) else { return }
        guard self.storage?.setSetting(pluginId: id, key: key, value: value) == true else { return }
        entry.route.runtime.changeSetting(descriptor.id, value: value)
        self.settingsPipe.putNext(id)
        self.invalidateRoutes()
    }

    func clickSetting(_ id: String, descriptor: RGPluginSettingDescriptor) {
        assert(Thread.isMainThread)
        guard descriptor.hasOnClick, let entry = self.entries[id], entry.loaded, entry.route.runtime.isActive else { return }
        entry.route.runtime.clickSetting(descriptor.id)
    }

    func resetSettings(_ id: String) {
        assert(Thread.isMainThread)
        self.stop(id)
        self.storage?.clearSettings(pluginId: id)
        self.reload(id)
    }

    func handleChatLifecycle(_ event: RGChatScreenEvent, screen: RGChatScreen) {
        assert(Thread.isMainThread)
        guard !screen.isPreview, self.context === screen.context, let controller = screen.controller else { return }
        switch event {
        case .willAppear: break
        case .didAppear: self.chat = controller
        case .willDisappear:
            if self.chat === controller { self.chat = nil }
        }
    }

    func appEvent(_ event: RGPluginAppEvent) {
        assert(Thread.isMainThread)
        if event == .active { self.appActive = true }
        if event == .resignActive || event == .background { self.appActive = false }
        for route in self.routingSnapshot().entries where route.runtime.snapshot.hookKinds.contains(.appEvent) {
            route.runtime.invoke(.appEvent, payload: ["event": .string(event.rawValue)])
        }
    }

    func screenshot() {
        assert(Thread.isMainThread)
        let timestamp = Date().timeIntervalSince1970
        for route in self.routingSnapshot().entries where route.runtime.snapshot.hookKinds.contains(.screenshot) {
            route.runtime.invoke(.screenshot, payload: ["timestamp": .number(timestamp)])
        }
    }

    func routingSnapshot() -> Routes { self.routes.with { $0 } }

    private func select(_ context: AccountContext?) {
        assert(Thread.isMainThread)
        guard self.context !== context else { return }
        self.stopAll()
        self.chat = nil
        self.failures.removeAll()
        self.logs.clearAll()
        self.context = context
        self.selectionEpoch &+= 1
        self.invalidateRoutes()
        self.startEnabled()
        self.publishSnapshots()
    }

    private func startEnabled() {
        for record in self.storage?.allRecords() ?? [] where record.enabled { self.start(record) }
    }

    private func start(_ record: RGPluginRecord) {
        guard record.enabled, let context = self.context, let storage = self.storage,
              !self.forcedSafeMode, !storage.isSafeMode else { return }
        let id = record.metadata.id
        guard self.entries[id] == nil else { return }
        do {
            if let minimum = record.metadata.minAppVersion,
               let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
               version.compare(minimum, options: .numeric) == .orderedAscending {
                throw RGPluginManagerError.requiresVersion(minimum)
            }
            guard let code = storage.readCode(for: id) else { throw RGPluginManagerError.missingSource }
            if !self.bootMarked {
                guard storage.beginBootMarker() else {
                    self.stopAll()
                    self.forcedSafeMode = true
                    storage.setSafeMode(true)
                    self.safeModePromise.set(true)
                    self.logs.append(pluginId: id, level: .error, message: "Could not write the plugin crash guard. Safe Mode is active.")
                    return
                }
                self.bootMarked = true
            }
            let token = UUID()
            let grants = Set(record.metadata.permissions.compactMap { RGPluginPermission(rawValue: $0.lowercased()) })
            let host = RGPluginsHost(context: context, pluginID: id, paths: storage.paths, pluginName: record.metadata.name, currentChat: { [weak self] in
                self?.chat
            }, isCurrentAccount: { [weak self, weak context] in
                guard let self, let context else { return false }
                return self.context === context && self.entries[id]?.token == token
            }, reloadSettings: { [weak self] in
                guard let self, self.entries[id]?.token == token else { return }
                self.settingsPipe.putNext(id)
                self.publishSnapshots()
                self.invalidateRoutes()
            })
            let runtime = RGPluginJSRuntime(record: record, storage: storage, logs: self.logs, grants: grants, host: host, onFailure: { [weak self] message in
                DispatchQueue.main.async { self?.failed(id, token: token, message: message) }
            })
            self.entries[id] = Entry(token: token, route: RGPluginRoute(id: id, runtime: runtime, grants: grants), loaded: false)
            // Called on the plugin's JS queue while it writes storage. Only atomics are touched, so
            // the cache is invalidated before the plugin's own `ui.redrawMessage` reaches the UI.
            runtime.setStateChangeHandler { [weak runtime] in
                guard let runtime, runtime.isActive else { return }
                RGPluginsHookRouter.invalidatePluginStateCaches(runtime: runtime)
            }
            runtime.load(code: code) { [weak self] result in
                DispatchQueue.main.async {
                    guard let self, var entry = self.entries[id], entry.token == token else { return }
                    switch result {
                    case .success:
                        guard entry.route.runtime.isActive else {
                            self.failed(id, token: token, message: "Plugin stopped during startup.")
                            return
                        }
                        entry.loaded = true
                        self.entries[id] = entry
                        self.finishBootIfIdle()
                        self.invalidateRoutes()
                        self.publishSnapshots()
                        self.settingsPipe.putNext(id)
                        if entry.route.runtime.snapshot.hookKinds.contains(.appEvent) {
                            entry.route.runtime.invoke(.appEvent, payload: ["event": .string(RGPluginAppEvent.start.rawValue)])
                            if self.appActive {
                                entry.route.runtime.invoke(.appEvent, payload: ["event": .string(RGPluginAppEvent.active.rawValue)])
                            }
                        }
                    case let .failure(error):
                        self.failed(id, token: token, message: error.localizedDescription)
                    }
                }
            }
        } catch {
            self.failures[id] = error.localizedDescription
            self.logs.append(pluginId: id, level: .error, message: error.localizedDescription)
        }
    }

    private func failed(_ id: String, token: UUID, message: String) {
        guard self.entries[id]?.token == token else { return }
        self.stop(id)
        self.failures[id] = message
        self.publishSnapshots()
        self.settingsPipe.putNext(id)
    }

    private func stop(_ id: String) {
        guard let entry = self.entries.removeValue(forKey: id) else { return }
        entry.route.runtime.unload()
        self.finishBootIfIdle()
        self.invalidateRoutes()
    }

    private func stopAll() {
        let entries = self.entries
        self.entries.removeAll()
        for entry in entries.values { entry.route.runtime.unload() }
        self.finishBootIfIdle()
        if !entries.isEmpty { self.invalidateRoutes() }
    }

    private func finishBootIfIdle() {
        guard self.bootMarked, !self.entries.values.contains(where: { !$0.loaded }) else { return }
        self.storage?.finishBootMarker()
        self.bootMarked = false
    }

    private func invalidateRoutes() {
        let routes = self.entries.values.filter(\.loaded).map(\.route).sorted { $0.id < $1.id }
        let context = self.context.map { ObjectIdentifier($0) }
        let account = self.context.map { ObjectIdentifier($0.account) }
        let postboxIdentity = self.context?.account.postbox.transactionSourceIdentity
        let selection = self.selectionEpoch
        let current = self.routes.modify { previous in
            Routes(generation: previous.generation &+ 1, selection: selection, context: context, postboxIdentity: postboxIdentity, account: account, entries: routes)
        }
        RGPluginsHookRouter.invalidateCaches(before: current.generation)
        RGMessageDecorationHooks.redrawAll()
    }

    private func publishSnapshots() {
        let records = self.storage?.allRecords() ?? []
        self.snapshotPromise.set(records.sorted {
            let order = $0.metadata.name.localizedCaseInsensitiveCompare($1.metadata.name)
            return order == .orderedSame ? $0.metadata.id < $1.metadata.id : order == .orderedAscending
        }.map { record in
            let id = record.metadata.id
            let entry = self.entries[id]
            let snapshot = entry?.loaded == true ? entry?.route.runtime.snapshot : nil
            let state = snapshot != nil ? RGPluginRuntimeState.loaded : self.failures[id].map(RGPluginRuntimeState.error) ?? .disabled
            return RGPluginSnapshot(record: record, state: state, settingsCount: snapshot?.settings.count ?? 0,
                                    hookCount: snapshot?.hookKinds.count ?? 0, menuItemCount: snapshot?.menuItems.count ?? 0,
                                    logCount: self.logs.count(for: id))
        })
    }

    private func scheduleSnapshotRefresh() {
        guard !self.refreshScheduled else { return }
        self.refreshScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(150)) { [weak self] in
            guard let self else { return }
            self.refreshScheduled = false
            self.publishSnapshots()
        }
    }

    private func valid(_ value: RGJSONValue, for descriptor: RGPluginSettingDescriptor) -> Bool {
        switch (descriptor.type, value) {
        case (.switch, .bool): return true
        case let (.selector, .number(index)): return index.isFinite && index.rounded(.towardZero) == index && index >= 0 && index < Double(descriptor.items.count)
        case let (.input, .string(text)), let (.editText, .string(text)): return text.count <= descriptor.maxLength
        default: return false
        }
    }
}
