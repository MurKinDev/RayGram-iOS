import Foundation

/// Resolves all file system locations for the plugin engine under a root directory
/// (`<appGroup>/raygram/plugins` in the app, or a temp directory in unit tests).
public struct RGPluginPaths: Equatable {
    public let rootDirectory: String

    public init(rootDirectory: String) {
        self.rootDirectory = rootDirectory
    }

    public var scriptsDirectory: String {
        return (self.rootDirectory as NSString).appendingPathComponent("scripts")
    }

    public var dataDirectory: String {
        return (self.rootDirectory as NSString).appendingPathComponent("data")
    }

    public var filesDirectory: String {
        return (self.rootDirectory as NSString).appendingPathComponent("files")
    }

    public var manifestFilePath: String {
        return (self.rootDirectory as NSString).appendingPathComponent("manifest.json")
    }

    public var settingsFilePath: String {
        return (self.rootDirectory as NSString).appendingPathComponent("settings.json")
    }

    public var bootMarkerFilePath: String {
        return (self.rootDirectory as NSString).appendingPathComponent(".booting")
    }

    public func scriptFilePath(forFileName fileName: String) -> String {
        return (self.scriptsDirectory as NSString).appendingPathComponent(fileName)
    }

    public func pluginDataFilePath(pluginId: String) -> String {
        let safeId = RGPluginMetadataParser.sanitizeId(pluginId)
        return (self.dataDirectory as NSString).appendingPathComponent("\(safeId).json")
    }

    public func pluginFilesDirectory(pluginId: String) -> String {
        let safeId = RGPluginMetadataParser.sanitizeId(pluginId)
        return (self.filesDirectory as NSString).appendingPathComponent(safeId)
    }

    public func ensureDirectoriesExist() throws {
        let fm = FileManager.default
        try fm.createDirectory(atPath: self.rootDirectory, withIntermediateDirectories: true, attributes: nil)
        try fm.createDirectory(atPath: self.scriptsDirectory, withIntermediateDirectories: true, attributes: nil)
        try fm.createDirectory(atPath: self.dataDirectory, withIntermediateDirectories: true, attributes: nil)
        try fm.createDirectory(atPath: self.filesDirectory, withIntermediateDirectories: true, attributes: nil)
    }
}
