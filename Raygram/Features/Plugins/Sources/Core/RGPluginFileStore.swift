import Foundation

/// Per-plugin sandbox for small files. All paths are relative, stay below one
/// plugin directory, and disappear when the plugin is removed.
struct RGPluginFileStore {
    static let maxFileBytes = 2 * 1024 * 1024
    static let maxMediaBytes = 25 * 1024 * 1024
    static let maxListEntries = 512

    let rootDirectory: URL

    init(paths: RGPluginPaths, pluginId: String) {
        self.rootDirectory = URL(fileURLWithPath: paths.pluginFilesDirectory(pluginId: pluginId), isDirectory: true)
        try? FileManager.default.createDirectory(at: self.rootDirectory, withIntermediateDirectories: true)
    }

    private func resolve(_ path: String, allowRoot: Bool = false) -> URL? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "." {
            return allowRoot ? self.rootDirectory : nil
        }
        guard !trimmed.hasPrefix("/"), !trimmed.contains("\0") else { return nil }
        let parts = trimmed.split(separator: "/", omittingEmptySubsequences: true)
        guard !parts.isEmpty, parts.allSatisfy({ $0 != "." && $0 != ".." && $0.utf8.count <= 255 }) else { return nil }
        let candidate = self.rootDirectory.appendingPathComponent(parts.joined(separator: "/")).standardizedFileURL
        let rootPath = self.rootDirectory.standardizedFileURL.path
        let candidatePath = candidate.path
        guard candidatePath.hasPrefix(rootPath + "/") else { return nil }
        return candidate
    }

    private func ensureParent(_ url: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            return true
        } catch {
            return false
        }
    }

    func readText(_ path: String) -> String? {
        guard let url = self.resolve(path), let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attributes[.size] as? NSNumber)?.intValue, size <= Self.maxFileBytes,
              let data = try? Data(contentsOf: url) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func writeText(_ path: String, text: String) -> Bool {
        guard let url = self.resolve(path), let data = text.data(using: .utf8), data.count <= Self.maxFileBytes else { return false }
        if FileManager.default.fileExists(atPath: url.path), let values = try? url.resourceValues(forKeys: [.isDirectoryKey]), values.isDirectory == true {
            return false
        }
        guard self.ensureParent(url) else { return false }
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    func readData(_ path: String) -> Data? {
        guard let url = self.resolve(path), let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attributes[.size] as? NSNumber)?.intValue, size <= Self.maxFileBytes,
              let data = try? Data(contentsOf: url) else { return nil }
        return data
    }

    /// Media attachments may be larger than ordinary plugin text/binary files, but stay bounded.
    func readMediaData(_ path: String) -> Data? {
        guard let url = self.resolve(path), let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attributes[.size] as? NSNumber)?.intValue, size > 0, size <= Self.maxMediaBytes,
              let data = try? Data(contentsOf: url) else { return nil }
        return data
    }

    /// Imports a document picked by the user into the plugin sandbox. The destination is validated
    /// like every other sandbox path; callers choose a unique relative name.
    func importFile(from source: URL, to path: String, maxBytes: Int = RGPluginFileStore.maxMediaBytes) -> Int? {
        guard let url = self.resolve(path) else { return nil }
        let values = try? source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values?.isRegularFile == true else { return nil }
        if let size = values?.fileSize, size > maxBytes || size <= 0 { return nil }
        guard let data = try? Data(contentsOf: source), !data.isEmpty, data.count <= maxBytes else { return nil }
        guard self.ensureParent(url) else { return nil }
        do {
            try data.write(to: url, options: .atomic)
            return data.count
        } catch {
            return nil
        }
    }

    func readBase64(_ path: String) -> String? {
        guard let url = self.resolve(path), let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attributes[.size] as? NSNumber)?.intValue, size <= Self.maxFileBytes,
              let data = try? Data(contentsOf: url) else { return nil }
        return data.base64EncodedString()
    }

    func writeBase64(_ path: String, base64: String) -> Bool {
        guard let url = self.resolve(path), let data = Data(base64Encoded: base64), data.count <= Self.maxFileBytes else { return false }
        if FileManager.default.fileExists(atPath: url.path), let values = try? url.resourceValues(forKeys: [.isDirectoryKey]), values.isDirectory == true {
            return false
        }
        guard self.ensureParent(url) else { return false }
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    func list(_ path: String) -> [[String: RGJSONValue]]? {
        guard let url = self.resolve(path, allowRoot: true) else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else { return nil }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: url.path) else { return nil }
        var result: [[String: RGJSONValue]] = []
        for name in names.sorted().prefix(Self.maxListEntries) {
            let child = url.appendingPathComponent(name)
            let values = try? child.resourceValues(forKeys: [.isDirectoryKey])
            result.append(["name": .string(name), "isDir": .bool(values?.isDirectory == true)])
        }
        return result
    }

    func remove(_ path: String) -> Bool {
        guard let url = self.resolve(path) else { return false }
        do {
            try FileManager.default.removeItem(at: url)
            return true
        } catch {
            return false
        }
    }

    func exists(_ path: String) -> Bool {
        guard let url = self.resolve(path) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    func fileURL(_ path: String) -> URL? {
        return self.resolve(path)
    }

    func mkdir(_ path: String) -> Bool {
        guard let url = self.resolve(path, allowRoot: true) else { return false }
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) {
            return isDirectory.boolValue
        }
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return true
        } catch {
            return false
        }
    }
}
