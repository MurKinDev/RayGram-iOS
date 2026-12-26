import Foundation
import Security

/// Generic per-plugin secret storage for API tokens and similar credentials.
/// Values live in the device-only Keychain, not in manifests, settings JSON or logs.
/// Plugins with the `secrets` grant can read and write their own namespace only.
enum RGPluginSecretStore {
    private static let service = "org.raygram.plugins.secrets"
    private static let lock = NSLock()
    private static let maxPayloadBytes = 64 * 1024

    private static func load(pluginID: String) -> [String: String] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: self.service,
            kSecAttrAccount as String: pluginID,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let values = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return values
    }

    @discardableResult
    private static func save(_ values: [String: String], pluginID: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: self.service,
            kSecAttrAccount as String: pluginID
        ]
        if values.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        guard let data = try? JSONEncoder().encode(values), data.count <= Self.maxPayloadBytes else { return false }
        let attributes: [String: Any] = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var added = query
            added.merge(attributes) { _, new in new }
            return SecItemAdd(added as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }

    static func get(pluginID: String, key: String) -> String? {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.load(pluginID: pluginID)[key]
    }

    @discardableResult
    static func set(pluginID: String, key: String, value: String?) -> Bool {
        guard !key.isEmpty, key.utf8.count <= 128, (value?.utf8.count ?? 0) <= 16_384 else { return false }
        self.lock.lock()
        defer { self.lock.unlock() }
        var values = self.load(pluginID: pluginID)
        if let value {
            values[key] = value
        } else {
            values.removeValue(forKey: key)
        }
        return self.save(values, pluginID: pluginID)
    }

    @discardableResult
    static func clear(pluginID: String) -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: self.service,
            kSecAttrAccount as String: pluginID
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}
