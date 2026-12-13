import Foundation
import SwiftSignalKit
import XCTest

/// Settings used only by these tests. Declared once: a second declaration of a key asserts.
enum RGTestSettings {
    static let toggle = RGSetting<Bool>("test.toggle", default: false)
    static let counter = RGSetting<Int>("test.counter", default: 7)
    static let title = RGSetting<String>("test.title", default: "")
    static let optionalText = RGSetting<String?>("test.optionalText", default: nil)
    static let list = RGSetting<[String]>("test.list", default: [])
    static let peers = RGSetting<Set<RGPeerKey>>("test.peers", default: [])
    static let shared = RGSetting<Bool>("test.sharedFlag", default: false, scope: .appGroup, flags: [.extensions])
    static let secret = RGSetting<String>("test.secret", default: "", flags: [.noExport])
    static let restart = RGSetting<Bool>("test.restart", default: false, flags: [.requiresRestart])
    static let exceptions = RGAccountSetting<[String]>("test.exceptions", default: [])
    static let accountToggle = RGAccountSetting<Bool>("test.accountToggle", default: false)
    static let accountSecret = RGAccountSetting<String>("test.accountSecret", default: "", flags: [.noExport])

    static func touchAll() {
        let _ = RGTestSettings.toggle
        let _ = RGTestSettings.counter
        let _ = RGTestSettings.title
        let _ = RGTestSettings.optionalText
        let _ = RGTestSettings.list
        let _ = RGTestSettings.peers
        let _ = RGTestSettings.shared
        let _ = RGTestSettings.secret
        let _ = RGTestSettings.restart
        let _ = RGTestSettings.exceptions
        let _ = RGTestSettings.accountToggle
        let _ = RGTestSettings.accountSecret
    }
}

final class RGSettingsStoreTests: XCTestCase {
    private var directory: RGTestDirectory!

    override func setUp() {
        super.setUp()
        RGTestSettings.touchAll()
        self.directory = RGTestDirectory()
        RGSettingsStore.shared.resetForTesting(environment: self.directory.environment())
    }

    override func tearDown() {
        RGSettingsStore.shared.flushSynchronously()
        RGSettingsStore.shared.resetForTesting(environment: nil)
        self.directory.remove()
        self.directory = nil
        super.tearDown()
    }

    private func reload(process: RGProcessKind = .app) {
        RGSettingsStore.shared.flushSynchronously()
        RGSettingsStore.shared.resetForTesting(environment: self.directory.environment(process: process))
    }

    // MARK: - Values and signals

    func testDefaultSetResetAndIsDefault() {
        XCTAssertEqual(RGTestSettings.counter.value, 7)
        XCTAssertTrue(RGTestSettings.counter.isDefault)

        RGTestSettings.counter.set(42)
        XCTAssertEqual(RGTestSettings.counter.value, 42)
        XCTAssertFalse(RGTestSettings.counter.isDefault)

        RGTestSettings.counter.reset()
        XCTAssertEqual(RGTestSettings.counter.value, 7)
        XCTAssertTrue(RGTestSettings.counter.isDefault)
    }

    func testOptionalAndCollectionValues() {
        RGTestSettings.optionalText.set("a")
        RGTestSettings.list.set(["x", "y"])
        let peer = RGPeerKey(namespace: 2, id: 1234567890)!
        RGTestSettings.peers.set([peer])
        self.reload()
        XCTAssertEqual(RGTestSettings.optionalText.value, "a")
        XCTAssertEqual(RGTestSettings.list.value, ["x", "y"])
        XCTAssertEqual(RGTestSettings.peers.value, [peer])

        RGTestSettings.optionalText.set(nil)
        self.reload()
        XCTAssertNil(RGTestSettings.optionalText.value)
    }

    func testSignalDeliversCurrentValueThenDistinctChanges() {
        RGTestSettings.counter.set(1)
        let recorder = RGSignalRecorder(RGTestSettings.counter.signal)
        RGTestSettings.counter.set(2)
        RGTestSettings.counter.set(2)
        RGTestSettings.counter.set(3)
        RGTestSettings.counter.set(1)
        XCTAssertEqual(recorder.values, [1, 2, 3, 1])
        recorder.dispose()
        RGTestSettings.counter.set(9)
        XCTAssertEqual(recorder.values, [1, 2, 3, 1])
    }

    func testRevisionGrowsOnEveryChange() {
        let recorder = RGSignalRecorder(RGSettingsStore.shared.revision)
        XCTAssertEqual(recorder.values.count, 1)
        RGTestSettings.toggle.set(true)
        RGTestSettings.toggle.set(true)
        RGTestSettings.title.set("x")
        let values = recorder.values
        XCTAssertEqual(values.count, 3)
        XCTAssertTrue(values[1] > values[0] && values[2] > values[1])
        recorder.dispose()
    }

    // MARK: - Files

    func testGlobalValueIsWrittenAndReloaded() {
        RGTestSettings.title.set("hello")
        RGSettingsStore.shared.flushSynchronously()
        let stored = self.directory.storedValues(self.directory.globalFilePath)
        XCTAssertEqual(stored?["test.title"] as? String, "hello")

        RGSettingsStore.shared.resetForTesting(environment: nil)
        XCTAssertEqual(RGTestSettings.title.value, "")
        RGSettingsStore.shared.resetForTesting(environment: self.directory.environment())
        XCTAssertEqual(RGTestSettings.title.value, "hello")
    }

    func testDefaultValuesAreNotWritten() {
        RGTestSettings.toggle.set(true)
        RGSettingsStore.shared.flushSynchronously()
        XCTAssertEqual(self.directory.storedValues(self.directory.globalFilePath)?["test.toggle"] as? Bool, true)

        RGTestSettings.toggle.set(false)
        RGSettingsStore.shared.flushSynchronously()
        let stored = self.directory.storedValues(self.directory.globalFilePath)
        XCTAssertNotNil(stored)
        XCTAssertNil(stored?["test.toggle"])
    }

    func testUnknownKeysSurviveRewrite() {
        self.directory.writeFile(self.directory.globalFilePath, "{\"version\":1,\"values\":{\"future.feature\":{\"a\":[1,2]},\"test.counter\":11}}")
        self.reload()
        XCTAssertEqual(RGTestSettings.counter.value, 11)

        RGTestSettings.counter.set(12)
        RGSettingsStore.shared.flushSynchronously()
        let stored = self.directory.storedValues(self.directory.globalFilePath)
        XCTAssertEqual(stored?["test.counter"] as? Int, 12)
        let future = stored?["future.feature"] as? [String: Any]
        XCTAssertEqual(future?["a"] as? [Int], [1, 2])
    }

    func testWritesAreCoalesced() {
        for value in 0 ..< 50 {
            RGTestSettings.counter.set(100 + value)
        }
        // Nothing is on disk before the coalescing delay.
        XCTAssertNil(self.directory.storedValues(self.directory.globalFilePath))

        let written = self.expectation(description: "coalesced write")
        DispatchQueue.main.asyncAfter(deadline: .now() + RGSettingsStore.coalescingDelay + 0.5) {
            written.fulfill()
        }
        self.wait(for: [written], timeout: 5.0)
        RGSettingsStore.shared.flushSynchronously()
        XCTAssertEqual(self.directory.storedValues(self.directory.globalFilePath)?["test.counter"] as? Int, 149)
    }

    func testFlushWritesWithoutWaitingForTheDelay() {
        RGTestSettings.counter.set(5)
        RGSettingsStore.shared.flush()
        RGSettingsStore.shared.flushSynchronously()
        XCTAssertEqual(self.directory.storedValues(self.directory.globalFilePath)?["test.counter"] as? Int, 5)
    }

    func testAppGroupScopeGoesToSharedFile() {
        RGTestSettings.shared.set(true)
        RGSettingsStore.shared.flushSynchronously()
        XCTAssertEqual(self.directory.storedValues(self.directory.sharedFilePath)?["test.sharedFlag"] as? Bool, true)
        XCTAssertNil(self.directory.storedValues(self.directory.globalFilePath)?["test.sharedFlag"])
    }

    func testExtensionReadsOnlyTheSharedFile() {
        RGTestSettings.shared.set(true)
        RGTestSettings.title.set("app only")
        self.reload(process: .notificationService)
        XCTAssertTrue(RGTestSettings.shared.value)
        XCTAssertEqual(RGTestSettings.title.value, "")
    }

    /// iOS keeps the notification service's process between pushes while the app changes the files:
    /// the extension reads them again on the next push (shared.json and the push account's file).
    func testExtensionReadsChangedFilesAgain() {
        let account = RGAccountID(rawValue: 303)
        let basePath = self.directory.makeDirectory("telegram-data", "account-303")
        let accountFile = RGSettingsStore.accountFilePath(basePath: basePath)
        RGSettingsStore.shared.registerAccount(account, basePath: basePath)
        RGTestSettings.shared.set(true)
        RGTestSettings.accountToggle.set(true, for: account)
        self.reload(process: .notificationService)
        RGSettingsStore.shared.registerAccount(account, basePath: basePath)
        XCTAssertTrue(RGTestSettings.shared.value)
        XCTAssertTrue(RGTestSettings.accountToggle.value(for: account))

        let recorder = RGSignalRecorder(RGTestSettings.shared.signal)
        self.directory.writeFile(self.directory.sharedFilePath, "{\"version\":1,\"values\":{}}")
        self.directory.writeFile(accountFile, "{\"version\":1,\"values\":{}}")
        RGSettingsStore.shared.reloadFromDisk()
        XCTAssertFalse(RGTestSettings.shared.value)
        XCTAssertFalse(RGTestSettings.accountToggle.value(for: account))
        XCTAssertEqual(recorder.values, [true, false])
        recorder.dispose()

        // The next push registers the account again: its file is read again too.
        self.directory.writeFile(accountFile, "{\"version\":1,\"values\":{\"test.accountToggle\":true}}")
        RGSettingsStore.shared.registerAccount(account, basePath: basePath)
        XCTAssertTrue(RGTestSettings.accountToggle.value(for: account))
        // Extensions still never write.
        XCTAssertEqual(self.directory.storedValues(accountFile)?["test.accountToggle"] as? Bool, true)
    }

    /// In the app memory is the truth (it may hold changes not written yet): no reload.
    func testAppDoesNotReloadFromDisk() {
        RGTestSettings.shared.set(true)
        self.directory.writeFile(self.directory.sharedFilePath, "{\"version\":1,\"values\":{}}")
        RGSettingsStore.shared.reloadFromDisk()
        XCTAssertTrue(RGTestSettings.shared.value)
    }

    func testDamagedFileIsMovedAsideAndDefaultsAreUsed() {
        self.directory.writeFile(self.directory.globalFilePath, "{not json")
        self.reload()
        XCTAssertEqual(RGTestSettings.counter.value, 7)
        XCTAssertTrue(FileManager.default.fileExists(atPath: self.directory.globalFilePath + ".damaged"))

        RGTestSettings.counter.set(8)
        RGSettingsStore.shared.flushSynchronously()
        XCTAssertEqual(self.directory.storedValues(self.directory.globalFilePath)?["test.counter"] as? Int, 8)
    }

    func testNewerFileFormatIsNeverOverwritten() {
        let text = "{\"version\":2,\"values\":{\"test.counter\":21}}"
        self.directory.writeFile(self.directory.globalFilePath, text)
        self.reload()
        XCTAssertEqual(RGTestSettings.counter.value, 21)
        RGTestSettings.counter.set(22)
        RGSettingsStore.shared.flushSynchronously()
        let data = FileManager.default.contents(atPath: self.directory.globalFilePath)
        XCTAssertEqual(data.map { String(decoding: $0, as: UTF8.self) }, text)
    }

    func testStoredValueOfAnotherTypeReadsTheDefault() {
        self.directory.writeFile(self.directory.globalFilePath, "{\"version\":1,\"values\":{\"test.counter\":\"seven\"}}")
        self.reload()
        XCTAssertEqual(RGTestSettings.counter.value, 7)
    }

    // MARK: - Accounts

    func testAccountValuesAreSeparateAndLiveInTheAccountDirectory() {
        let first = RGAccountID(rawValue: 101)
        let second = RGAccountID(rawValue: -202)
        let firstPath = self.directory.makeDirectory("telegram-data", "account-101")
        let secondPath = self.directory.makeDirectory("telegram-data", "account-202")
        RGSettingsStore.shared.registerAccount(first, basePath: firstPath)
        RGSettingsStore.shared.registerAccount(second, basePath: secondPath)
        XCTAssertEqual(RGSettingsStore.shared.registeredAccounts, [second, first])

        RGTestSettings.exceptions.set(["0:1"], for: first)
        XCTAssertEqual(RGTestSettings.exceptions.value(for: first), ["0:1"])
        XCTAssertEqual(RGTestSettings.exceptions.value(for: second), [])
        XCTAssertTrue(RGTestSettings.exceptions.isDefault(for: second))

        RGSettingsStore.shared.flushSynchronously()
        let firstFile = RGSettingsStore.accountFilePath(basePath: firstPath)
        XCTAssertEqual(self.directory.storedValues(firstFile)?["test.exceptions"] as? [String], ["0:1"])
        XCTAssertNil(self.directory.storedValues(RGSettingsStore.accountFilePath(basePath: secondPath)))
        XCTAssertNil(self.directory.storedValues(self.directory.globalFilePath)?["test.exceptions"])

        RGSettingsStore.shared.unregisterAccount(first)
        XCTAssertEqual(RGTestSettings.exceptions.value(for: first), [])
        RGSettingsStore.shared.registerAccount(first, basePath: firstPath)
        XCTAssertEqual(RGTestSettings.exceptions.value(for: first), ["0:1"])
    }

    func testAccountSignalIsPerAccount() {
        let first = RGAccountID(rawValue: 1)
        let second = RGAccountID(rawValue: 2)
        RGSettingsStore.shared.registerAccount(first, basePath: self.directory.makeDirectory("a1"))
        RGSettingsStore.shared.registerAccount(second, basePath: self.directory.makeDirectory("a2"))
        let recorder = RGSignalRecorder(RGTestSettings.accountToggle.signal(for: first))
        RGTestSettings.accountToggle.set(true, for: second)
        RGTestSettings.accountToggle.set(true, for: first)
        RGTestSettings.accountToggle.set(false, for: first)
        XCTAssertEqual(recorder.values, [false, true, false])
        recorder.dispose()
    }

    func testWriteForUnregisteredAccountIsIgnored() {
        let account = RGAccountID(rawValue: 77)
        RGTestSettings.accountToggle.set(true, for: account)
        XCTAssertFalse(RGTestSettings.accountToggle.value(for: account))
    }

    func testRemovedAccountDirectoryIsNotRecreated() {
        let account = RGAccountID(rawValue: 5)
        let basePath = self.directory.makeDirectory("telegram-data", "account-5")
        RGSettingsStore.shared.registerAccount(account, basePath: basePath)
        RGTestSettings.accountToggle.set(true, for: account)
        try? FileManager.default.removeItem(atPath: basePath)
        RGSettingsStore.shared.unregisterAccount(account)
        RGSettingsStore.shared.flushSynchronously()
        XCTAssertFalse(FileManager.default.fileExists(atPath: basePath))
    }

    // MARK: - Export / import / reset

    func testExportSkipsSecretsAndImportRestores() {
        let account = RGAccountID(rawValue: 9)
        RGSettingsStore.shared.registerAccount(account, basePath: self.directory.makeDirectory("acc9"))
        RGTestSettings.counter.set(33)
        RGTestSettings.title.set("exported")
        RGTestSettings.secret.set("hash")
        RGTestSettings.exceptions.set(["2:5"], for: account)
        RGTestSettings.accountSecret.set("token", for: account)

        let data = RGSettingsStore.shared.exportData(accounts: [account])
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains("test.secret"))
        XCTAssertFalse(text.contains("test.accountSecret"))
        XCTAssertTrue(text.contains("test.counter"))

        RGSettingsStore.shared.resetAll(accounts: [account])
        XCTAssertEqual(RGTestSettings.counter.value, 7)
        XCTAssertEqual(RGTestSettings.exceptions.value(for: account), [])
        // Secrets survive "reset all".
        XCTAssertEqual(RGTestSettings.secret.value, "hash")
        XCTAssertEqual(RGTestSettings.accountSecret.value(for: account), "token")

        let diff: RGSettingsImportDiff
        do {
            diff = try RGSettingsStore.shared.importPreview(data)
        } catch {
            XCTFail("import preview failed: \(error)")
            return
        }
        let counterChange = diff.changes.first(where: { $0.key == "test.counter" })
        XCTAssertEqual(counterChange?.oldValue, "7")
        XCTAssertEqual(counterChange?.newValue, "33")
        XCTAssertEqual(counterChange?.scope, .global)
        let accountChange = diff.changes.first(where: { $0.key == "test.exceptions" })
        XCTAssertEqual(accountChange?.account, account)
        XCTAssertEqual(accountChange?.scope, .account)
        XCTAssertNil(diff.changes.first(where: { $0.key == "test.toggle" }), "unchanged values are not in the diff")

        RGSettingsStore.shared.applyImport(diff)
        XCTAssertEqual(RGTestSettings.counter.value, 33)
        XCTAssertEqual(RGTestSettings.title.value, "exported")
        XCTAssertEqual(RGTestSettings.exceptions.value(for: account), ["2:5"])
    }

    func testImportBumpsRevisionOnce() {
        RGTestSettings.counter.set(1)
        RGTestSettings.title.set("a")
        let data = RGSettingsStore.shared.exportData(accounts: [])
        RGSettingsStore.shared.resetAll(accounts: [])
        let diff = try? RGSettingsStore.shared.importPreview(data)
        XCTAssertEqual(diff?.changes.count, 2)
        let recorder = RGSignalRecorder(RGSettingsStore.shared.revision)
        if let diff = diff {
            RGSettingsStore.shared.applyImport(diff)
        }
        XCTAssertEqual(recorder.values.count, 2)
        recorder.dispose()
    }

    func testImportRejectsForeignAndNewerFiles() {
        XCTAssertThrowsError(try RGSettingsStore.shared.importPreview(Data("not json".utf8))) { error in
            XCTAssertEqual(error as? RGSettingsImportError, .invalidFormat)
        }
        XCTAssertThrowsError(try RGSettingsStore.shared.importPreview(Data("{\"format\":\"other\",\"version\":1}".utf8))) { error in
            XCTAssertEqual(error as? RGSettingsImportError, .invalidFormat)
        }
        XCTAssertThrowsError(try RGSettingsStore.shared.importPreview(Data("{\"format\":\"raygram.settings\",\"version\":2}".utf8))) { error in
            XCTAssertEqual(error as? RGSettingsImportError, .unsupportedVersion(2))
        }
    }

    func testImportSortsOutUnknownSecretAndMistypedKeys() {
        let text = """
        {"format":"raygram.settings","version":1,
         "global":{"test.counter":"many","test.secret":"stolen","nobody.knows":1,"test.toggle":true},
         "appGroup":{},"accounts":{}}
        """
        guard let diff = try? RGSettingsStore.shared.importPreview(Data(text.utf8)) else {
            XCTFail("import preview failed")
            return
        }
        XCTAssertEqual(diff.unknownKeys, ["nobody.knows"])
        XCTAssertEqual(diff.skippedKeys, ["test.counter", "test.secret"])
        XCTAssertEqual(diff.changes.map { $0.key }, ["test.toggle"])
        RGSettingsStore.shared.applyImport(diff)
        XCTAssertEqual(RGTestSettings.secret.value, "")
        XCTAssertTrue(RGTestSettings.toggle.value)
    }

    func testImportMapsTheOnlyAccountSection() {
        let here = RGAccountID(rawValue: 1000)
        RGSettingsStore.shared.registerAccount(here, basePath: self.directory.makeDirectory("acc1000"))
        let text = """
        {"format":"raygram.settings","version":1,"global":{},"appGroup":{},
         "accounts":{"555":{"test.accountToggle":true}}}
        """
        guard let diff = try? RGSettingsStore.shared.importPreview(Data(text.utf8)) else {
            XCTFail("import preview failed")
            return
        }
        XCTAssertEqual(diff.unmatchedAccounts, [])
        XCTAssertEqual(diff.changes.first?.account, here)

        let other = RGAccountID(rawValue: 2000)
        RGSettingsStore.shared.registerAccount(other, basePath: self.directory.makeDirectory("acc2000"))
        guard let ambiguous = try? RGSettingsStore.shared.importPreview(Data(text.utf8)) else {
            XCTFail("import preview failed")
            return
        }
        XCTAssertEqual(ambiguous.unmatchedAccounts, [RGAccountID(rawValue: 555)])
        guard let mapped = try? RGSettingsStore.shared.importPreview(Data(text.utf8), accountMapping: [RGAccountID(rawValue: 555): other]) else {
            XCTFail("import preview failed")
            return
        }
        XCTAssertEqual(mapped.changes.first?.account, other)
    }

    // MARK: - Registry

    func testRegistryKnowsDeclaredSettings() {
        let _ = RGLocalization.languageOverride
        let keys = RGSettingsStore.shared.registeredKeys
        XCTAssertTrue(keys.contains("test.toggle"))
        XCTAssertTrue(keys.contains("test.exceptions"))
        XCTAssertTrue(keys.contains("core.language"))
        XCTAssertTrue(RGTestSettings.restart.flags.contains(.requiresRestart))
        XCTAssertEqual(RGTestSettings.shared.scope, .appGroup)
    }

    #if DEBUG
    func testUnreadSettingsAreReported() {
        let _ = RGTestSettings.toggle.value
        let unread = RGSettingsStore.shared.debugUnreadKeys()
        XCTAssertFalse(unread.contains("test.toggle"))
        XCTAssertTrue(unread.contains("test.restart"), "declared, shown in a menu, never read: a dead toggle")
    }
    #endif

    func testKeyValidation() {
        XCTAssertTrue(RGSettingsStore.isValidKey("rayMode.hideReadReceipts"))
        XCTAssertTrue(RGSettingsStore.isValidKey("a.b.c2"))
        XCTAssertFalse(RGSettingsStore.isValidKey("rayMode"))
        XCTAssertFalse(RGSettingsStore.isValidKey("RayMode.x"))
        XCTAssertFalse(RGSettingsStore.isValidKey("ray-mode.x"))
        XCTAssertFalse(RGSettingsStore.isValidKey("rayMode..x"))
        XCTAssertFalse(RGSettingsStore.isValidKey("rayMode.x "))
    }

    func testReadIsCheap() {
        RGTestSettings.toggle.set(true)
        let iterations = 1_000_000
        var count = 0
        let start = CFAbsoluteTimeGetCurrent()
        for _ in 0 ..< iterations {
            if RGTestSettings.toggle.value {
                count += 1
            }
        }
        let perRead = (CFAbsoluteTimeGetCurrent() - start) / Double(iterations)
        XCTAssertEqual(count, iterations)
        // Generous bound for unoptimized test builds; the target in release is tens of nanoseconds.
        XCTAssertLessThan(perRead, 2.0e-6)
    }
}
