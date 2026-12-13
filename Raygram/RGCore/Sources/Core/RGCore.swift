import Foundation

/// The process RGCore runs in. Extensions only read settings and never run migrations.
public enum RGProcessKind: String {
    case app
    case notificationService
    case notificationContent
    case share
    case widget
    case intents
    case broadcastUpload
    case other

    public var isApp: Bool {
        return self == .app
    }
}

public struct RGCoreEnvironment {
    /// Path of the App Group container (`group.<base bundle id>`).
    public let appGroupPath: String
    public let process: RGProcessKind
    /// App Group of the previous RayGram installation, read by migrations. `nil` means
    /// `group.<main bundle id>`: the old app had the same bundle id.
    public let legacyAppGroupIdentifier: String?

    public init(appGroupPath: String, process: RGProcessKind, legacyAppGroupIdentifier: String? = nil) {
        self.appGroupPath = appGroupPath
        self.process = process
        self.legacyAppGroupIdentifier = legacyAppGroupIdentifier
    }

    var raygramPath: String {
        return (self.appGroupPath as NSString).appendingPathComponent("raygram")
    }

    var settingsDirectoryPath: String {
        return (self.raygramPath as NSString).appendingPathComponent("settings")
    }

    var inboxDirectoryPath: String {
        return (self.raygramPath as NSString).appendingPathComponent("inbox")
    }
}

/// Entry points called once per process from the launch path (see FOUNDATION_SPEC §2).
public enum RGCore {
    private static let lock = RGUnfairLock()
    private static var currentEnvironment: RGCoreEnvironment?

    /// The environment passed to `bootstrap`, or nil before it.
    public static var environment: RGCoreEnvironment? {
        return RGCore.lock.withLock {
            return RGCore.currentEnvironment
        }
    }

    /// Loads the settings files of this process. Call first, before any feature registers.
    public static func bootstrap(_ environment: RGCoreEnvironment) {
        let isFirst = RGCore.lock.withLock { () -> Bool in
            if RGCore.currentEnvironment != nil {
                return false
            }
            RGCore.currentEnvironment = environment
            return true
        }
        if !isFirst {
            assertionFailure("RGCore.bootstrap must be called once")
            return
        }
        RGLog.bootstrap(process: environment.process)
        RGSettingsStore.shared.bootstrap(environment)
        // Registers core.language and resolves the language before the first string is read.
        let _ = RGLocalization.shared
    }

    /// Extensions: reads the settings files again (iOS reuses an extension's process for the next
    /// request while the app goes on changing them). Call at the start of every request after the
    /// first; does nothing in the app.
    public static func reloadSettings() {
        RGSettingsStore.shared.reloadFromDisk()
    }

    /// Runs the registered one-time migrations from the old RayGram. App process only, after
    /// all modules have registered (`RGFeatures.registerAll()`).
    public static func runGlobalMigrations() {
        RGMigrations.runPending()
    }
}
