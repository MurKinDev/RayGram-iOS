import Foundation
import CoreFoundation

/// Plain-text plugin formats. Generic .py and .js files require manual import.
public enum RGPluginFileFormats {
    public static let primaryExtension = "rgplug"
    // Legacy exteraGram `.plugin` and generic `.py` require an explicit ID.
    static let pythonExtensions: Set<String> = ["plugin", "py"]
    public static let acceptedExtensions = pythonExtensions.union(["rgplug", "rgplugin", "js"])

    public static func isSupportedFileName(_ fileName: String) -> Bool {
        let lower = fileName.lowercased()
        if lower.hasSuffix(".rg.js") {
            return true
        }
        let ext = (lower as NSString).pathExtension
        return RGPluginFileFormats.acceptedExtensions.contains(ext)
    }

    public static func isAutoDetectedChatFileName(_ fileName: String) -> Bool {
        let lower = fileName.lowercased()
        return lower.hasSuffix(".rgplug") || lower.hasSuffix(".rgplugin") || lower.hasSuffix(".rg.js")
            || lower.hasSuffix(".plugin")
    }
}

/// Static metadata declared in a plugin's header comments or exported manifest.
public struct RGPluginMetadata: Codable, Equatable {
    public enum Language: String, Codable {
        case javascript, python
    }

    // Manifests written before Python support have no language field.
    public var language: Language?
    var isPython: Bool { self.language == .python }
    var scriptExtension: String { RGPluginFileFormats.primaryExtension }
    public let id: String
    public var name: String
    public var version: String
    public var author: String
    public var description: String
    public var minAppVersion: String?
    public var icon: String?
    public var permissions: [String]

    public init(
        id: String,
        name: String,
        version: String = "1.0.0",
        author: String = "",
        description: String = "",
        minAppVersion: String? = nil,
        icon: String? = nil,
        permissions: [String] = [],
        language: Language? = nil
    ) {
        self.language = language
        self.id = id
        self.name = name
        self.version = version
        self.author = author
        self.description = description
        self.minAppVersion = minAppVersion
        self.icon = icon
        self.permissions = permissions
    }
}

/// Persisted metadata for an installed plugin in `manifest.json`.
public struct RGPluginRecord: Codable, Equatable {
    public var metadata: RGPluginMetadata
    public var fileName: String
    public var enabled: Bool
    public var installedAt: TimeInterval
    public var updatedAt: TimeInterval
    public var sourceUrl: String?

    public init(
        metadata: RGPluginMetadata,
        fileName: String,
        enabled: Bool = true,
        installedAt: TimeInterval = Date().timeIntervalSince1970,
        updatedAt: TimeInterval = Date().timeIntervalSince1970,
        sourceUrl: String? = nil
    ) {
        self.metadata = metadata
        self.fileName = fileName
        self.enabled = enabled
        self.installedAt = installedAt
        self.updatedAt = updatedAt
        self.sourceUrl = sourceUrl
    }
}

public enum RGPluginRuntimeState: Equatable {
    case disabled
    case loaded
    case error(String)

    public var isLoaded: Bool {
        if case .loaded = self {
            return true
        }
        return false
    }

    public var errorMessage: String? {
        if case let .error(message) = self {
            return message
        }
        return nil
    }
}

public struct RGPluginSnapshot: Equatable {
    public let record: RGPluginRecord
    public let state: RGPluginRuntimeState
    public let settingsCount: Int
    public let hookCount: Int
    public let menuItemCount: Int
    public let logCount: Int

    public var id: String {
        return self.record.metadata.id
    }

    public init(
        record: RGPluginRecord,
        state: RGPluginRuntimeState,
        settingsCount: Int = 0,
        hookCount: Int = 0,
        menuItemCount: Int = 0,
        logCount: Int = 0
    ) {
        self.record = record
        self.state = state
        self.settingsCount = settingsCount
        self.hookCount = hookCount
        self.menuItemCount = menuItemCount
        self.logCount = logCount
    }
}

// MARK: - Logs

public enum RGPluginLogLevel: String, Codable, Equatable {
    case debug
    case info
    case warn
    case error
}

public struct RGPluginLogEntry: Equatable, Identifiable {
    public let id: String
    public let timestamp: TimeInterval
    public let level: RGPluginLogLevel
    public let pluginId: String
    public let message: String

    public init(id: String = UUID().uuidString, timestamp: TimeInterval = Date().timeIntervalSince1970, level: RGPluginLogLevel, pluginId: String, message: String) {
        self.id = id
        self.timestamp = timestamp
        self.level = level
        self.pluginId = pluginId
        self.message = message
    }
}

// MARK: - JSON Value

/// Type-safe JSON value stored for plugin settings and arbitrary plugin storage.
public enum RGJSONValue: Codable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([RGJSONValue])
    case object([String: RGJSONValue])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([RGJSONValue].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: RGJSONValue].self) {
            self = .object(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null:
            try container.encodeNil()
        case let .bool(value):
            try container.encode(value)
        case let .number(value):
            try container.encode(value)
        case let .string(value):
            try container.encode(value)
        case let .array(value):
            try container.encode(value)
        case let .object(value):
            try container.encode(value)
        }
    }

    public var boolValue: Bool? {
        if case let .bool(value) = self { return value }
        return nil
    }

    public var intValue: Int? {
        if case let .number(value) = self { return Int(exactly: value) }
        return nil
    }

    public var doubleValue: Double? {
        if case let .number(value) = self { return value }
        return nil
    }

    public var stringValue: String? {
        if case let .string(value) = self { return value }
        return nil
    }

    public var foundationObject: Any {
        switch self {
        case .null:
            return NSNull()
        case let .bool(value):
            return NSNumber(value: value)
        case let .number(value):
            return NSNumber(value: value)
        case let .string(value):
            return value
        case let .array(items):
            return items.map { $0.foundationObject }
        case let .object(dict):
            var result: [String: Any] = [:]
            result.reserveCapacity(dict.count)
            for (k, v) in dict {
                result[k] = v.foundationObject
            }
            return result
        }
    }

    public static func from(foundation value: Any?) -> RGJSONValue {
        guard let value else {
            return .null
        }
        if value is NSNull {
            return .null
        }
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return .bool(number.boolValue)
            }
            return .number(number.doubleValue)
        }
        if let str = value as? String {
            return .string(str)
        }
        if let boolVal = value as? Bool {
            return .bool(boolVal)
        }
        if let intVal = value as? Int {
            return .number(Double(intVal))
        }
        if let dblVal = value as? Double {
            return .number(dblVal)
        }
        if let array = value as? [Any] {
            return .array(array.map { RGJSONValue.from(foundation: $0) })
        }
        if let dict = value as? [String: Any] {
            var mapped: [String: RGJSONValue] = [:]
            for (k, v) in dict {
                mapped[k] = RGJSONValue.from(foundation: v)
            }
            return .object(mapped)
        }
        return .string(String(describing: value))
    }
}

// MARK: - Declarative Settings Schema

public enum RGPluginSettingType: String, Equatable {
    case header
    case `switch`
    case selector
    case input
    case editText
    case text
    case divider
}

public struct RGPluginSettingDescriptor: Equatable {
    public let id: String
    public let type: RGPluginSettingType
    public let key: String?
    public let title: String
    public let subtitle: String?
    public let icon: String?
    public let defaultValue: RGJSONValue?
    public let items: [String]
    public let hint: String?
    public let multiline: Bool
    public let maxLength: Int
    public let accent: Bool
    public let destructive: Bool
    public let hasOnClick: Bool
    public let hasOnChange: Bool
    public let hasSubScreen: Bool

    public init(
        id: String,
        type: RGPluginSettingType,
        key: String? = nil,
        title: String = "",
        subtitle: String? = nil,
        icon: String? = nil,
        defaultValue: RGJSONValue? = nil,
        items: [String] = [],
        hint: String? = nil,
        multiline: Bool = false,
        maxLength: Int = 512,
        accent: Bool = false,
        destructive: Bool = false,
        hasOnClick: Bool = false,
        hasOnChange: Bool = false,
        hasSubScreen: Bool = false
    ) {
        self.id = id
        self.type = type
        self.key = key
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.defaultValue = defaultValue
        self.items = items
        self.hint = hint
        self.multiline = multiline
        self.maxLength = maxLength
        self.accent = accent
        self.destructive = destructive
        self.hasOnClick = hasOnClick
        self.hasOnChange = hasOnChange
        self.hasSubScreen = hasSubScreen
    }
}

// MARK: - Menu Registrations

public enum RGPluginMenuLocation: String, Equatable {
    case messageContextMenu
    case chatActionMenu
    case sendMenu
    case mainMenu
    case drawerMenu
}

public enum RGPluginMessageMenuPosition: String, Equatable {
    case top
    case bottom
    case submenu
}

public struct RGPluginMenuItemDescriptor: Equatable {
    public let pluginId: String
    public let itemId: String
    public let location: RGPluginMenuLocation
    public let position: RGPluginMessageMenuPosition
    public let text: String
    public let subtext: String?
    public let icon: String?
    public let destructive: Bool
    public let priority: Int
    public let hasCondition: Bool

    public init(
        pluginId: String,
        itemId: String,
        location: RGPluginMenuLocation,
        position: RGPluginMessageMenuPosition = .submenu,
        text: String,
        subtext: String? = nil,
        icon: String? = nil,
        destructive: Bool = false,
        priority: Int = 0,
        hasCondition: Bool = false
    ) {
        self.pluginId = pluginId
        self.itemId = itemId
        self.location = location
        self.position = position
        self.text = text
        self.subtext = subtext
        self.icon = icon
        self.destructive = destructive
        self.priority = priority
        self.hasCondition = hasCondition
    }
}

// MARK: - Hook Payloads & Results

public enum RGPluginAppEvent: String {
    case start
    case active
    case resignActive
    case background
    case stop
}

public enum RGPluginHookKind: String, CaseIterable {
    case willSendText
    case sendMessage
    case incomingMessage
    case messageEdited
    case messageDeleted
    case messageDecoration
    case appEvent
    case screenshot
}

public struct RGPluginTextEntityPayload: Equatable {
    public let start: Int
    public let end: Int
    public let type: String
    public let url: String?
    public let language: String?
    public let userId: Int64?

    public init(start: Int, end: Int, type: String, url: String? = nil, language: String? = nil, userId: Int64? = nil) {
        self.start = start
        self.end = end
        self.type = type
        self.url = url
        self.language = language
        self.userId = userId
    }

    public func toDictionary() -> [String: Any] {
        var dict: [String: Any] = [
            "start": self.start,
            "end": self.end,
            "type": self.type
        ]
        if let url = self.url {
            dict["url"] = url
        }
        if let language = self.language {
            dict["language"] = language
        }
        if let userId = self.userId {
            dict["userId"] = NSNumber(value: userId)
        }
        return dict
    }
}

public struct RGPluginOutgoingTextResult: Equatable {
    public var cancel: Bool
    public var text: String?
    public var entities: [RGPluginTextEntityPayload]?
    public var parseMode: String?

    public init(cancel: Bool = false, text: String? = nil, entities: [RGPluginTextEntityPayload]? = nil, parseMode: String? = nil) {
        self.cancel = cancel
        self.text = text
        self.entities = entities
        self.parseMode = parseMode
    }
}

public struct RGPluginMessageDecorationResult: Equatable {
    public var alpha: Double?
    public var statusPrefix: String?
    public var textOverride: String?
    public var footnote: String?
    public var footnoteAlpha: Double?
    public var revealsSpoilers: Bool?
    public var hidesViaBot: Bool?

    public init(
        alpha: Double? = nil,
        statusPrefix: String? = nil,
        textOverride: String? = nil,
        footnote: String? = nil,
        footnoteAlpha: Double? = nil,
        revealsSpoilers: Bool? = nil,
        hidesViaBot: Bool? = nil
    ) {
        self.alpha = alpha
        self.statusPrefix = statusPrefix
        self.textOverride = textOverride
        self.footnote = footnote
        self.footnoteAlpha = footnoteAlpha
        self.revealsSpoilers = revealsSpoilers
        self.hidesViaBot = hidesViaBot
    }
}

// MARK: - Host Bridge Protocols (for clean Core / UI / TelegramCore separation & testing)

public struct RGPluginHTTPRequest {
    public let url: URL
    public let method: String
    public let headers: [String: String]
    public let body: Data?
    public let timeoutSeconds: TimeInterval

    public init(url: URL, method: String = "GET", headers: [String: String] = [:], body: Data? = nil, timeoutSeconds: TimeInterval = 30.0) {
        self.url = url
        self.method = method
        self.headers = headers
        self.body = body
        self.timeoutSeconds = timeoutSeconds
    }
}

public struct RGPluginHTTPResponse {
    public let status: Int
    public let statusText: String
    public let headers: [String: String]
    public let body: Data

    public init(status: Int, statusText: String = "", headers: [String: String] = [:], body: Data = Data()) {
        self.status = status
        self.statusText = statusText
        self.headers = headers
        self.body = body
    }
}

public protocol RGPluginHTTPTransport: AnyObject {
    func send(_ request: RGPluginHTTPRequest, completion: @escaping (Result<RGPluginHTTPResponse, Error>) -> Void)
}

public struct RGPluginAlertButton {
    public let id: String
    public let title: String
    public let style: String // "default" | "cancel" | "destructive"

    public init(id: String, title: String, style: String = "default") {
        self.id = id
        self.title = title
        self.style = style
    }
}

public protocol RGPluginUIHost: AnyObject {
    func showBulletin(text: String)
    func showAlert(title: String?, message: String, buttons: [RGPluginAlertButton], completion: @escaping (String?) -> Void)
    func showPrompt(title: String?, message: String?, defaultValue: String, placeholder: String, confirmText: String?, cancelText: String?, completion: @escaping (String?) -> Void)
    func showActionSheet(title: String?, items: [RGPluginAlertButton], completion: @escaping (String?) -> Void)
    func copyToClipboard(_ text: String)
    func openURL(_ url: String)
    func openChat(peerIdOrUsername: String)
    func replaceComposerText(_ text: String, parseMode: String?) -> Bool
    func redrawAllMessages()
    func redrawMessage(peerId: Int64, namespace: Int32, id: Int32)
    func requestPluginSettingsReload(pluginId: String)
}

public protocol RGPluginTelegramHost: AnyObject {
    func getSelectedAccountId() -> Int64
    func getSelfPeer(completion: @escaping ([String: Any]?) -> Void)
    func getPeer(peerId: Int64, completion: @escaping ([String: Any]?) -> Void)
    func resolveUsername(_ username: String, completion: @escaping ([String: Any]?) -> Void)
    func getMessage(peerId: Int64, namespace: Int32, id: Int32, completion: @escaping ([String: Any]?) -> Void)
    func sendMessage(peerId: Int64, text: String, options: [String: Any], completion: @escaping (Result<[[String: Any]], Error>) -> Void)
    func editMessage(peerId: Int64, namespace: Int32, id: Int32, text: String, options: [String: Any], completion: @escaping (Result<Bool, Error>) -> Void)
    func deleteMessages(peerId: Int64, messageIds: [[String: Any]], forEveryone: Bool, completion: @escaping (Result<Bool, Error>) -> Void)
    func exportMessageLink(peerId: Int64, namespace: Int32, id: Int32, completion: @escaping (String?) -> Void)
    func parseMarkdown(_ text: String) -> (text: String, entities: [RGPluginTextEntityPayload])
}
