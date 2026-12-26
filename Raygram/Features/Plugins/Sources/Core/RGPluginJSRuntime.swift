import Foundation
import JavaScriptCore

public enum RGPluginPermission: String, CaseIterable {
    case network, messages, send, edit, delete, manage, ui, menus, decorations, composer, secrets, files
}

struct RGPluginRuntimeSnapshot {
    var hookKinds: Set<RGPluginHookKind> = []
    var menuItems: [RGPluginMenuItemDescriptor] = []
    var settings: [RGPluginSettingDescriptor] = []
}

protocol RGPluginRuntimeHost: AnyObject {
    func invoke(_ operation: String, arguments: [RGJSONValue], isActive: @escaping () -> Bool, completion: @escaping (Result<RGJSONValue, Error>) -> Void)
    func parseMarkdown(_ text: String) -> RGJSONValue
    func languageCode() -> String
}

extension RGPluginRuntimeHost {
    func languageCode() -> String { "en" }
}

enum RGPluginRuntimeError: LocalizedError {
    case unavailable, invalidPayload, busy
    case permission(String), script(String)

    var errorDescription: String? {
        switch self {
        case .unavailable: return "The plugin or requested host operation is unavailable."
        case .invalidPayload: return "Invalid or oversized plugin payload."
        case .busy: return "The plugin exceeded its runtime limits."
        case let .permission(name): return "Plugin permission required: \(name)."
        case let .script(message): return message
        }
    }
}

private final class RGPluginCompletion<Value> {
    private let lock = NSLock()
    private var callback: ((Value) -> Void)?

    init(_ callback: @escaping (Value) -> Void) {
        self.callback = callback
    }

    func resolve(_ value: Value) {
        self.lock.lock()
        let callback = self.callback
        self.callback = nil
        self.lock.unlock()
        callback?(value)
    }
}

/// All JavaScript values are confined to this runtime's serial queue. Host callbacks carry only JSON.
final class RGPluginJSRuntime {
    private static let watchdog = DispatchQueue(label: "org.raygram.plugins.watchdog", qos: .userInitiated)
    private static let payloadLimit = 256 * 1024
    let record: RGPluginRecord
    private let storage: RGPluginStorage
    private let logs: RGPluginLogStore
    private let grants: Set<RGPluginPermission>
    private let host: RGPluginRuntimeHost?
    private let onFailure: (String) -> Void
    /// Called after the plugin writes its own storage or settings. Menu conditions and message
    /// decorations are cached natively per message; without this a plugin that stores a note and
    /// requests a redraw would keep showing the previous footnote and the previous menu items until
    /// the routes happen to be rebuilt. Guarded by `lock`: the manager sets it from the main thread,
    /// the JS queue calls it.
    private var stateChangeHandler: (() -> Void)?
    private let queue: DispatchQueue
    private let lock = NSLock()
    private var active = true
    private var pendingJobs = 0
    private var runningJob: UUID?
    private var currentSnapshot = RGPluginRuntimeSnapshot()

    private var vm: JSVirtualMachine?
    private var context: JSContext?
    private var instance: JSValue?
    private var callable: JSValue?
    private var settlePromise: JSValue?
    private var stringify: JSValue?
    private var exception: String?
    private var recordingException = false
    private var nextTimer = 0
    private var timers: [Int: DispatchSourceTimer] = [:]
    private var pendingCallbacks: [UUID: JSValue] = [:]
    private var hooks: [RGPluginHookKind: [JSValue]] = [:]
    private var instanceHooks: [RGPluginHookKind: String] = [:]
    private var menu: [RGPluginMenuItemDescriptor] = []
    private var menuActions: [String: JSValue] = [:]
    private var menuConditions: [String: JSValue] = [:]
    private var rootSettings: [RGPluginSettingDescriptor] = []
    private var settingActions: [String: (change: JSValue?, click: JSValue?, subScreen: JSValue?)] = [:]

    init(record: RGPluginRecord, storage: RGPluginStorage, logs: RGPluginLogStore, grants: Set<RGPluginPermission>, host: RGPluginRuntimeHost? = nil, onFailure: @escaping (String) -> Void = { _ in }) {
        self.record = record
        self.storage = storage
        self.logs = logs
        self.grants = grants
        self.host = host
        self.onFailure = onFailure
        self.queue = DispatchQueue(label: "org.raygram.plugin.\(record.metadata.id)", qos: .utility)
    }

    var isActive: Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.active
    }

    var snapshot: RGPluginRuntimeSnapshot {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.currentSnapshot
    }

    func setStateChangeHandler(_ handler: (() -> Void)?) {
        self.lock.lock()
        self.stateChangeHandler = handler
        self.lock.unlock()
    }

    private func notifyStateChange() {
        self.lock.lock()
        let handler = self.stateChangeHandler
        self.lock.unlock()
        handler?()
    }

    func load(code: String, completion: @escaping (Result<Void, Error>) -> Void) {
        let result = RGPluginCompletion(completion)
        Self.watchdog.asyncAfter(deadline: .now() + 7) { [weak self] in
            let error = RGPluginRuntimeError.script("Plugin startup timed out.")
            result.resolve(.failure(error))
            self?.failIfStarting(error)
        }
        self.submit(orElse: { result.resolve(.failure(RGPluginRuntimeError.unavailable)) }) { runtime in
            let machine: JSVirtualMachine? = JSVirtualMachine()
            guard runtime.context == nil, let vm = machine else {
                result.resolve(.failure(RGPluginRuntimeError.unavailable))
                return
            }
            let createdContext: JSContext? = JSContext(virtualMachine: vm)
            guard let context = createdContext else {
                result.resolve(.failure(RGPluginRuntimeError.unavailable))
                return
            }
            runtime.vm = vm
            runtime.context = context
            context.exceptionHandler = { [weak runtime] _, value in
                runtime?.recordException(value)
            }
            context.evaluateScript(RGPluginPolyfills.preludeScript)
            runtime.installBridge(context)
            context.evaluateScript(RGPluginPolyfills.postBridgeScript)
            runtime.callable = context.evaluateScript("(function(value) { return typeof value === 'function'; })")
            runtime.stringify = context.evaluateScript("JSON.stringify.bind(JSON)")
            runtime.settlePromise = context.evaluateScript("(function(resolve, then) { return function(value, ok, fail) { return then.call(resolve(value), ok, fail); }; })(Promise.resolve.bind(Promise), Promise.prototype.then)")
            if runtime.record.metadata.isPython {
                do {
                    let python = try RGPluginPython.resources.get()
                    for script in python.scripts {
                        context.evaluateScript(script.source, withSourceURL: script.url)
                        if let message = runtime.takeException() { throw RGPluginRuntimeError.script(message) }
                    }
                    guard runtime.isActive, let load = context.objectForKeyedSubscript("__rgLoadPython"), runtime.isFunction(load) else {
                        throw RGPluginRuntimeError.unavailable
                    }
                    load.call(withArguments: [code, python.sdk, python.compat])
                } catch {
                    runtime.finishLoad(.failure(error), result: result)
                    return
                }
            } else {
                let source = URL(fileURLWithPath: runtime.record.fileName).lastPathComponent
                context.evaluateScript(code, withSourceURL: URL(string: "raygram-plugin:///\(source)"))
            }
            if let message = runtime.takeException() {
                runtime.finishLoad(.failure(RGPluginRuntimeError.script(message)), result: result)
                return
            }
            runtime.instance = context.objectForKeyedSubscript("__rgResolvePluginInstance")?.call(withArguments: [])
            if let message = runtime.takeException() {
                runtime.finishLoad(.failure(RGPluginRuntimeError.script(message)), result: result)
                return
            }
            let value = runtime.callMethod(["onLoad", "on_plugin_load"], arguments: [])
            runtime.settle(value) { [weak runtime] settled in
                guard let runtime else { return }
                switch settled {
                case .success:
                    runtime.discoverHooks()
                    runtime.rootSettings = runtime.readSettings(from: runtime.callMethod(["createSettings", "create_settings"], arguments: []), parent: nil)
                    if let message = runtime.takeException() {
                        runtime.finishLoad(.failure(RGPluginRuntimeError.script(message)), result: result)
                    } else {
                        runtime.finishLoad(.success(()), result: result)
                    }
                case let .failure(error):
                    runtime.finishLoad(.failure(error), result: result)
                }
            }
        }
    }

    private var didFinishLoad = false // Protected by lock.

    private func finishLoad(_ outcome: Result<Void, Error>, result: RGPluginCompletion<Result<Void, Error>>) {
        self.lock.lock()
        self.didFinishLoad = true
        let active = self.active
        self.lock.unlock()
        guard active else {
            result.resolve(.failure(RGPluginRuntimeError.unavailable))
            return
        }
        switch outcome {
        case .success:
            self.publish()
        case let .failure(error):
            self.fail(error.localizedDescription)
        }
        result.resolve(outcome)
    }

    private func failIfStarting(_ error: Error) {
        self.lock.lock()
        let starting = !self.didFinishLoad && self.active
        self.lock.unlock()
        if starting { self.fail(error.localizedDescription) }
    }

    func unload() {
        guard self.revoke() else { return }
        self.queue.async { [self] in
            if self.instance != nil {
                _ = self.callMethod(["onUnload", "on_plugin_unload"], arguments: [])
            }
            self.cleanup()
        }
    }

    private func cleanup() {
        for timer in self.timers.values { timer.cancel() }
        self.timers.removeAll()
        self.pendingCallbacks.removeAll()
        self.pendingSettlements.removeAll()
        self.hooks.removeAll()
        self.instanceHooks.removeAll()
        self.menuActions.removeAll()
        self.menuConditions.removeAll()
        self.settingActions.removeAll()
        self.instance = nil
        self.callable = nil
        self.stringify = nil
        self.settlePromise = nil
        self.context?.exceptionHandler = nil
        self.context = nil
        self.vm = nil
    }

    @discardableResult
    private func revoke() -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard self.active else { return false }
        self.active = false
        self.currentSnapshot = RGPluginRuntimeSnapshot()
        return true
    }

    private func fail(_ message: String) {
        guard self.revoke() else { return }
        self.log(.error, message)
        self.onFailure(message)
        self.queue.async { [weak self] in self?.cleanup() }
    }

    private func submit(orElse: @escaping () -> Void = {}, _ body: @escaping (RGPluginJSRuntime) -> Void) {
        self.lock.lock()
        guard self.active, self.pendingJobs < 96 else {
            self.lock.unlock()
            orElse()
            return
        }
        self.pendingJobs += 1
        self.lock.unlock()
        self.queue.async { [weak self] in
            guard let self else { orElse(); return }
            self.lock.lock()
            self.pendingJobs -= 1
            guard self.active else { self.lock.unlock(); orElse(); return }
            let job = UUID()
            self.runningJob = job
            self.lock.unlock()
            let watchdog = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.lock.lock()
                let expired = self.active && self.runningJob == job
                self.lock.unlock()
                if expired { self.fail("Plugin execution timed out. Reload or restart RayGram to re-enable the plugin.") }
            }
            Self.watchdog.asyncAfter(deadline: .now() + 2, execute: watchdog)
            body(self)
            self.lock.lock()
            self.runningJob = nil
            self.lock.unlock()
            watchdog.cancel()
        }
    }

    func invoke(_ hook: RGPluginHookKind, payload: [String: RGJSONValue], completion: @escaping (RGJSONValue?) -> Void = { _ in }) {
        let result = RGPluginCompletion(completion)
        let timeout: TimeInterval = hook == .willSendText ? 0.7 : 3
        Self.watchdog.asyncAfter(deadline: .now() + timeout) { result.resolve(nil) }
        self.submit(orElse: { result.resolve(nil) }) { runtime in
            guard runtime.permits(hook) else { result.resolve(nil); return }
            let arguments = [RGJSONValue.object(payload).foundationObject]
            var values: [JSValue] = []
            if let name = runtime.instanceHooks[hook], let value = runtime.callMethod([name], arguments: arguments) {
                values.append(value)
            }
            for callback in runtime.hooks[hook] ?? [] {
                if let value = callback.call(withArguments: arguments) { values.append(value) }
            }
            if let error = runtime.takeException() {
                runtime.log(.error, error)
                result.resolve(nil)
            } else {
                runtime.collect(values[...], last: nil, completion: result)
            }
        }
    }

    private func collect(_ values: ArraySlice<JSValue>, last: RGJSONValue?, completion: RGPluginCompletion<RGJSONValue?>) {
        guard let value = values.first else { completion.resolve(last); return }
        self.settle(value) { [weak self] result in
            guard let self else { completion.resolve(nil); return }
            var next = last
            switch result {
            case let .success(value):
                if let value, let encoded = self.decode(value), encoded != .null {
                    if case let .object(fields) = encoded, fields["cancel"]?.boolValue == true {
                        completion.resolve(encoded)
                        return
                    }
                    next = encoded
                }
            case let .failure(error): self.log(.error, error.localizedDescription)
            }
            self.collect(values.dropFirst(), last: next, completion: completion)
        }
    }

    func invokeMenuItem(_ id: String, payload: [String: RGJSONValue]) {
        self.submit { runtime in
            guard let callback = runtime.menuActions[id] else { return }
            runtime.observe(callback.call(withArguments: [RGJSONValue.object(payload).foundationObject]))
        }
    }

    func evaluateMenuCondition(_ id: String, payload: [String: RGJSONValue], completion: @escaping (Bool) -> Void) {
        let result = RGPluginCompletion(completion)
        Self.watchdog.asyncAfter(deadline: .now() + 1) { result.resolve(false) }
        self.submit(orElse: { result.resolve(false) }) { runtime in
            guard let condition = runtime.menuConditions[id] else { result.resolve(true); return }
            runtime.settle(condition.call(withArguments: [RGJSONValue.object(payload).foundationObject])) { value in
                if case let .success(value) = value {
                    result.resolve(value?.isBoolean == true && value?.toBool() == true)
                } else {
                    result.resolve(false)
                }
            }
        }
    }

    func settingRows(parent: String?, completion: @escaping ([RGPluginSettingDescriptor]) -> Void) {
        let result = RGPluginCompletion(completion)
        Self.watchdog.asyncAfter(deadline: .now() + 3) { result.resolve([]) }
        self.submit(orElse: { result.resolve([]) }) { runtime in
            if let parent {
                let rows = runtime.settingActions[parent]?.subScreen?.call(withArguments: [])
                result.resolve(runtime.readSettings(from: rows, parent: parent))
            } else {
                runtime.rootSettings = runtime.readSettings(from: runtime.callMethod(["createSettings", "create_settings"], arguments: []), parent: nil)
                runtime.publish()
                result.resolve(runtime.rootSettings)
            }
        }
    }

    func changeSetting(_ id: String, value: RGJSONValue) {
        self.submit { runtime in
            runtime.observe(runtime.settingActions[id]?.change?.call(withArguments: [value.foundationObject]))
        }
    }

    func clickSetting(_ id: String) {
        self.submit { runtime in
            runtime.observe(runtime.settingActions[id]?.click?.call(withArguments: []))
        }
    }

    private func callMethod(_ names: [String], arguments: [Any]) -> JSValue? {
        guard let instance = self.instance else { return nil }
        for name in names where self.isFunction(instance.forProperty(name)) {
            return instance.invokeMethod(name, withArguments: arguments)
        }
        return nil
    }

    private func isFunction(_ value: JSValue?) -> Bool {
        guard let value, value.isObject else { return false }
        return self.callable?.call(withArguments: [value])?.toBool() ?? false
    }

    private func settle(_ value: JSValue?, completion: @escaping (Result<JSValue?, Error>) -> Void) {
        if let error = self.takeException() { completion(.failure(RGPluginRuntimeError.script(error))); return }
        guard let value, value.isObject, let attach = self.settlePromise else { completion(.success(value)); return }
        let id = UUID()
        guard self.pendingSettlements.count < 64 else { completion(.failure(RGPluginRuntimeError.busy)); return }
        self.pendingSettlements[id] = completion
        let resolve: @convention(block) (JSValue) -> Void = { [weak self] value in
            self?.pendingSettlements.removeValue(forKey: id)?(.success(value))
        }
        let reject: @convention(block) (JSValue) -> Void = { [weak self] value in
            guard let self else { return }
            let error = RGPluginRuntimeError.script(value.toString() ?? "Rejected plugin Promise")
            self.pendingSettlements.removeValue(forKey: id)?(.failure(error))
        }
        attach.call(withArguments: [value, resolve, reject])
        if let error = self.takeException() {
            self.pendingSettlements.removeValue(forKey: id)?(.failure(RGPluginRuntimeError.script(error)))
        }
        self.queue.asyncAfter(deadline: .now() + 8) { [weak self] in
            self?.pendingSettlements.removeValue(forKey: id)?(.failure(RGPluginRuntimeError.busy))
        }
    }

    private var pendingSettlements: [UUID: (Result<JSValue?, Error>) -> Void] = [:]

    private func observe(_ value: JSValue?) {
        self.settle(value) { [weak self] result in
            if case let .failure(error) = result { self?.log(.error, error.localizedDescription) }
        }
    }

    private func decode(_ value: JSValue) -> RGJSONValue? {
        guard !value.isUndefined, let serialized = self.stringify?.call(withArguments: [value]), serialized.isString, let string = serialized.toString(), string.utf8.count <= Self.payloadLimit else { return nil }
        return try? JSONDecoder().decode(RGJSONValue.self, from: Data(string.utf8))
    }

    private func recordException(_ value: JSValue?) {
        // Avoid coercing an arbitrary thrown object outside a guarded JS turn.
        let text = value?.toString() ?? "JavaScript error"
        let line = value?.forProperty("line")?.toInt32() ?? 0
        let column = value?.forProperty("column")?.toInt32() ?? 0
        let stack = value?.forProperty("stack")?.toString() ?? ""
        let message = "\(text) (\(line):\(column))\(stack.isEmpty ? "" : "\n\(stack)")"
        self.exception = String(message.prefix(4096))
        self.log(.error, message)
    }

    private func takeException() -> String? {
        let value = self.exception
        self.exception = nil
        return value
    }

    private func log(_ level: RGPluginLogLevel, _ message: String) {
        self.logs.append(pluginId: self.record.metadata.id, level: level, message: String(message.prefix(4096)))
    }

    private func permits(_ hook: RGPluginHookKind) -> Bool {
        switch hook {
        case .willSendText: return self.grants.contains(.composer)
        case .sendMessage, .incomingMessage, .messageEdited, .messageDeleted: return self.grants.contains(.messages)
        case .messageDecoration: return self.grants.contains(.decorations)
        case .appEvent, .screenshot: return true
        }
    }

    private func discoverHooks() {
        let names: [(RGPluginHookKind, [String])] = [
            (.willSendText, ["onWillSendText", "on_will_send_text"]), (.sendMessage, ["onSendMessage", "on_send_message"]),
            (.incomingMessage, ["onIncomingMessage", "on_incoming_message"]), (.messageEdited, ["onMessageEdited", "on_message_edited"]),
            (.messageDeleted, ["onMessageDeleted", "on_message_deleted"]), (.messageDecoration, ["onMessageDecoration", "on_message_decoration"]),
            (.appEvent, ["onAppEvent", "on_app_event"]), (.screenshot, ["onScreenshot", "on_screenshot"])
        ]
        for (hook, aliases) in names where self.permits(hook) {
            if let name = aliases.first(where: { self.isFunction(self.instance?.forProperty($0)) }) { self.instanceHooks[hook] = name }
        }
    }

    private func publish() {
        self.lock.lock()
        if self.active {
            self.currentSnapshot = RGPluginRuntimeSnapshot(hookKinds: Set(self.hooks.keys).union(self.instanceHooks.keys), menuItems: self.menu, settings: self.rootSettings)
        }
        self.lock.unlock()
    }

    private func readSettings(from value: JSValue?, parent: String?) -> [RGPluginSettingDescriptor] {
        guard let value, value.isArray else { return [] }
        let count = min(Int(value.forProperty("length")?.toUInt32() ?? 0), 64)
        var rows: [RGPluginSettingDescriptor] = []
        let scope = parent.map { $0 + "/" } ?? ""
        for key in Array(self.settingActions.keys) where key.hasPrefix(scope) && !key.dropFirst(scope.count).contains("/") {
            self.settingActions.removeValue(forKey: key)
        }
        for index in 0 ..< count {
            guard self.settingActions.count < 512, let row = value.atIndex(index), row.isObject, let typeName = row.forProperty("type"), typeName.isString, let type = RGPluginSettingType(rawValue: typeName.toString()) else { continue }
            let id = scope + String(index)
            func string(_ key: String, limit: Int = 1024) -> String? {
                guard let value = row.forProperty(key), value.isString else { return nil }
                return String(value.toString().prefix(limit))
            }
            func function(_ key: String) -> JSValue? {
                let value = row.forProperty(key)
                return self.isFunction(value) ? value : nil
            }
            let change = function("onChange")
            let click = function("onClick")
            let subScreen = function("createSubScreen")
            if change != nil || click != nil || subScreen != nil { self.settingActions[id] = (change, click, subScreen) }
            let items = row.forProperty("items").flatMap(self.decode).flatMap { value -> [String]? in
                if case let .array(items) = value { return items.prefix(64).compactMap { $0.stringValue.map { String($0.prefix(256)) } } }
                return nil
            } ?? []
            let maxLength = row.forProperty("maxLength").flatMap(self.decode)?.intValue ?? 512
            rows.append(RGPluginSettingDescriptor(id: id, type: type, key: string("key", limit: 128), title: string("text") ?? string("title") ?? "", subtitle: string("subtext") ?? string("subtitle"), icon: string("icon", limit: 128), defaultValue: row.forProperty("default").flatMap(self.decode), items: items, hint: string("hint"), multiline: row.forProperty("multiline")?.toBool() ?? false, maxLength: max(1, min(maxLength, 4096)), accent: row.forProperty("accent")?.toBool() ?? false, destructive: row.forProperty("red")?.toBool() ?? false, hasOnClick: click != nil, hasOnChange: change != nil, hasSubScreen: subScreen != nil))
        }
        return rows
    }

    private func addMenu(_ serialized: String, action: JSValue, condition: JSValue) -> Bool {
        guard self.isActive, self.grants.contains(.menus), self.menu.count < 32, self.isFunction(action), serialized.utf8.count <= Self.payloadLimit, let object = try? JSONDecoder().decode([String: RGJSONValue].self, from: Data(serialized.utf8)), let id = object["id"]?.stringValue, !id.isEmpty, id.count <= 128, self.menuActions[id] == nil, let value = object["location"]?.stringValue, let location = RGPluginMenuLocation(rawValue: value), let text = object["text"]?.stringValue, !text.isEmpty else { return false }
        let position = object["position"]?.stringValue.flatMap(RGPluginMessageMenuPosition.init(rawValue:)) ?? .submenu
        let hasCondition = self.isFunction(condition)
        self.menu.append(RGPluginMenuItemDescriptor(pluginId: self.record.metadata.id, itemId: id, location: location, position: position, text: String(text.prefix(100)), subtext: object["subtext"]?.stringValue.map { String($0.prefix(100)) }, icon: object["icon"]?.stringValue.map { String($0.prefix(128)) }, destructive: object["destructive"]?.boolValue ?? false, priority: max(-100, min(object["priority"]?.intValue ?? 0, 100)), hasCondition: hasCondition))
        self.menuActions[id] = action
        if hasCondition { self.menuConditions[id] = condition }
        self.publish()
        return true
    }

    private func setTimer(callback: JSValue, milliseconds: Double, repeatTimer: Bool) -> Int {
        guard self.isActive, self.timers.count < 48, self.isFunction(callback), milliseconds.isFinite else { return 0 }
        self.nextTimer += 1
        let id = self.nextTimer
        let delay = .milliseconds(Int(max(repeatTimer ? 25 : 1, min(milliseconds, 3_600_000)))) as DispatchTimeInterval
        let timer = DispatchSource.makeTimerSource(queue: self.queue)
        if repeatTimer { timer.schedule(deadline: .now() + delay, repeating: delay, leeway: .milliseconds(5)) }
        else { timer.schedule(deadline: .now() + delay) }
        timer.setEventHandler { [weak self] in
            guard let self, self.isActive else { return }
            if !repeatTimer { self.clearTimer(id) }
            self.submit { runtime in
                if repeatTimer && runtime.timers[id] == nil { return }
                runtime.observe(callback.call(withArguments: []))
            }
        }
        self.timers[id] = timer
        timer.resume()
        return id
    }

    private func clearTimer(_ id: Int) {
        self.timers.removeValue(forKey: id)?.cancel()
    }

    private func permission(for operation: String) -> RGPluginPermission? {
        switch operation {
        case "fetch": return .network
        case "telegram.getSelf", "telegram.getPeer", "telegram.resolveUsername", "telegram.getMessage", "telegram.exportMessageLink", "telegram.searchMessages": return .messages
        case "telegram.sendMessage", "telegram.sendFile", "telegram.sendMedia", "telegram.forwardMessages": return .send
        case "telegram.editMessage": return .edit
        case "telegram.deleteMessages": return .delete
        case "telegram.pinMessage", "telegram.archiveChat", "telegram.setMuted", "telegram.markChatRead", "telegram.markAllChatsRead": return .manage
        case "ui.replaceComposerText": return .composer
        case "ui.redrawMessage", "ui.redrawAllMessages": return .decorations
        case "ui.bulletin", "ui.alert", "ui.prompt", "ui.actionSheet", "ui.presentForm", "ui.copyToClipboard", "ui.openURL", "ui.openChat", "ui.openProfile", "ui.pickFile", "ui.pickPeer", "ui.notify": return .ui
        default: return nil
        }
    }

    private func invokeHost(_ operation: String, serialized: String, callback: JSValue) {
        guard self.isFunction(callback), self.isActive else { return }
        func reject(_ error: Error) { _ = callback.call(withArguments: [error.localizedDescription, NSNull()]) }
        if let permission = self.permission(for: operation) {
            guard self.grants.contains(permission) else { reject(RGPluginRuntimeError.permission(permission.rawValue)); return }
        } else if operation != "ui.reloadSettings" {
            reject(RGPluginRuntimeError.unavailable)
            return
        }
        if (operation == "telegram.sendFile" || operation == "telegram.sendMedia" || operation == "ui.pickFile"), !self.grants.contains(.files) {
            reject(RGPluginRuntimeError.permission("files"))
            return
        }
        let limit = operation == "fetch" ? 2 * 1024 * 1024 : Self.payloadLimit
        guard serialized.utf8.count <= limit, let arguments = try? JSONDecoder().decode([RGJSONValue].self, from: Data(serialized.utf8)) else { reject(RGPluginRuntimeError.invalidPayload); return }
        guard let host = self.host else { reject(RGPluginRuntimeError.unavailable); return }
        guard self.pendingCallbacks.count < 48 else { reject(RGPluginRuntimeError.busy); return }
        let id = UUID()
        self.pendingCallbacks[id] = callback
        let request = RGPluginCompletion<Result<RGJSONValue, Error>> { [weak self] result in
            self?.submit { runtime in
                guard let callback = runtime.pendingCallbacks.removeValue(forKey: id) else { return }
                switch result {
                case let .success(value):
                    _ = callback.call(withArguments: [NSNull(), value.foundationObject])
                case let .failure(error):
                    _ = callback.call(withArguments: [error.localizedDescription, NSNull()])
                }
                if let error = runtime.takeException() { runtime.log(.error, error) }
            }
        }
        Self.watchdog.asyncAfter(deadline: .now() + 65) { request.resolve(.failure(RGPluginRuntimeError.busy)) }
        host.invoke(operation, arguments: arguments, isActive: { [weak self] in self?.isActive ?? false }) { result in request.resolve(result) }
    }

    private func access(_ operation: String, _ key: String, _ serialized: String) -> String? {
        let isFiles = operation.hasPrefix("files.")
        let keyLimit = isFiles ? 512 : (operation == "format.parseMarkdown" ? 16_384 : 128)
        let payloadLimit = isFiles ? 4 * 1024 * 1024 : Self.payloadLimit
        guard self.isActive, key.utf8.count <= keyLimit, serialized.utf8.count <= payloadLimit else { return nil }
        if operation.hasPrefix("secrets."), !self.grants.contains(.secrets) { return nil }
        if isFiles, !self.grants.contains(.files) { return nil }
        let id = self.record.metadata.id
        let files = isFiles ? RGPluginFileStore(paths: self.storage.paths, pluginId: id) : nil
        let value: RGJSONValue
        switch operation {
        case "files.readText":
            value = files?.readText(key).map(RGJSONValue.string) ?? .null
        case "files.writeText":
            guard let decoded = try? JSONDecoder().decode(RGJSONValue.self, from: Data(serialized.utf8)),
                  let text = decoded.stringValue else { return nil }
            value = .bool(files?.writeText(key, text: text) ?? false)
        case "files.readBase64":
            value = files?.readBase64(key).map(RGJSONValue.string) ?? .null
        case "files.writeBase64":
            guard let decoded = try? JSONDecoder().decode(RGJSONValue.self, from: Data(serialized.utf8)),
                  let text = decoded.stringValue else { return nil }
            value = .bool(files?.writeBase64(key, base64: text) ?? false)
        case "files.list":
            guard let entries = files?.list(key) else { return nil }
            value = .array(entries.map { .object($0) })
        case "files.remove":
            value = .bool(files?.remove(key) ?? false)
        case "files.exists":
            value = .bool(files?.exists(key) ?? false)
        case "files.mkdir":
            value = .bool(files?.mkdir(key) ?? false)
        case "secrets.get":
            value = RGPluginSecretStore.get(pluginID: id, key: key).map(RGJSONValue.string) ?? .null
        case "secrets.set":
            guard let decoded = try? JSONDecoder().decode(RGJSONValue.self, from: Data(serialized.utf8)) else { return nil }
            let secret: String?
            switch decoded {
            case let .string(string): secret = string
            case .null: secret = nil
            default: return nil
            }
            value = .bool(RGPluginSecretStore.set(pluginID: id, key: key, value: secret))
        case "secrets.clear":
            value = .bool(RGPluginSecretStore.clear(pluginID: id))
        case "settings.get": value = self.storage.getSetting(pluginId: id, key: key) ?? .null
        case "settings.all": value = .object(self.storage.allSettings(pluginId: id))
        case "storage.get": value = self.storage.getStorageValue(pluginId: id, key: key) ?? .null
        case "storage.keys": value = .array(self.storage.storageKeys(pluginId: id).map(RGJSONValue.string))
        case "storage.clear":
            self.storage.clearStorage(pluginId: id)
            value = .bool(true)
            self.notifyStateChange()
        case "settings.set", "storage.set":
            guard !key.isEmpty, let decoded = try? JSONDecoder().decode(RGJSONValue.self, from: Data(serialized.utf8)) else { return nil }
            if operation == "settings.set" { value = .bool(self.storage.setSetting(pluginId: id, key: key, value: decoded)) }
            else { value = .bool(self.storage.setStorageValue(pluginId: id, key: key, value: decoded)) }
            if case .bool(true) = value { self.notifyStateChange() }
        case "format.parseMarkdown": value = self.host?.parseMarkdown(key) ?? .null
        case "utils.language": value = .string(self.host?.languageCode() ?? "en")
        case "accounts.selected": value = .number(0)
        case "accounts.list": value = .array([.number(0)])
        default: return nil
        }
        guard let data = try? JSONEncoder().encode(value) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    private func installBridge(_ context: JSContext) {
        let host: @convention(block) (String, String, JSValue) -> Void = { [weak self] operation, serialized, callback in self?.invokeHost(operation, serialized: serialized, callback: callback) }
        let access: @convention(block) (String, String, String) -> String? = { [weak self] operation, key, serialized in self?.access(operation, key, serialized) }
        let log: @convention(block) (String, String) -> Void = { [weak self] level, message in self?.log(RGPluginLogLevel(rawValue: level) ?? .info, message) }
        let uuid: @convention(block) () -> String = { UUID().uuidString }
        let setTimer: @convention(block) (JSValue, Double, Bool) -> Int = { [weak self] callback, ms, repeating in self?.setTimer(callback: callback, milliseconds: ms, repeatTimer: repeating) ?? 0 }
        let clearTimer: @convention(block) (Int) -> Void = { [weak self] id in self?.clearTimer(id) }
        let addHook: @convention(block) (String, JSValue) -> Bool = { [weak self] name, function in
            guard let self, self.isActive, let hook = RGPluginHookKind(rawValue: name), self.permits(hook), self.isFunction(function), (self.hooks[hook]?.count ?? 0) < 8 else { return false }
            self.hooks[hook, default: []].append(function)
            self.publish()
            return true
        }
        let addMenu: @convention(block) (String, JSValue, JSValue) -> Bool = { [weak self] json, action, condition in self?.addMenu(json, action: action, condition: condition) ?? false }
        let removeMenu: @convention(block) (String) -> Bool = { [weak self] id in
            guard let self, self.isActive, self.menuActions.removeValue(forKey: id) != nil else { return false }
            self.menuConditions.removeValue(forKey: id)
            self.menu.removeAll(where: { $0.itemId == id })
            self.publish()
            return true
        }
        let encode: @convention(block) (String) -> String? = { value in
            guard value.utf16.count <= Self.payloadLimit else { return nil }
            let scalars = value.unicodeScalars
            guard scalars.allSatisfy({ $0.value <= 255 }) else { return nil }
            return Data(scalars.map { UInt8($0.value) }).base64EncodedString()
        }
        let decode: @convention(block) (String) -> String? = { value in
            guard value.utf8.count <= Self.payloadLimit, let data = Data(base64Encoded: value) else { return nil }
            return String(String.UnicodeScalarView(data.map { UnicodeScalar($0) }))
        }
        let metadata = RGJSONValue.object([
            "id": .string(self.record.metadata.id), "name": .string(self.record.metadata.name), "version": .string(self.record.metadata.version),
            "author": .string(self.record.metadata.author), "description": .string(self.record.metadata.description),
            "permissions": .array(self.grants.map(\.rawValue).sorted().map(RGJSONValue.string))
        ]).foundationObject
        context.objectForKeyedSubscript("__rgBuildBridge")?.call(withArguments: [host, access, log, uuid, setTimer, clearTimer, addHook, addMenu, removeMenu, encode, decode, metadata])
    }
}
