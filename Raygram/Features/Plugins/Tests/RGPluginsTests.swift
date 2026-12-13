import Foundation
import XCTest

final class RGPluginsTests: XCTestCase {
    private final class Host: RGPluginRuntimeHost {
        var onInvoke: ((String, [RGJSONValue], @escaping () -> Bool, @escaping (Result<RGJSONValue, Error>) -> Void) -> Void)?

        func invoke(_ operation: String, arguments: [RGJSONValue], isActive: @escaping () -> Bool, completion: @escaping (Result<RGJSONValue, Error>) -> Void) {
            self.onInvoke?(operation, arguments, isActive, completion)
        }

        func parseMarkdown(_ text: String) -> RGJSONValue { .object(["text": .string(text), "entities": .array([])]) }
    }

    private func makeStorage() -> RGPluginStorage {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        self.addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let storage = RGPluginStorage(paths: RGPluginPaths(rootDirectory: root.path))
        storage.bootstrap()
        return storage
    }

    private func makeRuntime(_ storage: RGPluginStorage, _ code: String, grants: Set<RGPluginPermission> = [], host: Host? = nil) throws -> RGPluginJSRuntime {
        let record = try storage.savePlugin(metadata: RGPluginMetadata(id: "tests.sample", name: "Tests"), code: code)
        let runtime = RGPluginJSRuntime(record: record, storage: storage, logs: RGPluginLogStore(), grants: grants, host: host)
        self.addTeardownBlock { runtime.unload() }
        let loaded = self.expectation(description: "Loaded")
        runtime.load(code: code) { result in
            if case let .failure(error) = result { XCTFail(error.localizedDescription) }
            loaded.fulfill()
        }
        self.wait(for: [loaded], timeout: 5)
        return runtime
    }

    func testMetadataAndUpdatedCodeRequiresEnable() throws {
        let storage = self.makeStorage()
        let code = "// @id tests.sample\n// @name Sample\n// @permissions network, ui\nconsole.log('sample');"
        let metadata = try RGPluginMetadataParser.parse(code: code)
        XCTAssertEqual(metadata.permissions, ["network", "ui"])
        let first = try storage.savePlugin(metadata: metadata, code: code)
        XCTAssertFalse(first.enabled)
        XCTAssertTrue(storage.setPluginEnabled(metadata.id, enabled: true)?.enabled == true)
        let next = try storage.savePlugin(metadata: metadata, code: code + "\n// update")
        XCTAssertFalse(next.enabled)
        XCTAssertNotEqual(first.fileName, next.fileName)
        XCTAssertEqual(storage.readCode(for: metadata.id), code + "\n// update")
        XCTAssertThrowsError(try storage.savePlugin(metadata: RGPluginMetadata(id: "TESTS.sample", name: "Collision"), code: code))
        XCTAssertFalse(RGPluginFileFormats.isAutoDetectedChatFileName("script.js"))
        XCTAssertTrue(RGPluginFileFormats.isAutoDetectedChatFileName("script.RG.JS"))
    }

    func testStorageAndSafeModeSurviveBootstrap() {
        let storage = self.makeStorage()
        XCTAssertFalse(storage.consumeCrashDuringBootMarker())
        storage.beginBootMarker()
        storage.setSafeMode(true)
        XCTAssertTrue(storage.setSetting(pluginId: "tests.sample", key: "flag", value: .bool(true)))
        XCTAssertTrue(storage.setStorageValue(pluginId: "tests.sample", key: "number", value: .number(1)))
        XCTAssertFalse(storage.setStorageValue(pluginId: "tests.sample", key: "oversized", value: .string(String(repeating: "a", count: 1_100_000))))
        let reopened = RGPluginStorage(paths: storage.paths)
        XCTAssertTrue(reopened.consumeCrashDuringBootMarker())
        XCTAssertFalse(reopened.consumeCrashDuringBootMarker())
        XCTAssertTrue(reopened.isSafeMode)
        XCTAssertEqual(reopened.getSetting(pluginId: "tests.sample", key: "flag"), .bool(true))
        XCTAssertEqual(reopened.getStorageValue(pluginId: "tests.sample", key: "number"), .number(1))
    }

    func testLifecycleSettingsAndAsyncHook() throws {
        let storage = self.makeStorage()
        let code = """
        definePlugin({
            counter: 0,
            onLoad() {
                this.counter = 1;
                let unexpected = setTimeout(() => rg.storage.set('unexpected', true), 50);
                clearTimeout(unexpected);
            },
            createSettings() {
                return [rg.ui.settings.Switch({ key: 'enabled', text: 'Enabled', default: true }),
                        rg.ui.settings.Text({ text: 'Advanced', createSubScreen: () => [rg.ui.settings.Header('Advanced')] })];
            },
            async onWillSendText(event) {
                await rg.utils.sleep(5);
                return {text: event.text + ' ' + this.counter};
            }
        });
        """
        let runtime = try self.makeRuntime(storage, code, grants: [.composer])
        XCTAssertEqual(runtime.snapshot.settings.first?.defaultValue, .bool(true))
        XCTAssertEqual(runtime.snapshot.hookKinds, [.willSendText])
        let next = self.expectation(description: "Hook settled")
        runtime.invoke(.willSendText, payload: ["text": .string("hello")]) { output in
            XCTAssertEqual(output, .object(["text": .string("hello 1")]))
            next.fulfill()
        }
        let settings = self.expectation(description: "Subscreen loaded")
        runtime.settingRows(parent: "1") { rows in
            XCTAssertEqual(rows.first?.title, "Advanced")
            settings.fulfill()
        }
        self.wait(for: [next, settings], timeout: 3)
        XCTAssertNil(storage.getStorageValue(pluginId: runtime.record.metadata.id, key: "unexpected"))
    }

    func testFetchAndConfirmPromiseBridge() throws {
        let storage = self.makeStorage()
        let host = Host()
        host.onInvoke = { operation, arguments, isActive, completion in
            XCTAssertTrue(isActive())
            switch operation {
            case "fetch":
                XCTAssertEqual(arguments.first, .string("https://example.com/"))
                completion(.success(.object(["status": .number(200), "body": .string("{\"ok\":true}")])))
            case "ui.alert": completion(.success(.string("confirm")))
            default: XCTFail("Unexpected operation: \(operation)")
            }
        }
        _ = try self.makeRuntime(storage, """
        definePlugin({ async onLoad() {
            const response = await fetch('https://example.com/');
            const data = await response.json();
            rg.storage.set('confirmed', data.ok && await rg.ui.confirm({message: 'Continue?'}));
        }});
        """, grants: [.network, .ui], host: host)
        XCTAssertEqual(storage.getStorageValue(pluginId: "tests.sample", key: "confirmed"), .bool(true))
    }

    func testNativePermissionDeniedBeforeHostDispatch() throws {
        let storage = self.makeStorage()
        let host = Host()
        host.onInvoke = { _, _, _, _ in XCTFail("Denied operation reached the native host") }
        _ = try self.makeRuntime(storage, """
        definePlugin({ async onLoad() {
            try { await fetch('https://example.com/'); }
            catch (error) { rg.storage.set('denied', error.message.includes('network')); }
        }});
        """, host: host)
        XCTAssertEqual(storage.getStorageValue(pluginId: "tests.sample", key: "denied"), .bool(true))
    }

    func testLateReplyAfterUnloadIsIgnored() throws {
        let storage = self.makeStorage()
        let host = Host()
        let started = self.expectation(description: "Native request received")
        var isActive: (() -> Bool)?
        var reply: ((Result<RGJSONValue, Error>) -> Void)?
        host.onInvoke = { operation, _, active, complete in
            XCTAssertEqual(operation, "telegram.getSelf")
            isActive = active
            reply = complete
            started.fulfill()
        }
        let runtime = try self.makeRuntime(storage, """
        definePlugin({ onAppEvent() { rg.telegram.getSelf().then(() => rg.storage.set('late', true)); } });
        """, grants: [.messages], host: host)
        runtime.invoke(.appEvent, payload: [:])
        self.wait(for: [started], timeout: 3)
        runtime.unload()
        XCTAssertFalse(isActive?() ?? true)
        reply?(.success(.object(["id": .string("9223372036854775807")])))
        XCTAssertNil(storage.getStorageValue(pluginId: runtime.record.metadata.id, key: "late"))
    }
}
