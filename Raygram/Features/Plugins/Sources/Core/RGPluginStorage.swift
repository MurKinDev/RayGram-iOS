import Foundation

enum RGPluginStorageError: LocalizedError {
    case duplicateFileName

    var errorDescription: String? {
        return "Another installed plugin uses the same ID on this device."
    }
}

public struct RGPluginManifest: Codable, Equatable {
    public var schemaVersion: Int
    public var safeMode: Bool
    public var plugins: [RGPluginRecord]

    public init(schemaVersion: Int = 1, safeMode: Bool = false, plugins: [RGPluginRecord] = []) {
        self.schemaVersion = schemaVersion
        self.safeMode = safeMode
        self.plugins = plugins
    }
}

/// Thread-safe, atomic file storage for plugin scripts, manifest, settings, per-plugin KV data,
/// and crash-recovery boot markers (Safe Mode).
public final class RGPluginStorage {
    public let paths: RGPluginPaths

    private let lock = NSLock()
    private var manifest = RGPluginManifest()
    private var settingsCache: [String: [String: RGJSONValue]] = [:]
    private var dataCache: [String: [String: RGJSONValue]] = [:]
    private var didLoad = false

    private let encoder: JSONEncoder = {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return enc
    }()

    private let decoder = JSONDecoder()

    public init(paths: RGPluginPaths) {
        self.paths = paths
    }

    public func bootstrap() {
        self.lock.lock()
        defer { self.lock.unlock() }
        if self.didLoad {
            return
        }
        try? self.paths.ensureDirectoriesExist()
        self.loadManifestLocked()
        self.loadSettingsLocked()
        self.didLoad = true
    }

    // MARK: - Boot Marker (Crash Guard / Safe Mode)

    /// Checks whether the previous launch crashed while loading plugins. If so, returns `true`.
    public func consumeCrashDuringBootMarker() -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        let fm = FileManager.default
        let exists = fm.fileExists(atPath: self.paths.bootMarkerFilePath)
        if exists {
            self.ensureLoadedLocked()
            self.manifest.safeMode = true
            if (try? self.writeManifestLocked(self.manifest)) != nil {
                try? fm.removeItem(atPath: self.paths.bootMarkerFilePath)
            }
        }
        return exists
    }

    @discardableResult
    public func beginBootMarker() -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        do {
            try self.paths.ensureDirectoriesExist()
            try self.writeAtomically(data: Data("\(Date().timeIntervalSince1970)".utf8), to: self.paths.bootMarkerFilePath)
            return true
        } catch {
            return false
        }
    }

    public func finishBootMarker() {
        self.lock.lock()
        defer { self.lock.unlock() }
        try? FileManager.default.removeItem(atPath: self.paths.bootMarkerFilePath)
    }

    // MARK: - Manifest & Scripts

    public var isSafeMode: Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.ensureLoadedLocked()
        return self.manifest.safeMode
    }

    public func setSafeMode(_ enabled: Bool) {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.ensureLoadedLocked()
        guard self.manifest.safeMode != enabled else {
            return
        }
        self.manifest.safeMode = enabled
        self.saveManifestLocked()
    }

    public func allRecords() -> [RGPluginRecord] {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.ensureLoadedLocked()
        return self.manifest.plugins
    }

    public func record(for pluginId: String) -> RGPluginRecord? {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.ensureLoadedLocked()
        return self.manifest.plugins.first(where: { $0.metadata.id == pluginId })
    }

    public func readCode(for pluginId: String) -> String? {
        self.lock.lock()
        self.ensureLoadedLocked()
        let fileName = self.manifest.plugins.first(where: { $0.metadata.id == pluginId })?.fileName
        self.lock.unlock()

        guard let fileName, fileName == (fileName as NSString).lastPathComponent, RGPluginFileFormats.isAutoDetectedChatFileName(fileName) else {
            return nil
        }
        let path = self.paths.scriptFilePath(forFileName: fileName)
        guard let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size]) as? NSNumber, size.intValue <= RGPluginMetadataParser.maxPluginBytes else {
            return nil
        }
        return try? String(contentsOfFile: path, encoding: .utf8)
    }

    @discardableResult
    public func savePlugin(metadata: RGPluginMetadata, code: String, enabled: Bool? = nil, sourceUrl: String? = nil) throws -> RGPluginRecord {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.ensureLoadedLocked()
        try self.paths.ensureDirectoriesExist()

        let id = metadata.id
        guard RGPluginMetadataParser.isValidId(id) else { throw RGPluginMetadataError.invalidId(id) }
        guard code.utf8.count <= RGPluginMetadataParser.maxPluginBytes else { throw RGPluginMetadataError.fileTooLarge }
        guard !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw RGPluginMetadataError.emptyCode }
        guard !self.manifest.plugins.contains(where: { $0.metadata.id != id && $0.metadata.id.lowercased() == id.lowercased() }) else {
            throw RGPluginStorageError.duplicateFileName
        }

        // A new script becomes visible only after the manifest commits. A failed update cannot
        // leave its new code executing with the old record's permission grant.
        let now = Date().timeIntervalSince1970
        let fileName = "\(id).\(UUID().uuidString).\(metadata.scriptExtension)"
        let scriptPath = self.paths.scriptFilePath(forFileName: fileName)
        let existing = self.manifest.plugins.first(where: { $0.metadata.id == id })
        let record = RGPluginRecord(metadata: metadata, fileName: fileName, enabled: enabled ?? false, installedAt: existing?.installedAt ?? now, updatedAt: now, sourceUrl: sourceUrl)
        var manifest = self.manifest
        if let index = manifest.plugins.firstIndex(where: { $0.metadata.id == id }) {
            manifest.plugins[index] = record
        } else {
            manifest.plugins.append(record)
        }
        try self.writeAtomically(data: Data(code.utf8), to: scriptPath)
        do {
            try self.writeManifestLocked(manifest)
        } catch {
            try? FileManager.default.removeItem(atPath: scriptPath)
            throw error
        }
        if let existing {
            try? FileManager.default.removeItem(atPath: self.paths.scriptFilePath(forFileName: existing.fileName))
        }
        return record
    }

    @discardableResult
    public func setPluginEnabled(_ pluginId: String, enabled: Bool) -> RGPluginRecord? {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.ensureLoadedLocked()
        guard let index = self.manifest.plugins.firstIndex(where: { $0.metadata.id == pluginId }) else {
            return nil
        }
        var manifest = self.manifest
        manifest.plugins[index].enabled = enabled
        do {
            try self.writeManifestLocked(manifest)
            return manifest.plugins[index]
        } catch {
            return nil
        }
    }

    public func deletePlugin(_ pluginId: String, clearSettings: Bool = true, clearData: Bool = true) {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.ensureLoadedLocked()

        if let index = self.manifest.plugins.firstIndex(where: { $0.metadata.id == pluginId }) {
            var manifest = self.manifest
            let record = manifest.plugins.remove(at: index)
            guard (try? self.writeManifestLocked(manifest)) != nil else { return }
            let scriptPath = self.paths.scriptFilePath(forFileName: record.fileName)
            try? FileManager.default.removeItem(atPath: scriptPath)
        }

        if clearSettings {
            if self.settingsCache.removeValue(forKey: pluginId) != nil {
                self.saveSettingsLocked()
            }
        }
        if clearData {
            self.dataCache.removeValue(forKey: pluginId)
            try? FileManager.default.removeItem(atPath: self.paths.pluginDataFilePath(pluginId: pluginId))
            try? FileManager.default.removeItem(atPath: self.paths.pluginFilesDirectory(pluginId: pluginId))
        }
    }

    // MARK: - Plugin Settings (`rg.settings`)

    public func getSetting(pluginId: String, key: String) -> RGJSONValue? {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.ensureLoadedLocked()
        return self.settingsCache[pluginId]?[key]
    }

    @discardableResult
    public func setSetting(pluginId: String, key: String, value: RGJSONValue?) -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.ensureLoadedLocked()
        var pluginSettings = self.settingsCache[pluginId] ?? [:]
        if let value, value != .null {
            guard key.utf8.count <= 128 else { return false }
            pluginSettings[key] = value
        } else {
            pluginSettings.removeValue(forKey: key)
        }
        guard pluginSettings.count <= 256, let data = try? self.encoder.encode(pluginSettings), data.count <= 512 * 1024 else { return false }
        var settings = self.settingsCache
        settings[pluginId] = pluginSettings.isEmpty ? nil : pluginSettings
        do {
            try self.writeAtomically(data: self.encoder.encode(settings), to: self.paths.settingsFilePath)
            self.settingsCache = settings
            return true
        } catch {
            return false
        }
    }

    public func allSettings(pluginId: String) -> [String: RGJSONValue] {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.ensureLoadedLocked()
        return self.settingsCache[pluginId] ?? [:]
    }

    public func clearSettings(pluginId: String) {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.ensureLoadedLocked()
        guard self.settingsCache.removeValue(forKey: pluginId) != nil else {
            return
        }
        self.saveSettingsLocked()
    }

    // MARK: - Plugin Arbitrary KV Storage (`rg.storage`)

    public func getStorageValue(pluginId: String, key: String) -> RGJSONValue? {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.ensurePluginDataLoadedLocked(pluginId: pluginId)
        return self.dataCache[pluginId]?[key]
    }

    @discardableResult
    public func setStorageValue(pluginId: String, key: String, value: RGJSONValue?) -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.ensurePluginDataLoadedLocked(pluginId: pluginId)
        var map = self.dataCache[pluginId] ?? [:]
        if let value, value != .null {
            guard key.utf8.count <= 128 else { return false }
            map[key] = value
        } else {
            map.removeValue(forKey: key)
        }
        guard map.count <= 1024, let data = try? self.encoder.encode(map), data.count <= 1024 * 1024 else { return false }
        do {
            try self.paths.ensureDirectoriesExist()
            try self.writeAtomically(data: data, to: self.paths.pluginDataFilePath(pluginId: pluginId))
            self.dataCache[pluginId] = map
            return true
        } catch {
            return false
        }
    }

    public func storageKeys(pluginId: String) -> [String] {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.ensurePluginDataLoadedLocked(pluginId: pluginId)
        return Array((self.dataCache[pluginId] ?? [:]).keys).sorted()
    }

    public func clearStorage(pluginId: String) {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.dataCache[pluginId] = [:]
        try? FileManager.default.removeItem(atPath: self.paths.pluginDataFilePath(pluginId: pluginId))
    }

    // MARK: - Private

    private func ensureLoadedLocked() {
        if !self.didLoad {
            try? self.paths.ensureDirectoriesExist()
            self.loadManifestLocked()
            self.loadSettingsLocked()
            self.didLoad = true
        }
    }

    private func loadManifestLocked() {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: self.paths.manifestFilePath)) else {
            self.manifest = RGPluginManifest()
            return
        }
        if var decoded = try? self.decoder.decode(RGPluginManifest.self, from: data) {
            var ids = Set<String>()
            decoded.plugins = decoded.plugins.filter { record in
                let id = record.metadata.id
                return RGPluginMetadataParser.isValidId(id) && record.fileName == (record.fileName as NSString).lastPathComponent && record.fileName.lowercased().hasSuffix("." + record.metadata.scriptExtension) && ids.insert(id.lowercased()).inserted
            }
            self.manifest = decoded
        } else {
            self.manifest = RGPluginManifest(safeMode: true)
        }
    }

    private func saveManifestLocked() {
        try? self.writeManifestLocked(self.manifest)
    }

    private func writeManifestLocked(_ manifest: RGPluginManifest) throws {
        try self.writeAtomically(data: self.encoder.encode(manifest), to: self.paths.manifestFilePath)
        self.manifest = manifest
    }

    private func loadSettingsLocked() {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: self.paths.settingsFilePath)) else {
            self.settingsCache = [:]
            return
        }
        if let decoded = try? self.decoder.decode([String: [String: RGJSONValue]].self, from: data) {
            self.settingsCache = decoded
        } else {
            self.settingsCache = [:]
        }
    }

    private func saveSettingsLocked() {
        guard let data = try? self.encoder.encode(self.settingsCache) else {
            return
        }
        try? self.writeAtomically(data: data, to: self.paths.settingsFilePath)
    }

    private func ensurePluginDataLoadedLocked(pluginId: String) {
        if self.dataCache[pluginId] != nil {
            return
        }
        let path = self.paths.pluginDataFilePath(pluginId: pluginId)
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let decoded = try? self.decoder.decode([String: RGJSONValue].self, from: data) else {
            self.dataCache[pluginId] = [:]
            return
        }
        self.dataCache[pluginId] = decoded
    }

    private func writeAtomically(data: Data, to targetPath: String) throws {
        try data.write(to: URL(fileURLWithPath: targetPath), options: .atomic)
    }
}
