import Foundation
import XCTest

final class RGMigrationsTests: XCTestCase {
    private var directory: RGTestDirectory!
    private var suiteName: String!
    private var legacyStore: UserDefaults!

    override func setUp() {
        super.setUp()
        RGTestSettings.touchAll()
        self.directory = RGTestDirectory()
        RGSettingsStore.shared.resetForTesting(environment: self.directory.environment())
        RGMigrations.resetForTesting()
        self.suiteName = "RGCoreTests.legacy.\(UUID().uuidString)"
        self.legacyStore = UserDefaults(suiteName: self.suiteName)
    }

    override func tearDown() {
        RGMigrations.resetForTesting()
        self.legacyStore.removePersistentDomain(forName: self.suiteName)
        RGSettingsStore.shared.flushSynchronously()
        RGSettingsStore.shared.resetForTesting(environment: nil)
        self.directory.remove()
        super.tearDown()
    }

    private var legacy: RGLegacyDefaults {
        return RGLegacyDefaults(stores: [self.legacyStore])
    }

    func testGlobalMigrationRunsOnceAndIsRemembered() {
        self.legacyStore.set(true, forKey: "RayMode.hideReadReceipts")
        var runs = 0
        RGMigrations.registerGlobal(id: "test.v1") { legacy in
            runs += 1
            if let value = legacy.bool("RayMode.hideReadReceipts") {
                RGTestSettings.toggle.set(value)
                legacy.removeLegacyKey("RayMode.hideReadReceipts")
            }
        }
        RGMigrations.runPending(legacy: self.legacy)
        XCTAssertEqual(runs, 1)
        XCTAssertTrue(RGTestSettings.toggle.value)
        XCTAssertNil(self.legacyStore.object(forKey: "RayMode.hideReadReceipts"))

        RGMigrations.runPending(legacy: self.legacy)
        XCTAssertEqual(runs, 1)

        // The flag survives a relaunch.
        RGSettingsStore.shared.flushSynchronously()
        RGSettingsStore.shared.resetForTesting(environment: self.directory.environment())
        RGMigrations.runPending(legacy: self.legacy)
        XCTAssertEqual(runs, 1)
        XCTAssertTrue(RGMigrations.completedGlobal.value.contains("test.v1"))
    }

    func testLegacyMirrorStartsAfterMigrationAndTracksImportsAndResets() throws {
        let store = RGSettingsStore.shared
        let defaults = try XCTUnwrap(self.legacyStore)
        defaults.set(true, forKey: "legacyToggle")
        var observed: [Bool] = []
        RGMigrations.registerLegacyMirror(RGTestSettings.toggle) { value in
            observed.append(value)
            defaults.set(value, forKey: "legacyToggle")
        }
        RGMigrations.registerGlobal(id: "test.mirror.v1") { legacy in
            XCTAssertEqual(legacy.bool("legacyToggle"), true)
            RGTestSettings.toggle.set(true)
            legacy.removeLegacyKey("legacyToggle")
        }
        XCTAssertTrue(observed.isEmpty)
        RGMigrations.runPending(legacy: self.legacy)
        RGMigrations.runPending(legacy: self.legacy)
        XCTAssertEqual(observed, [true])
        XCTAssertTrue(defaults.bool(forKey: "legacyToggle"))

        let backup = store.exportData(accounts: [])
        store.resetAll(accounts: [])
        XCTAssertFalse(defaults.bool(forKey: "legacyToggle"))
        store.applyImport(try store.importPreview(backup))
        RGTestSettings.toggle.reset()
        XCTAssertEqual(observed, [true, false, true, false])
    }

    func testLegacyMirrorRepairsStaleDefaultOnlyInApp() {
        var observed: [Bool] = []
        RGMigrations.registerLegacyMirror(RGTestSettings.toggle) { observed.append($0) }
        RGSettingsStore.shared.resetForTesting(environment: self.directory.environment(process: .share))
        RGMigrations.runPending(legacy: self.legacy)
        XCTAssertTrue(observed.isEmpty)
        RGSettingsStore.shared.resetForTesting(environment: self.directory.environment())
        RGMigrations.runPending(legacy: self.legacy)
        XCTAssertEqual(observed, [false])
        RGMigrations.resetForTesting()
        RGTestSettings.toggle.set(true)
        XCTAssertEqual(observed, [false])
    }

    func testAppGroupValueTakesPrecedenceOverRegisteredFallback() throws {
        let name = "RGCoreTests.group.\(UUID().uuidString)"
        let group = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { group.removePersistentDomain(forName: name) }
        let key = "test.\(UUID().uuidString)"
        self.legacyStore.register(defaults: [key: "default"])
        group.set("silenced", forKey: key)
        let legacy = RGLegacyDefaults(stores: [self.legacyStore, group])
        XCTAssertEqual(legacy.string(key), "default")
        XCTAssertEqual(legacy.appGroupFirst.string(key), "silenced")
    }

    func testMigrationsDoNotRunInExtensions() {
        RGSettingsStore.shared.resetForTesting(environment: self.directory.environment(process: .share))
        var runs = 0
        RGMigrations.registerGlobal(id: "test.extension") { _ in
            runs += 1
        }
        RGMigrations.runPending(legacy: self.legacy)
        XCTAssertEqual(runs, 0)
    }

    func testAccountMigrationRunsPerAccount() {
        let first = RGAccountID(rawValue: 11)
        let second = RGAccountID(rawValue: 12)
        RGSettingsStore.shared.registerAccount(first, basePath: self.directory.makeDirectory("a11"))
        var seen: [RGAccountID] = []
        RGMigrations.registerAccount(id: "test.account.v1") { _, account in
            seen.append(account)
            RGTestSettings.accountToggle.set(true, for: account)
        }
        RGMigrations.runPending(legacy: self.legacy)
        XCTAssertEqual(seen, [first])
        XCTAssertTrue(RGTestSettings.accountToggle.value(for: first))

        RGSettingsStore.shared.registerAccount(second, basePath: self.directory.makeDirectory("a12"))
        RGMigrations.runPendingAccountMigrations(for: second, legacy: self.legacy)
        XCTAssertEqual(seen, [first, second])

        RGMigrations.runPending(legacy: self.legacy)
        XCTAssertEqual(seen, [first, second])
    }

    func testAccountPeerMigrationRunsOnceThePeerIsKnown() {
        let account = RGAccountID(rawValue: 21)
        let peer = RGLegacyKeys.peerKey(fromLegacyInt64: 777000)
        RGSettingsStore.shared.registerAccount(account, basePath: self.directory.makeDirectory("a21"))
        var seen: [(RGAccountID, RGPeerKey)] = []
        RGMigrations.registerAccountPeer(id: "test.accountPeer.v1") { _, account, peer in
            seen.append((account, peer))
            RGTestSettings.accountToggle.set(true, for: account)
        }

        // The peer is not known yet: nothing runs and nothing is marked done.
        RGMigrations.runPending(legacy: self.legacy)
        XCTAssertTrue(seen.isEmpty)
        XCTAssertFalse(RGMigrations.completedAccount.value(for: account).contains("test.accountPeer.v1"))

        RGMigrations.accountPeerDidLoad(account, peer: peer)
        XCTAssertEqual(seen.count, 1)
        XCTAssertEqual(seen.first?.0, account)
        XCTAssertEqual(seen.first?.1, peer)
        XCTAssertTrue(RGTestSettings.accountToggle.value(for: account))

        // Once per account: neither a restart of the account nor the global pass run it again.
        RGMigrations.accountPeerDidLoad(account, peer: peer)
        RGMigrations.runPending(legacy: self.legacy)
        XCTAssertEqual(seen.count, 1)
        XCTAssertTrue(RGMigrations.completedAccount.value(for: account).contains("test.accountPeer.v1"))
    }

    func testAccountPeerMigrationOfAKnownPeerRunsFromTheGlobalPass() {
        let account = RGAccountID(rawValue: 22)
        let peer = RGLegacyKeys.peerKey(fromLegacyInt64: 777001)
        RGSettingsStore.shared.registerAccount(account, basePath: self.directory.makeDirectory("a22"))
        RGMigrations.accountPeerDidLoad(account, peer: peer)
        var runs = 0
        RGMigrations.registerAccountPeer(id: "test.accountPeer.late") { _, _, _ in
            runs += 1
        }
        RGMigrations.runPending(legacy: self.legacy)
        XCTAssertEqual(runs, 1)
    }

    func testLegacyDefaultsTypedReaders() {
        self.legacyStore.set(true, forKey: "b")
        self.legacyStore.set("1", forKey: "bs")
        self.legacyStore.set(42, forKey: "i")
        self.legacyStore.set("43", forKey: "is")
        self.legacyStore.set(1.5, forKey: "d")
        self.legacyStore.set("text", forKey: "s")
        self.legacyStore.set(Data([1, 2]), forKey: "data")
        self.legacyStore.set(["a", "b"], forKey: "sa")
        self.legacyStore.set(["a", 1] as [Any], forKey: "mixed")

        let legacy = self.legacy
        XCTAssertEqual(legacy.bool("b"), true)
        XCTAssertEqual(legacy.bool("bs"), true)
        XCTAssertEqual(legacy.int("i"), 42)
        XCTAssertEqual(legacy.int("is"), 43)
        XCTAssertEqual(legacy.double("d"), 1.5)
        XCTAssertEqual(legacy.string("s"), "text")
        XCTAssertNil(legacy.string("i"))
        XCTAssertEqual(legacy.data("data"), Data([1, 2]))
        XCTAssertEqual(legacy.stringArray("sa"), ["a", "b"])
        XCTAssertNil(legacy.stringArray("mixed"))
        XCTAssertNil(legacy.bool("absent"))
    }

    func testLegacyAccountProfileKey() {
        XCTAssertEqual(RGLegacyDefaults.sanitizedAccountText(RGAccountID(rawValue: 123)), "AccountRecordId_rawValue__123_")
        XCTAssertEqual(RGLegacyDefaults.sanitizedAccountText(RGAccountID(rawValue: -5)), "AccountRecordId_rawValue___5_")

        let profile: [String: Any] = ["RayMode.isEnabled": true]
        self.legacyStore.set(profile, forKey: "RG.accountConfigs.snapshots.raygram.AccountRecordId_rawValue__123_")
        let loaded = self.legacy.legacyAccountProfile(for: RGAccountID(rawValue: 123))
        XCTAssertEqual(loaded?["RayMode.isEnabled"] as? Bool, true)
        XCTAssertNil(self.legacy.legacyAccountProfile(for: RGAccountID(rawValue: 124)))
    }

    /// With the old profiles on, the shared keys belong to the active account only.
    func testLegacyAccountValue() {
        let active = RGAccountID(rawValue: 123)
        let other = RGAccountID(rawValue: 124)
        let otherWithProfile = RGAccountID(rawValue: 125)
        self.legacyStore.set("777", forKey: "RG.hyperlinkSpoof.targetId")
        self.legacyStore.set(["RG.hyperlinkSpoof.targetId": "555"], forKey: "RG.accountConfigs.snapshots.raygram.AccountRecordId_rawValue__123_")
        self.legacyStore.set(["RayMode.isEnabled": true], forKey: "RG.accountConfigs.snapshots.raygram.AccountRecordId_rawValue__125_")

        // Profiles off: everybody has the shared value.
        XCTAssertEqual(self.legacy.legacyAccountValue("RG.hyperlinkSpoof.targetId", for: active) as? String, "777")
        XCTAssertEqual(self.legacy.legacyAccountValue("RG.hyperlinkSpoof.targetId", for: other) as? String, "777")

        self.legacyStore.set(true, forKey: "RG.accountConfigs.enabled.raygram")
        self.legacyStore.set("AccountRecordId_rawValue__123_", forKey: "RG.accountConfigs.activeAccountId.raygram")
        // The active account: the live shared value, not its older profile.
        XCTAssertEqual(self.legacy.legacyAccountValue("RG.hyperlinkSpoof.targetId", for: active) as? String, "777")
        // Others: their profile only.
        XCTAssertNil(self.legacy.legacyAccountValue("RG.hyperlinkSpoof.targetId", for: other))
        XCTAssertNil(self.legacy.legacyAccountValue("RG.hyperlinkSpoof.targetId", for: otherWithProfile))
        XCTAssertEqual(self.legacy.legacyAccountValue("RayMode.isEnabled", for: otherWithProfile) as? Bool, true)
    }
}
