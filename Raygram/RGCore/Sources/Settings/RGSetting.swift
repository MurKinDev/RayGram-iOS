import Foundation
import SwiftSignalKit

/// Where a non-account setting is stored.
/// - `global`: `<appGroup>/raygram/settings/global.json`, read by the app only.
/// - `appGroup`: `<appGroup>/raygram/settings/shared.json`, small, read by the app and the
///   extensions (declare such settings in RGFeaturesShared with `.extensions`).
/// Account-scoped settings are `RGAccountSetting`.
public enum RGSettingScope: Equatable {
    case global
    case appGroup
}

public struct RGSettingFlags: OptionSet {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    /// Secrets, hashes, tokens and internal state: never exported, imported or reset by
    /// "Reset all". The owning feature manages them.
    public static let noExport = RGSettingFlags(rawValue: 1 << 0)
    /// Read by the notification service / share extensions. Requires `.appGroup` scope or an
    /// account setting, and a declaration in RGFeaturesShared (linked into the extensions).
    public static let extensions = RGSettingFlags(rawValue: 1 << 1)
    /// The menu shows the localized "Restart required" footer after a change.
    public static let requiresRestart = RGSettingFlags(rawValue: 1 << 2)
}

/// What the store needs from any setting, without knowing its value type.
protocol RGAnySettingDescriptor: AnyObject {
    var key: String { get }
    var storageKind: RGSettingStorageKind { get }
    var flags: RGSettingFlags { get }

    /// Applies a stored JSON fragment (`nil`: absent, read the default). True when the value changed.
    func applyStored(_ fragment: Data?, account: RGAccountID?) -> Bool
    /// The value to write, or nil when it equals the default (the key is then dropped from the file).
    func storageFragment(account: RGAccountID?) -> Data?
    /// The current value, always encoded (export, diff display).
    func currentFragment(account: RGAccountID?) -> Data?
    /// Decodes an imported fragment; nil when it does not fit the type.
    func importCandidate(_ fragment: Data, account: RGAccountID?) -> RGSettingImportCandidate?
    /// Writes through the normal path (signals, persistence).
    func applyImported(_ fragment: Data, account: RGAccountID?)
    func resetValue(account: RGAccountID?)
    func dropAccount(_ account: RGAccountID)
    #if DEBUG
    var debugWasRead: Bool { get }
    #endif
}

enum RGSettingStorageKind: Equatable {
    case global
    case appGroup
    case account
}

struct RGSettingImportCandidate {
    let isChange: Bool
    let oldText: String
    let newText: String
    let canonicalFragment: Data
}

/// A global or App Group setting.
///
/// Declare it once, as a `static let` in the feature's enum, and touch every declaration from the
/// module's `register()` so the registry knows it before export, search and migrations:
///
///     enum RayModeSettings {
///         static let hideReadReceipts = RGSetting<Bool>("rayMode.hideReadReceipts", default: false)
///     }
///
/// `value` is the hot path: an uncontended lock and a copy of the value.
public final class RGSetting<Value: RGSettingValue> {
    public let key: String
    public let defaultValue: Value
    public let scope: RGSettingScope
    public let flags: RGSettingFlags

    let cell: RGValueCell<Value>

    public init(_ key: String, default defaultValue: Value, scope: RGSettingScope = .global, flags: RGSettingFlags = []) {
        self.key = key
        self.defaultValue = defaultValue
        self.scope = scope
        self.flags = flags
        self.cell = RGValueCell(defaultValue)

        assert(RGSettingsStore.isValidKey(key), "Setting key must be <feature>.<key> in camelCase: \(key)")
        assert(!flags.contains(.extensions) || scope == .appGroup, "\(key): .extensions needs scope .appGroup")
        RGSettingsStore.shared.register(self)
    }

    /// Current value. Safe on any thread; the hot path.
    public var value: Value {
        #if DEBUG
        if RGSettingsStore.debugIsExtensionProcess && !self.flags.contains(.extensions) {
            RGSettingsStore.shared.debugNoteExtensionRead(key: self.key)
        }
        return self.cell.currentMarkingRead
        #else
        return self.cell.current
        #endif
    }

    public func set(_ value: Value) {
        guard RGSettingsStore.shared.canWrite(key: self.key) else {
            return
        }
        if self.cell.update(value) {
            RGSettingsStore.shared.didChange(self, account: nil)
        }
    }

    public func reset() {
        self.set(self.defaultValue)
    }

    public var isDefault: Bool {
        return self.cell.current == self.defaultValue
    }

    /// The current value first, then every distinct change. Delivered on the writer's thread.
    public var signal: Signal<Value, NoError> {
        return self.cell.signal()
    }
}

extension RGSetting: RGAnySettingDescriptor {
    var storageKind: RGSettingStorageKind {
        switch self.scope {
        case .global:
            return .global
        case .appGroup:
            return .appGroup
        }
    }

    func applyStored(_ fragment: Data?, account: RGAccountID?) -> Bool {
        return self.cell.update(RGSettingDecoding.value(fragment, default: self.defaultValue, key: self.key))
    }

    func storageFragment(account: RGAccountID?) -> Data? {
        let current = self.cell.current
        if current == self.defaultValue {
            return nil
        }
        return RGSettingCodec.encode(current)
    }

    func currentFragment(account: RGAccountID?) -> Data? {
        return RGSettingCodec.encode(self.cell.current)
    }

    func importCandidate(_ fragment: Data, account: RGAccountID?) -> RGSettingImportCandidate? {
        return RGSettingDecoding.importCandidate(fragment, current: self.cell.current)
    }

    func applyImported(_ fragment: Data, account: RGAccountID?) {
        guard let value = RGSettingCodec.decode(Value.self, from: fragment) else {
            return
        }
        self.set(value)
    }

    func resetValue(account: RGAccountID?) {
        self.reset()
    }

    func dropAccount(_ account: RGAccountID) {
    }

    #if DEBUG
    var debugWasRead: Bool {
        return self.cell.debugWasRead
    }
    #endif
}

/// A setting with one value per Telegram account, stored in the account's own directory
/// (`<account.basePath>/raygram/settings.json`), so it leaves together with the account.
/// Exceptions, archives, bookmarks and per-account substitutions belong here.
public final class RGAccountSetting<Value: RGSettingValue> {
    public let key: String
    public let defaultValue: Value
    public let flags: RGSettingFlags

    let cell: RGAccountValueCell<Value>

    public init(_ key: String, default defaultValue: Value, flags: RGSettingFlags = []) {
        self.key = key
        self.defaultValue = defaultValue
        self.flags = flags
        self.cell = RGAccountValueCell(defaultValue: defaultValue)

        assert(RGSettingsStore.isValidKey(key), "Setting key must be <feature>.<key> in camelCase: \(key)")
        RGSettingsStore.shared.register(self)
    }

    /// Value for an account; the default for accounts that are not registered. The hot path.
    public func value(for account: RGAccountID) -> Value {
        #if DEBUG
        if RGSettingsStore.debugIsExtensionProcess && !self.flags.contains(.extensions) {
            RGSettingsStore.shared.debugNoteExtensionRead(key: self.key)
        }
        return self.cell.currentMarkingRead(for: account)
        #else
        return self.cell.current(for: account)
        #endif
    }

    public func set(_ value: Value, for account: RGAccountID) {
        guard RGSettingsStore.shared.canWrite(key: self.key) else {
            return
        }
        guard RGSettingsStore.shared.isAccountRegistered(account) else {
            RGLog.warning("settings", "\(self.key): write for an account that is not registered")
            return
        }
        if self.cell.update(value, for: account) {
            RGSettingsStore.shared.didChange(self, account: account)
        }
    }

    public func reset(for account: RGAccountID) {
        self.set(self.defaultValue, for: account)
    }

    public func isDefault(for account: RGAccountID) -> Bool {
        return self.cell.current(for: account) == self.defaultValue
    }

    /// The account's current value first, then every distinct change.
    public func signal(for account: RGAccountID) -> Signal<Value, NoError> {
        return self.cell.signal(for: account)
    }
}

extension RGAccountSetting: RGAnySettingDescriptor {
    var storageKind: RGSettingStorageKind {
        return .account
    }

    func applyStored(_ fragment: Data?, account: RGAccountID?) -> Bool {
        guard let account = account else {
            return false
        }
        let value = RGSettingDecoding.value(fragment, default: self.defaultValue, key: self.key)
        return self.cell.update(value, for: account)
    }

    func storageFragment(account: RGAccountID?) -> Data? {
        guard let account = account else {
            return nil
        }
        let current = self.cell.current(for: account)
        if current == self.defaultValue {
            return nil
        }
        return RGSettingCodec.encode(current)
    }

    func currentFragment(account: RGAccountID?) -> Data? {
        guard let account = account else {
            return nil
        }
        return RGSettingCodec.encode(self.cell.current(for: account))
    }

    func importCandidate(_ fragment: Data, account: RGAccountID?) -> RGSettingImportCandidate? {
        guard let account = account else {
            return nil
        }
        return RGSettingDecoding.importCandidate(fragment, current: self.cell.current(for: account))
    }

    func applyImported(_ fragment: Data, account: RGAccountID?) {
        guard let account = account, let value = RGSettingCodec.decode(Value.self, from: fragment) else {
            return
        }
        self.set(value, for: account)
    }

    func resetValue(account: RGAccountID?) {
        guard let account = account else {
            return
        }
        self.reset(for: account)
    }

    func dropAccount(_ account: RGAccountID) {
        self.cell.update(nil, for: account)
    }

    #if DEBUG
    var debugWasRead: Bool {
        return self.cell.debugWasRead
    }
    #endif
}

enum RGSettingDecoding {
    static func value<Value: RGSettingValue>(_ fragment: Data?, default defaultValue: Value, key: String) -> Value {
        guard let fragment = fragment else {
            return defaultValue
        }
        if let value = RGSettingCodec.decode(Value.self, from: fragment) {
            return value
        }
        // A stored value of another type (the declaration changed): read the default. The stored
        // fragment stays in the file until the setting is written again.
        RGLog.warning("settings", "\(key): stored value does not match the declared type")
        return defaultValue
    }

    static func importCandidate<Value: RGSettingValue>(_ fragment: Data, current: Value) -> RGSettingImportCandidate? {
        guard let newValue = RGSettingCodec.decode(Value.self, from: fragment) else {
            return nil
        }
        guard let canonical = RGSettingCodec.encode(newValue) else {
            return nil
        }
        return RGSettingImportCandidate(
            isChange: newValue != current,
            oldText: RGSettingCodec.text(RGSettingCodec.encode(current)),
            newText: RGSettingCodec.text(canonical),
            canonicalFragment: canonical
        )
    }
}
