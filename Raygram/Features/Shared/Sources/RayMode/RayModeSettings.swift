import Foundation
import Postbox
import TelegramCore
import RGCore

/// One "what the other side sees you doing" status, one case per `PeerInputActivity` the client
/// actually sends. Raw values are the old RayGram ones (migration of per-chat lists).
public enum RGRayActivityKind: String, CaseIterable, Codable {
    case typingText
    case recordingVoice
    case recordingInstantVideo
    case uploadingInstantVideo
    case uploadingVideo
    case uploadingPhoto
    case uploadingFile
    case choosingSticker
    case playingGame
    case speakingInGroupCall
    case interactingWithEmoji
    case seeingEmojiInteraction

    public init(_ activity: PeerInputActivity) {
        switch activity {
        case .typingText:
            self = .typingText
        case .recordingVoice:
            self = .recordingVoice
        case .recordingInstantVideo:
            self = .recordingInstantVideo
        case .uploadingInstantVideo:
            self = .uploadingInstantVideo
        case .uploadingVideo:
            self = .uploadingVideo
        case .uploadingPhoto:
            self = .uploadingPhoto
        case .uploadingFile:
            self = .uploadingFile
        case .choosingSticker:
            self = .choosingSticker
        case .playingGame:
            self = .playingGame
        case .speakingInGroupCall:
            self = .speakingInGroupCall
        case .interactingWithEmoji:
            self = .interactingWithEmoji
        case .seeingEmojiInteraction:
            self = .seeingEmojiInteraction
        }
    }
}

/// Per-chat exception from ray mode. A `true` field means "this part of ray mode does not apply
/// in this chat" (the chat sees it as from a normal client).
public struct RGRayException: RGSettingValue {
    public enum Kind: String, Codable {
        /// The chat is an exception: the fields below say what it sees.
        case exclude
        /// The chat is pulled back into ray mode although its type or folder is an exception.
        case include
    }

    public var kind: Kind
    public var readMessages: Bool
    public var readStories: Bool
    /// Online while this chat is open on screen.
    public var showOnline: Bool
    /// Every activity status is sent in this chat.
    public var showTyping: Bool
    /// Own list of statuses shown in this chat when `showTyping` is off. nil = the global list.
    public var ownShownActivities: [RGRayActivityKind]?
    /// nil = as in the global «Читать при действиях».
    public var readOnAction: Bool?

    public init(kind: Kind = .exclude, readMessages: Bool = true, readStories: Bool = true, showOnline: Bool = true, showTyping: Bool = true, ownShownActivities: [RGRayActivityKind]? = nil, readOnAction: Bool? = nil) {
        self.kind = kind
        self.readMessages = readMessages
        self.readStories = readStories
        self.showOnline = showOnline
        self.showTyping = showTyping
        self.ownShownActivities = ownShownActivities
        self.readOnAction = readOnAction
    }

    /// A chat that is excluded completely (type and folder exceptions behave like this).
    public static let fullExclusion = RGRayException()

    /// Pulled back into ray mode.
    public static let forcedRay = RGRayException(kind: .include, readMessages: false, readStories: false, showOnline: false, showTyping: false)

    private enum CodingKeys: String, CodingKey {
        case kind = "k"
        case readMessages = "rm"
        case readStories = "rs"
        case showOnline = "on"
        case showTyping = "ty"
        case ownShownActivities = "act"
        case readOnAction = "roa"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.kind = (try? container.decodeIfPresent(Kind.self, forKey: .kind)) ?? .exclude
        self.readMessages = (try? container.decodeIfPresent(Bool.self, forKey: .readMessages)) ?? true
        self.readStories = (try? container.decodeIfPresent(Bool.self, forKey: .readStories)) ?? true
        self.showOnline = (try? container.decodeIfPresent(Bool.self, forKey: .showOnline)) ?? true
        self.showTyping = (try? container.decodeIfPresent(Bool.self, forKey: .showTyping)) ?? true
        if let raw = try? container.decodeIfPresent([String].self, forKey: .ownShownActivities) {
            self.ownShownActivities = raw.compactMap(RGRayActivityKind.init(rawValue:))
        } else {
            self.ownShownActivities = nil
        }
        self.readOnAction = try? container.decodeIfPresent(Bool.self, forKey: .readOnAction)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(self.kind, forKey: .kind)
        try container.encode(self.readMessages, forKey: .readMessages)
        try container.encode(self.readStories, forKey: .readStories)
        try container.encode(self.showOnline, forKey: .showOnline)
        try container.encode(self.showTyping, forKey: .showTyping)
        try container.encodeIfPresent(self.ownShownActivities?.map { $0.rawValue }, forKey: .ownShownActivities)
        try container.encodeIfPresent(self.readOnAction, forKey: .readOnAction)
    }
}

/// A read the server has not been told about: the chat (or forum topic) was read on the device up to
/// `maxId` while ray mode kept the receipt. `date` lets old entries expire.
public struct RGRayKeptRead: RGSettingValue {
    public var maxId: Int32
    /// Secret chats are read by date (`messages.readEncryptedHistory`), not by id.
    public var maxTimestamp: Int32
    public var date: Int32

    public init(maxId: Int32, maxTimestamp: Int32, date: Int32) {
        self.maxId = maxId
        self.maxTimestamp = maxTimestamp
        self.date = date
    }

    private enum CodingKeys: String, CodingKey {
        case maxId = "m"
        case maxTimestamp = "t"
        case date = "d"
    }
}

/// Undo record of «Подглядеть онлайн»: what was changed in the "Last seen" privacy rule, written
/// before the change and removed after the rule is restored (survives a killed process).
public struct RGRayPeekRestore: RGSettingValue {
    public var peer: RGPeerKey
    /// The peer was added to the "always share" list by peek.
    public var addedToAllowed: Bool
    /// The peer was taken out of the "never share" list by peek.
    public var removedFromDisallowed: Bool
    public var date: Int32

    public init(peer: RGPeerKey, addedToAllowed: Bool, removedFromDisallowed: Bool, date: Int32) {
        self.peer = peer
        self.addedToAllowed = addedToAllowed
        self.removedFromDisallowed = removedFromDisallowed
        self.date = date
    }
}

/// Every setting of the ray-mode zone (W2-1), declared once. Account scope: ray mode, exceptions,
/// send delay and "always online" belong to an account; the traces are global.
public enum RGRaySettings {
    // MARK: Ray mode (read by the policy, also in the extensions)

    public static let isEnabled = RGAccountSetting<Bool>("rayMode.isEnabled", default: false, flags: [.extensions])
    public static let hideReadReceipts = RGAccountSetting<Bool>("rayMode.hideReadReceipts", default: false, flags: [.extensions])
    public static let hideStoryViews = RGAccountSetting<Bool>("rayMode.hideStoryViews", default: false, flags: [.extensions])
    public static let hideOnline = RGAccountSetting<Bool>("rayMode.hideOnline", default: false, flags: [.extensions])
    public static let hideTyping = RGAccountSetting<Bool>("rayMode.hideTyping", default: false, flags: [.extensions])
    public static let readOnAction = RGAccountSetting<Bool>("rayMode.readOnAction", default: false, flags: [.extensions])

    /// Statuses still sent while «Не отправлять «печатает»» is on. One switch per status.
    public static let shownActivities: [RGRayActivityKind: RGAccountSetting<Bool>] = {
        var result: [RGRayActivityKind: RGAccountSetting<Bool>] = [:]
        for kind in RGRayActivityKind.allCases {
            result[kind] = RGAccountSetting<Bool>("rayMode.activityShown.\(kind.rawValue)", default: false, flags: [.extensions])
        }
        return result
    }()

    // MARK: Exceptions

    /// `RGPeerKey.stringValue` → exception.
    public static let exceptions = RGAccountSetting<[String: RGRayException]>("rayMode.exceptions", default: [:], flags: [.extensions])
    public static let exceptAllChannels = RGAccountSetting<Bool>("rayMode.exceptAllChannels", default: false, flags: [.extensions])
    public static let exceptAllGroups = RGAccountSetting<Bool>("rayMode.exceptAllGroups", default: false, flags: [.extensions])
    public static let exceptFolders = RGAccountSetting<Set<Int32>>("rayMode.exceptFolders", default: [], flags: [.extensions])

    // MARK: Service state (not exported, not reset)

    /// Reads kept on the device: `<peer>` or `<peer>#<thread>` → entry.
    public static let keptReads = RGAccountSetting<[String: RGRayKeptRead]>("rayMode.keptReads", default: [:], flags: [.extensions, .noExport])
    /// What the server is known to have read: same keys → max id.
    public static let serverReads = RGAccountSetting<[String: Int32]>("rayMode.serverReads", default: [:], flags: [.extensions, .noExport])
    /// «Прочитать локально»: chat → max id read on the device only. A later read past it goes out normally.
    public static let localReads = RGAccountSetting<[String: Int32]>("rayMode.localReads", default: [:], flags: [.extensions, .noExport])
    /// Old exception ids without a namespace, resolved against the account's database later.
    public static let legacyUnresolvedPeers = RGAccountSetting<[Int64]>("rayMode.legacyUnresolvedPeers", default: [], flags: [.noExport])
    public static let peekRestore = RGAccountSetting<RGRayPeekRestore?>("rayMode.peekRestore", default: nil, flags: [.noExport])

    // MARK: Other functions of the zone

    public static let alwaysOnline = RGAccountSetting<Bool>("alwaysOnline.isEnabled", default: false)
    public static let hideBlockedMessages = RGAccountSetting<Bool>("rayMode.hideBlockedMessages", default: false)

    public static let sendDelayEnabled = RGAccountSetting<Bool>("sendDelay.isEnabled", default: false, flags: [.extensions])
    /// One delay for every message (since 2026-10-27; replaced the text and media delays), seconds,
    /// `RGSendDelaySeconds.range`.
    public static let sendDelaySeconds = RGAccountSetting<Double>("sendDelay.seconds", default: RGSendDelaySeconds.defaultValue, flags: [.extensions])

    // MARK: Traces (global)

    /// On by default, as Swiftgram's `confirmCalls` (W6-SGD, owner's decision 2026-10-29).
    public static let confirmCalls = RGSetting<Bool>("rayMode.confirmCalls", default: true)
    public static let warnBeforeStories = RGSetting<Bool>("rayMode.warnBeforeStories", default: false)
    /// On by default, as Swiftgram's `hidePhoneInSettings` (W6-SGD).
    public static let hidePhoneInSettings = RGSetting<Bool>("rayMode.hidePhoneInSettings", default: true)

    /// Touches every declaration so the registry knows them before export, search and migrations.
    static func declare() {
        let _ = RGRaySettings.isEnabled
        let _ = RGRaySettings.hideReadReceipts
        let _ = RGRaySettings.hideStoryViews
        let _ = RGRaySettings.hideOnline
        let _ = RGRaySettings.hideTyping
        let _ = RGRaySettings.readOnAction
        let _ = RGRaySettings.shownActivities
        let _ = RGRaySettings.exceptions
        let _ = RGRaySettings.exceptAllChannels
        let _ = RGRaySettings.exceptAllGroups
        let _ = RGRaySettings.exceptFolders
        let _ = RGRaySettings.keptReads
        let _ = RGRaySettings.serverReads
        let _ = RGRaySettings.localReads
        let _ = RGRaySettings.legacyUnresolvedPeers
        let _ = RGRaySettings.peekRestore
        let _ = RGRaySettings.alwaysOnline
        let _ = RGRaySettings.hideBlockedMessages
        let _ = RGRaySettings.sendDelayEnabled
        let _ = RGRaySettings.sendDelaySeconds
        let _ = RGRaySettings.confirmCalls
        let _ = RGRaySettings.warnBeforeStories
        let _ = RGRaySettings.hidePhoneInSettings
    }

    /// The setting of one status switch (always present: the table holds every case).
    public static func shownActivity(_ kind: RGRayActivityKind) -> RGAccountSetting<Bool> {
        return RGRaySettings.shownActivities[kind]!
    }
}

public extension PeerId {
    /// Key of a chat in the ray-mode tables.
    var rgRayKey: String {
        return self.rgKey.stringValue
    }

    /// Key of a forum topic / monoforum thread in the read tables.
    func rgRayReadKey(threadId: Int64?) -> String {
        if let threadId = threadId {
            return "\(self.rgKey.stringValue)#\(threadId)"
        }
        return self.rgKey.stringValue
    }
}
