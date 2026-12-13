import Foundation
import RGCore

/// Every setting of anti-delete, edit history, local edits and bookmarks, declared once.
/// What the notification service reads (capture) is `.appGroup` + `.extensions`, or an account
/// setting with `.extensions`; the rest is app-only.
public enum RGAntiDeleteSettings {
    // MARK: Capture (read by the notification service too)

    /// Keep messages other people (or the server) deleted.
    public static let enabled = RGSetting<Bool>("antiDelete.enabled", default: false, scope: .appGroup, flags: [.extensions])
    /// Keep one's own outgoing messages deleted «for everyone» (here or on another device).
    public static let keepOwn = RGSetting<Bool>("antiDelete.keepOwn", default: false, scope: .appGroup, flags: [.extensions])
    /// Keep incoming self-destructing messages (timers, view-once) when the timer fires.
    public static let keepSelfDestructing = RGSetting<Bool>("antiDelete.keepSelfDestructing", default: false, scope: .appGroup, flags: [.extensions])
    /// Apply all of the above to secret chats as well.
    public static let secretChats = RGSetting<Bool>("antiDelete.secretChats", default: false, scope: .appGroup, flags: [.extensions])
    /// Keep previous versions of edited messages.
    public static let editHistory = RGSetting<Bool>("antiDelete.editHistory", default: false, scope: .appGroup, flags: [.extensions])
    public static let excludeGroups = RGSetting<Bool>("antiDelete.excludeGroups", default: false, scope: .appGroup, flags: [.extensions])
    public static let excludeBots = RGSetting<Bool>("antiDelete.excludeBots", default: false, scope: .appGroup, flags: [.extensions])
    public static let excludeChannels = RGSetting<Bool>("antiDelete.excludeChannels", default: false, scope: .appGroup, flags: [.extensions])
    /// Excluded chats still keep previous versions of edited messages.
    public static let editsInExclusions = RGSetting<Bool>("antiDelete.editsInExclusions", default: false, scope: .appGroup, flags: [.extensions])

    /// Chats excluded by hand (the whole PeerId; a secret chat follows its user).
    public static let excludedPeers = RGAccountSetting<Set<RGPeerKey>>("antiDelete.excludedPeers", default: [], flags: [.extensions])
    /// Folders whose chats are excluded (folder ids of this account).
    public static let excludedFolders = RGAccountSetting<Set<Int32>>("antiDelete.excludedFolders", default: [])
    /// The chats of `excludedFolders`, kept up to date by the app while the account runs
    /// (folders change, chats move). Derived data: not exported, recomputed after a reset.
    public static let excludedFolderPeers = RGAccountSetting<Set<RGPeerKey>>("antiDelete.excludedFolderPeers", default: [], flags: [.extensions, .noExport])

    // MARK: App only

    /// Keep a copy of the media of deleted messages (not for secret chats).
    public static let keepMedia = RGSetting<Bool>("antiDelete.keepMedia", default: false)
    /// Transparency of deleted messages, percent 0…80.
    public static let transparency = RGSetting<Double>("antiDelete.transparency", default: 45.0)
    /// Previous versions are shown under the text (otherwise only in «История правок»).
    public static let editHistoryInline = RGSetting<Bool>("antiDelete.editHistoryInline", default: false)
    /// Transparency of the previous versions shown under the text, percent 0…80.
    public static let versionsTransparency = RGSetting<Double>("antiDelete.versionsTransparency", default: 45.0)
    /// «Изменить локально» in the message menu.
    public static let localEdit = RGSetting<Bool>("antiDelete.localEdit", default: false)
    /// `RGAntiDeleteRetention` raw value.
    public static let autoClear = RGSetting<String>("antiDelete.autoClear", default: RGAntiDeleteRetention.never.rawValue)

    /// The old client's archive was imported into this account.
    public static let legacyImportDone = RGAccountSetting<Bool>("antiDelete.legacyImportDone", default: false, flags: [.noExport])

    public static let transparencyRange: ClosedRange<Double> = 0.0 ... 80.0

    static func declare() {
        let _ = RGAntiDeleteSettings.enabled
        let _ = RGAntiDeleteSettings.keepOwn
        let _ = RGAntiDeleteSettings.keepSelfDestructing
        let _ = RGAntiDeleteSettings.secretChats
        let _ = RGAntiDeleteSettings.editHistory
        let _ = RGAntiDeleteSettings.excludeGroups
        let _ = RGAntiDeleteSettings.excludeBots
        let _ = RGAntiDeleteSettings.excludeChannels
        let _ = RGAntiDeleteSettings.editsInExclusions
        let _ = RGAntiDeleteSettings.excludedPeers
        let _ = RGAntiDeleteSettings.excludedFolders
        let _ = RGAntiDeleteSettings.excludedFolderPeers
        let _ = RGAntiDeleteSettings.keepMedia
        let _ = RGAntiDeleteSettings.transparency
        let _ = RGAntiDeleteSettings.editHistoryInline
        let _ = RGAntiDeleteSettings.versionsTransparency
        let _ = RGAntiDeleteSettings.localEdit
        let _ = RGAntiDeleteSettings.autoClear
        let _ = RGAntiDeleteSettings.legacyImportDone
        let _ = RGBookmarkSettings.enabled
    }

    /// Alpha of a deleted message from the transparency percent (clamped like the slider).
    public static func alpha(forTransparency value: Double) -> CGFloat {
        let clamped = min(RGAntiDeleteSettings.transparencyRange.upperBound, max(RGAntiDeleteSettings.transparencyRange.lowerBound, value))
        return CGFloat(1.0 - clamped / 100.0)
    }
}

public enum RGBookmarkSettings {
    /// «Закладка» in the message menu, the marker on the bubble and the row under the chat search.
    public static let enabled = RGSetting<Bool>("bookmarks.enabled", default: false)
}
