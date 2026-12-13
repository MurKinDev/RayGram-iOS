import Foundation

/// Thread-safe in-memory ring buffer storing per-plugin console logs and runtime errors.
public final class RGPluginLogStore {
    public static let perPluginCapacity = 250

    private let lock = NSLock()
    private var logsByPlugin: [String: [RGPluginLogEntry]] = [:]
    private var listeners: [UUID: (String) -> Void] = [:]

    public init() {
    }

    public func append(pluginId: String, level: RGPluginLogLevel, message: String) {
        let entry = RGPluginLogEntry(level: level, pluginId: pluginId, message: message)
        let callbacks: [(String) -> Void]

        self.lock.lock()
        var list = self.logsByPlugin[pluginId] ?? []
        list.append(entry)
        if list.count > RGPluginLogStore.perPluginCapacity {
            list.removeFirst(list.count - RGPluginLogStore.perPluginCapacity)
        }
        self.logsByPlugin[pluginId] = list
        callbacks = Array(self.listeners.values)
        self.lock.unlock()

        for cb in callbacks {
            cb(pluginId)
        }
    }

    public func entries(for pluginId: String) -> [RGPluginLogEntry] {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.logsByPlugin[pluginId] ?? []
    }

    public func count(for pluginId: String) -> Int {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.logsByPlugin[pluginId]?.count ?? 0
    }

    public func clear(pluginId: String) {
        let callbacks: [(String) -> Void]
        self.lock.lock()
        self.logsByPlugin.removeValue(forKey: pluginId)
        callbacks = Array(self.listeners.values)
        self.lock.unlock()

        for cb in callbacks {
            cb(pluginId)
        }
    }

    public func clearAll() {
        let callbacks: [(String) -> Void]
        let keys: [String]
        self.lock.lock()
        keys = Array(self.logsByPlugin.keys)
        self.logsByPlugin.removeAll()
        callbacks = Array(self.listeners.values)
        self.lock.unlock()

        for key in keys {
            for cb in callbacks {
                cb(key)
            }
        }
    }

    @discardableResult
    public func addObserver(_ observer: @escaping (String) -> Void) -> UUID {
        let id = UUID()
        self.lock.lock()
        self.listeners[id] = observer
        self.lock.unlock()
        return id
    }

    public func removeObserver(_ id: UUID) {
        self.lock.lock()
        self.listeners.removeValue(forKey: id)
        self.lock.unlock()
    }
}
