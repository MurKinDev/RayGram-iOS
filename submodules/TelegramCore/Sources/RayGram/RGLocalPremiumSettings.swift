import Foundation
import Postbox

/// RayGram's client-side "Local Premium" and the client-only features that share its storage.
///
/// Lives in TelegramCore (not in `Raygram/RGCore`) because TelegramCore itself needs the answers:
/// peer flags, emoji statuses, name colors, user limits and the account's profile are built here.
/// `RGCore` depends on TelegramCore, so it would be a cycle the other way around.
public final class RGLocalPremiumSettings {
    public static let didChangeNotification = Notification.Name("RGLocalPremiumSettingsDidChangeNotification")

    private static let defaults: UserDefaults = {
        return UserDefaults.standard
    }()

    private enum Keys {
        static let localPremium = "RayGram_localPremium"
        static let showAccountAge = "RayGram_showAccountAge"
        static let hideSimilarChannels = "RayGram_hideSimilarChannels"
        static let highQualityStories = "RayGram_highQualityStories"
        static let showsDataCenter = "RayGram_showsDataCenter"
        static let accountPeerIds = "RayGram_accountPeerIds"
        static let emojiStatuses = "RayGram_customEmojiStatuses"
        static let emojiStatusesData = "RayGram_customEmojiStatusesData"
        static let nameColors = "RayGram_customNameColors"
        static let backgroundEmojiIds = "RayGram_customBackgroundEmojiIds"
        static let profileColors = "RayGram_customProfileColors"
        static let profileBackgroundEmojiIds = "RayGram_customProfileBackgroundEmojiIds"
        static let rayOverrides = "RayGram_rayOverrides"
    }

    private enum BoolKey {
        static let localPremium = "RayGram_localPremium"
        static let showAccountAge = "RayGram_showAccountAge"
        static let hideSimilarChannels = "RayGram_hideSimilarChannels"
        static let highQualityStories = "RayGram_highQualityStories"
        static let showsDataCenter = "RayGram_showsDataCenter"
    }

    private static func getBool(_ key: String, default defaultValue: Bool) -> Bool {
        if defaults.object(forKey: key) == nil {
            return defaultValue
        }
        return defaults.bool(forKey: key)
    }

    private static func setBool(_ key: String, _ value: Bool) {
        defaults.set(value, forKey: key)
        NotificationCenter.default.post(name: didChangeNotification, object: nil)
    }

    /// The master switch of every Local Premium behaviour.
    public static var isEnabled: Bool {
        get { return getBool(BoolKey.localPremium, default: true) }
        set { setBool(BoolKey.localPremium, newValue) }
    }

    /// Another signed-in account should show only its Telegram Premium status in this profile.
    public static func isPremiumForProfile(_ peer: EnginePeer?, accountPeerId: PeerId) -> Bool {
        guard case let .user(user) = peer else {
            return false
        }
        return user.flags.contains(.isPremium) || (user.id == accountPeerId && isEnabled)
    }

    /// The registration-date row in profiles.
    public static var showsAccountAge: Bool {
        get { return getBool(BoolKey.showAccountAge, default: true) }
        set { setBool(BoolKey.showAccountAge, newValue) }
    }

    /// The «Similar Channels» block in a channel's profile.
    public static var hidesSimilarChannels: Bool {
        get { return getBool(BoolKey.hideSimilarChannels, default: true) }
        set { setBool(BoolKey.hideSimilarChannels, newValue) }
    }

    /// Stories are opened in their highest downloaded quality, as for Premium accounts.
    public static var highQualityStories: Bool {
        get { return getBool(BoolKey.highQualityStories, default: true) }
        set { setBool(BoolKey.highQualityStories, newValue) }
    }

    /// The datacenter and its city in profiles.
    public static var showsDataCenter: Bool {
        get { return getBool(BoolKey.showsDataCenter, default: true) }
        set { setBool(BoolKey.showsDataCenter, newValue) }
    }

    // MARK: Account peers

    private static let lock = NSLock()
    private static var registeredAccountPeerIds: Set<Int64> = {
        if let array = defaults.array(forKey: Keys.accountPeerIds) as? [NSNumber] {
            return Set(array.map { $0.int64Value })
        }
        return []
    }()

    public static func registerAccountPeerId(_ peerId: PeerId) {
        lock.lock()
        let value = peerId.id._internalGetInt64Value()
        if !registeredAccountPeerIds.contains(value) {
            registeredAccountPeerIds.insert(value)
            defaults.set(registeredAccountPeerIds.map { NSNumber(value: $0) }, forKey: Keys.accountPeerIds)
        }
        lock.unlock()
    }

    public static func isAccountPeer(_ peerId: PeerId) -> Bool {
        guard peerId.namespace == Namespaces.Peer.CloudUser else {
            return false
        }
        lock.lock()
        defer { lock.unlock() }
        return registeredAccountPeerIds.contains(peerId.id._internalGetInt64Value())
    }

    // MARK: Per-chat Ray Mode override

    /// `.default` — the global Ray Mode settings and the exception lists decide;
    /// `.enabled` — ray mode is on in this chat even if its type or folder is excepted;
    /// `.disabled` — the chat sees a normal client even if ray mode is on globally.
    public enum RayOverride: Int, Equatable {
        case `default` = 0
        case enabled = 1
        case disabled = 2
    }

    private static var rayOverrides: [Int64: Int] = {
        if let dict = defaults.dictionary(forKey: Keys.rayOverrides) as? [String: NSNumber] {
            var result: [Int64: Int] = [:]
            for (key, value) in dict {
                if let peerId = Int64(key) {
                    result[peerId] = value.intValue
                }
            }
            return result
        }
        return [:]
    }()

    public static func rayOverride(for peerId: PeerId) -> RayOverride {
        lock.lock()
        defer { lock.unlock() }
        if let raw = rayOverrides[peerId.id._internalGetInt64Value()], let value = RayOverride(rawValue: raw) {
            return value
        }
        return .default
    }

    public static func setRayOverride(_ value: RayOverride, for peerId: PeerId) {
        lock.lock()
        let rawId = peerId.id._internalGetInt64Value()
        if value == .default {
            rayOverrides.removeValue(forKey: rawId)
        } else {
            rayOverrides[rawId] = value.rawValue
        }
        var dict: [String: NSNumber] = [:]
        for (key, item) in rayOverrides {
            dict[String(key)] = NSNumber(value: item)
        }
        defaults.set(dict, forKey: Keys.rayOverrides)
        lock.unlock()
        NotificationCenter.default.post(name: didChangeNotification, object: nil)
    }

    // MARK: Emoji statuses

    private static var customEmojiStatuses: [Int64: Int64] = {
        if let dict = defaults.dictionary(forKey: Keys.emojiStatuses) as? [String: NSNumber] {
            var result: [Int64: Int64] = [:]
            for (key, value) in dict {
                if let peerId = Int64(key) {
                    result[peerId] = value.int64Value
                }
            }
            return result
        }
        return [:]
    }()

    private static var customEmojiStatusesData: [Int64: Data] = {
        if let dict = defaults.dictionary(forKey: Keys.emojiStatusesData) as? [String: Data] {
            var result: [Int64: Data] = [:]
            for (key, value) in dict {
                if let peerId = Int64(key) {
                    result[peerId] = value
                }
            }
            return result
        }
        return [:]
    }()

    public static func customEmojiStatusFileId(for peerId: PeerId) -> Int64? {
        lock.lock()
        defer { lock.unlock() }
        return customEmojiStatuses[peerId.id._internalGetInt64Value()]
    }

    public static func setCustomEmojiStatusFileId(_ fileId: Int64?, for peerId: PeerId) {
        lock.lock()
        let rawId = peerId.id._internalGetInt64Value()
        if let fileId = fileId {
            customEmojiStatuses[rawId] = fileId
            let status = PeerEmojiStatus(content: .emoji(fileId: fileId), expirationDate: nil)
            if let data = try? JSONEncoder().encode(status) {
                customEmojiStatusesData[rawId] = data
            }
        } else {
            customEmojiStatuses.removeValue(forKey: rawId)
            customEmojiStatusesData.removeValue(forKey: rawId)
        }
        var dict: [String: NSNumber] = [:]
        for (key, value) in customEmojiStatuses {
            dict[String(key)] = NSNumber(value: value)
        }
        defaults.set(dict, forKey: Keys.emojiStatuses)
        var dataDict: [String: Data] = [:]
        for (key, value) in customEmojiStatusesData {
            dataDict[String(key)] = value
        }
        defaults.set(dataDict, forKey: Keys.emojiStatusesData)
        lock.unlock()
    }

    public static func persistEmojiStatus(_ emojiStatus: PeerEmojiStatus?, for peerId: PeerId) {
        guard isEnabled else {
            return
        }
        lock.lock()
        let rawId = peerId.id._internalGetInt64Value()
        if let emojiStatus = emojiStatus {
            if let data = try? JSONEncoder().encode(emojiStatus) {
                customEmojiStatusesData[rawId] = data
            }
            switch emojiStatus.content {
            case let .emoji(fileId):
                customEmojiStatuses[rawId] = fileId
            case let .starGift(_, fileId, _, _, _, _, _, _, _):
                customEmojiStatuses[rawId] = fileId
            }
        } else {
            customEmojiStatusesData.removeValue(forKey: rawId)
            customEmojiStatuses.removeValue(forKey: rawId)
        }
        var dataDict: [String: Data] = [:]
        for (key, value) in customEmojiStatusesData {
            dataDict[String(key)] = value
        }
        defaults.set(dataDict, forKey: Keys.emojiStatusesData)
        var dict: [String: NSNumber] = [:]
        for (key, value) in customEmojiStatuses {
            dict[String(key)] = NSNumber(value: value)
        }
        defaults.set(dict, forKey: Keys.emojiStatuses)
        lock.unlock()
        NotificationCenter.default.post(name: didChangeNotification, object: nil)
    }

    public static func resolveEmojiStatus(forRawId rawId: Int64, server: PeerEmojiStatus?) -> PeerEmojiStatus? {
        lock.lock()
        defer { lock.unlock() }
        if let data = customEmojiStatusesData[rawId], let status = try? JSONDecoder().decode(PeerEmojiStatus.self, from: data) {
            return status
        }
        if let fileId = customEmojiStatuses[rawId] {
            return PeerEmojiStatus(content: .emoji(fileId: fileId), expirationDate: nil)
        }
        return server
    }

    // MARK: Name and profile colors

    private static var customNameColors: [Int64: Int32] = {
        if let dict = defaults.dictionary(forKey: Keys.nameColors) as? [String: NSNumber] {
            var result: [Int64: Int32] = [:]
            for (key, value) in dict {
                if let peerId = Int64(key) {
                    result[peerId] = value.int32Value
                }
            }
            return result
        }
        return [:]
    }()

    private static var customBackgroundEmojiIds: [Int64: Int64] = {
        if let dict = defaults.dictionary(forKey: Keys.backgroundEmojiIds) as? [String: NSNumber] {
            var result: [Int64: Int64] = [:]
            for (key, value) in dict {
                if let peerId = Int64(key) {
                    result[peerId] = value.int64Value
                }
            }
            return result
        }
        return [:]
    }()

    private static var customProfileColors: [Int64: Int32] = {
        if let dict = defaults.dictionary(forKey: Keys.profileColors) as? [String: NSNumber] {
            var result: [Int64: Int32] = [:]
            for (key, value) in dict {
                if let peerId = Int64(key) {
                    result[peerId] = value.int32Value
                }
            }
            return result
        }
        return [:]
    }()

    private static var customProfileBackgroundEmojiIds: [Int64: Int64] = {
        if let dict = defaults.dictionary(forKey: Keys.profileBackgroundEmojiIds) as? [String: NSNumber] {
            var result: [Int64: Int64] = [:]
            for (key, value) in dict {
                if let peerId = Int64(key) {
                    result[peerId] = value.int64Value
                }
            }
            return result
        }
        return [:]
    }()

    public static func persistAppearance(nameColor: PeerColor?, backgroundEmojiId: Int64?, profileColor: PeerNameColor?, profileBackgroundEmojiId: Int64?, for peerId: PeerId) {
        guard isEnabled else {
            return
        }
        lock.lock()
        let rawId = peerId.id._internalGetInt64Value()

        if let nameColor = nameColor {
            switch nameColor {
            case let .preset(preset):
                customNameColors[rawId] = preset.rawValue
            case .collectible:
                break
            }
        } else {
            customNameColors.removeValue(forKey: rawId)
        }
        var nameDict: [String: NSNumber] = [:]
        for (key, value) in customNameColors {
            nameDict[String(key)] = NSNumber(value: value)
        }
        defaults.set(nameDict, forKey: Keys.nameColors)

        if let backgroundEmojiId = backgroundEmojiId {
            customBackgroundEmojiIds[rawId] = backgroundEmojiId
        } else {
            customBackgroundEmojiIds.removeValue(forKey: rawId)
        }
        var backgroundDict: [String: NSNumber] = [:]
        for (key, value) in customBackgroundEmojiIds {
            backgroundDict[String(key)] = NSNumber(value: value)
        }
        defaults.set(backgroundDict, forKey: Keys.backgroundEmojiIds)

        if let profileColor = profileColor {
            customProfileColors[rawId] = profileColor.rawValue
        } else {
            customProfileColors.removeValue(forKey: rawId)
        }
        var profileDict: [String: NSNumber] = [:]
        for (key, value) in customProfileColors {
            profileDict[String(key)] = NSNumber(value: value)
        }
        defaults.set(profileDict, forKey: Keys.profileColors)

        if let profileBackgroundEmojiId = profileBackgroundEmojiId {
            customProfileBackgroundEmojiIds[rawId] = profileBackgroundEmojiId
        } else {
            customProfileBackgroundEmojiIds.removeValue(forKey: rawId)
        }
        var profileBackgroundDict: [String: NSNumber] = [:]
        for (key, value) in customProfileBackgroundEmojiIds {
            profileBackgroundDict[String(key)] = NSNumber(value: value)
        }
        defaults.set(profileBackgroundDict, forKey: Keys.profileBackgroundEmojiIds)

        lock.unlock()
        NotificationCenter.default.post(name: didChangeNotification, object: nil)
    }

    public static func resolveNameColor(forRawId rawId: Int64, server: PeerColor?) -> PeerColor? {
        lock.lock()
        defer { lock.unlock() }
        if let raw = customNameColors[rawId] {
            return .preset(PeerNameColor(rawValue: raw))
        }
        return server
    }

    public static func resolveProfileColor(forRawId rawId: Int64, server: PeerNameColor?) -> PeerNameColor? {
        lock.lock()
        defer { lock.unlock() }
        if let raw = customProfileColors[rawId] {
            return PeerNameColor(rawValue: raw)
        }
        return server
    }

    public static func resolveBackgroundEmojiId(forRawId rawId: Int64, server: Int64?) -> Int64? {
        lock.lock()
        defer { lock.unlock() }
        if let custom = customBackgroundEmojiIds[rawId] {
            return custom
        }
        return server
    }

    public static func resolveProfileBackgroundEmojiId(forRawId rawId: Int64, server: Int64?) -> Int64? {
        lock.lock()
        defer { lock.unlock() }
        if let custom = customProfileBackgroundEmojiIds[rawId] {
            return custom
        }
        return server
    }
}
