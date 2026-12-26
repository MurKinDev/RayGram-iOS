import Foundation
import Security
import CryptoKit
import RayContracts

public enum RayKeychainError: Error, Equatable, Sendable {
    /// The database file exists but its key is absent: never generate a new one and never delete the file.
    case missingKeyForExistingDatabase
    /// The keychain could not be read (locked, interaction required, other OSStatus).
    case unavailable(OSStatus)
    /// The key was generated but could not be stored; a database must not be created with it.
    case writeFailed(OSStatus)
    case corruptKey
}

/// Pure decision for loading the database key, separated from the Security framework so the rules
/// can be tested without a keychain.
public enum RayKeychainLoadDecision: Equatable, Sendable {
    case useExisting
    case create
    case failMissingForExisting
    case failUnavailable

    public static func decide(readStatus: OSStatus, itemLength: Int?, databaseExists: Bool) -> RayKeychainLoadDecision {
        if readStatus == errSecSuccess {
            return itemLength == 48 ? .useExisting : .failUnavailable
        }
        if readStatus == errSecItemNotFound {
            return databaseExists ? .failMissingForExisting : .create
        }
        return .failUnavailable
    }
}

/// Keychain access of the Ray runtime. Two kinds of items:
/// - the SQLCipher key of an account's database (32 bytes + 16-byte salt);
/// - the API secret of one provider profile at one API address.
///
/// The address is part of the secret's identity: changing the Base URL never sends the old secret
/// to the new host, because the lookup simply finds nothing.
public enum RayKeychain {
    private static let serviceSuffix = ".raykit"
    private static let keyLength = 48

    private static var service: String {
        return (Bundle.main.bundleIdentifier ?? "org.raygram") + self.serviceSuffix
    }

    // MARK: - Database key

    /// Returns the existing key, or creates and stores one when the database does not exist yet.
    /// Never invents a key for an existing database and never ignores a keychain write failure.
    public static func databaseKey(account: RayAccountID, databaseExists: Bool) throws -> Data {
        let name = "db.\(account.rawValue)"
        let (status, existing) = self.readWithStatus(account: name)
        let decision = RayKeychainLoadDecision.decide(readStatus: status, itemLength: existing?.count, databaseExists: databaseExists)
        switch decision {
        case .useExisting:
            guard let existing else {
                throw RayKeychainError.corruptKey
            }
            return existing
        case .failMissingForExisting:
            throw RayKeychainError.missingKeyForExistingDatabase
        case .failUnavailable:
            throw RayKeychainError.unavailable(status)
        case .create:
            break
        }

        var bytes = Data(count: self.keyLength)
        let randomResult = bytes.withUnsafeMutableBytes { buffer -> Int32 in
            guard let base = buffer.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, self.keyLength, base)
        }
        guard randomResult == errSecSuccess else {
            throw RayKeychainError.writeFailed(randomResult)
        }

        var query = self.baseQuery(account: name)
        query[kSecValueData as String] = bytes
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let addStatus = SecItemAdd(query as CFDictionary, nil)
        if addStatus == errSecDuplicateItem {
            // Another process won the race: read the winner, never overwrite it.
            let (secondStatus, winner) = self.readWithStatus(account: name)
            guard secondStatus == errSecSuccess, let winner, winner.count == self.keyLength else {
                throw RayKeychainError.unavailable(secondStatus)
            }
            return winner
        }
        guard addStatus == errSecSuccess else {
            throw RayKeychainError.writeFailed(addStatus)
        }
        return bytes
    }

    public static func existingDatabaseKey(account: RayAccountID) -> Data? {
        let (status, data) = self.readWithStatus(account: "db.\(account.rawValue)")
        return status == errSecSuccess ? data : nil
    }

    // MARK: - Provider secret

    public static func providerSecret(account: RayAccountID, profileID: RayProfileID, baseURL: String) -> String? {
        let (status, data) = self.readWithStatus(account: self.secretAccountName(account: account, profileID: profileID, baseURL: baseURL))
        guard status == errSecSuccess, let data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    public static func setProviderSecret(_ secret: String, account: RayAccountID, profileID: RayProfileID, baseURL: String) -> Bool {
        let name = self.secretAccountName(account: account, profileID: profileID, baseURL: baseURL)
        if secret.isEmpty {
            self.delete(account: name)
            return true
        }
        return self.write(account: name, data: Data(secret.utf8))
    }

    public static func deleteProviderSecret(account: RayAccountID, profileID: RayProfileID, baseURL: String) {
        self.delete(account: self.secretAccountName(account: account, profileID: profileID, baseURL: baseURL))
    }

    public static func deleteAllProviderSecrets(account: RayAccountID, profileID: RayProfileID, addresses: [String]) {
        for address in addresses {
            self.deleteProviderSecret(account: account, profileID: profileID, baseURL: address)
        }
    }

    public static func deleteProviderSecrets(account: RayAccountID) {
        self.deleteAccounts(prefix: "provider.\(account.rawValue).")
    }

    // MARK: - Web search secrets

    /// Optional API keys of the web search providers. They are identity-scoped per account and
    /// stored in the same Keychain service as the provider keys.
    public static func webSearchSecret(account: RayAccountID, name: String) -> String? {
        let (status, data) = self.readWithStatus(account: self.webAccountName(account: account, name: name))
        guard status == errSecSuccess, let data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    public static func setWebSearchSecret(_ secret: String, account: RayAccountID, name: String) -> Bool {
        let accountName = self.webAccountName(account: account, name: name)
        if secret.isEmpty {
            self.delete(account: accountName)
            return true
        }
        return self.write(account: accountName, data: Data(secret.utf8))
    }

    public static func deleteWebSearchSecrets(account: RayAccountID) {
        self.deleteAccounts(prefix: "web.\(account.rawValue).")
    }

    private static func deleteAccounts(prefix: String) {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: self.service,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll
        ]
        query[kSecUseDataProtectionKeychain as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let items = result as? [[String: Any]] else {
            return
        }
        for item in items {
            guard let name = item[kSecAttrAccount as String] as? String, name.hasPrefix(prefix) else { continue }
            self.delete(account: name)
        }
    }

    private static func webAccountName(account: RayAccountID, name: String) -> String {
        return "web.\(account.rawValue).\(name)"
    }

    public static func deleteAccount(_ account: RayAccountID, profileIDs: [RayProfileID], addresses: [String]) {
        self.delete(account: "db.\(account.rawValue)")
        for profileID in profileIDs {
            for address in addresses {
                self.deleteProviderSecret(account: account, profileID: profileID, baseURL: address)
            }
        }
    }

    // MARK: - Internals

    private static func secretAccountName(account: RayAccountID, profileID: RayProfileID, baseURL: String) -> String {
        let digest = SHA256.hash(data: Data(baseURL.utf8)).map { String(format: "%02x", $0) }.joined()
        return "provider.\(account.rawValue).\(profileID.rawValue).openai-compatible.\(digest)"
    }

    private static func baseQuery(account: String) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: self.service,
            kSecAttrAccount as String: account
        ]
        query[kSecUseDataProtectionKeychain as String] = true
        return query
    }

    private static func readWithStatus(account: String) -> (OSStatus, Data?) {
        var query = self.baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        return (status, result as? Data)
    }

    @discardableResult
    private static func write(account: String, data: Data) -> Bool {
        var query = self.baseQuery(account: account)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            query.merge(attributes) { _, new in new }
            return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }

    private static func delete(account: String) {
        SecItemDelete(self.baseQuery(account: account) as CFDictionary)
    }
}
