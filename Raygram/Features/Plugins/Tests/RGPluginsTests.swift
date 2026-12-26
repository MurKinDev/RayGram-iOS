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

    private func makeRuntime(_ storage: RGPluginStorage, _ code: String, grants: Set<RGPluginPermission> = [], host: Host? = nil, language: RGPluginMetadata.Language? = nil) throws -> RGPluginJSRuntime {
        let record = try storage.savePlugin(metadata: RGPluginMetadata(id: "tests.sample", name: "Tests", language: language), code: code)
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

    func testPythonImportAndReplacement() throws {
        let storage = self.makeStorage()
        let code = """
        from base_plugin import BasePlugin
        __id__ = "tests.sample"
        __name__ = "Test"
        class Example(BasePlugin):
            def on_plugin_load(self):
                self.add_on_send_message_hook()
            def on_send_message_hook(self, account, params): pass
        """
        let metadata = try RGPluginMetadataParser.parse(code: code, fallbackFileName: "example.PLUGIN")
        XCTAssertTrue(metadata.isPython)
        XCTAssertEqual(metadata.name, "Test")
        XCTAssertEqual(metadata.permissions, ["composer"])
        XCTAssertEqual(try RGPluginMetadataParser.parse(code: code), metadata)
        XCTAssertEqual(try RGPluginMetadataParser.parse(code: code, fallbackFileName: "example.rgplug").language, .python)
        XCTAssertNil(try RGPluginMetadataParser.parse(code: "definePlugin({})", fallbackFileName: "example.rgplug").language)
        XCTAssertEqual(try RGPluginMetadataParser.parse(code: "# @permissions ui\n" + code).permissions, ["ui"])
        XCTAssertTrue(try RGPluginMetadataParser.parse(code: code.replacingOccurrences(of: "self.add_", with: "# self.add_")).permissions.isEmpty)
        XCTAssertTrue(RGPluginFileFormats.isAutoDetectedChatFileName("script.RGPLUG"))
        XCTAssertTrue(RGPluginFileFormats.isAutoDetectedChatFileName("legacy.PLUGIN"))
        XCTAssertFalse(RGPluginFileFormats.isAutoDetectedChatFileName("script.py"))
        XCTAssertThrowsError(try RGPluginMetadataParser.parse(code: "print(42)", fallbackFileName: "example.py"))
        XCTAssertThrowsError(try RGPluginMetadataParser.parse(code: "import java.lang\n" + code)) { error in
            XCTAssertEqual(error as? RGPluginMetadataError, .androidImport("java.lang", 1))
        }
        let original = try storage.savePlugin(metadata: metadata, code: code)
        XCTAssertFalse(original.enabled)
        XCTAssertTrue(original.fileName.hasSuffix(".rgplug"))
        let reopened = RGPluginStorage(paths: storage.paths)
        XCTAssertEqual(reopened.record(for: metadata.id)?.metadata, metadata)
        XCTAssertEqual(reopened.readCode(for: metadata.id), code)
        _ = reopened.setPluginEnabled(metadata.id, enabled: true)
        let js = try reopened.savePlugin(metadata: RGPluginMetadata(id: metadata.id, name: "JS"), code: "definePlugin({})")
        XCTAssertFalse(js.enabled)
        XCTAssertTrue(js.fileName.hasSuffix(".rgplug"))
    }

    func testRayPreflight() {
        let trace = "File \"main.py#plugin\", line 14, in on_message_decoration\nKeyError: 'private value'"
        XCTAssertEqual(RGPluginPython.errorHint(trace), "KeyError, line 14")
        XCTAssertNil(RGPluginPython.errorHint("private value"))
        let source = """
        # @language python
        # @permissions composer
        from raygram import BasePlugin
        __id__ = "ray.port.test"
        __name__ = "Test"
        __version__ = "1"
        class Plugin(BasePlugin):
            def on_will_send_text(self, event):
                return {"text": event["text"].upper()}
        """
        func check(_ code: String) -> String? {
            RGPluginPython.rewriteDiagnostic(source: code, expectedID: "ray.port.test")
        }
        XCTAssertNil(check(source))
        XCTAssertNotNil(check(source.replacingOccurrences(of: "ray.port.test", with: "existing")))
        XCTAssertNotNil(check(source.replacingOccurrences(of: "composer", with: "invalid")))
        XCTAssertNotNil(check(source.replacingOccurrences(of: "composer", with: "ui")))
        XCTAssertNotNil(check(source.replacingOccurrences(of: "self, event", with: "self")))
        XCTAssertNotNil(check(source + "\nimport requests"))
        XCTAssertNotNil(check(source + "\nif ("))
        XCTAssertNotNil(check(source + "\nraise RuntimeError()"))
        XCTAssertNil(check(source))
    }

    func testSecretsRequirePermission() throws {
        let storage = self.makeStorage()
        _ = try self.makeRuntime(storage, """
        definePlugin({ onLoad() {
            let saved = rg.secrets.set('token', 'secret-value');
            let fallback = rg.secrets.get('token', 'missing');
            rg.storage.set('denied', saved === false && fallback === 'missing');
        }});
        """)
        XCTAssertEqual(storage.getStorageValue(pluginId: "tests.sample", key: "denied"), .bool(true))
    }

    func testFormSpecParsing() throws {
        let valid: RGJSONValue = .object([
            "title": .string("Settings"),
            "confirmText": .string("Apply"),
            "fields": .array([
                .object(["key": .string("token"), "type": .string("secure"), "label": .string("Token"), "required": .bool(true), "maxLength": .number(160)]),
                .object(["key": .string("note"), "type": .string("multiline"), "label": .string("Note"), "defaultValue": .string("Hi")]),
                .object(["key": .string("enabled"), "type": .string("switch"), "label": .string("Enabled"), "defaultValue": .bool(true)]),
                .object(["key": .string("mode"), "type": .string("select"), "label": .string("Mode"), "items": .array([.string("A"), .string("B")]), "defaultValue": .number(1)])
            ])
        ])
        let spec = try RGPluginFormSpec.parse(valid)
        XCTAssertEqual(spec.fields.count, 4)
        XCTAssertEqual(spec.fields[0].kind, .secure)
        XCTAssertEqual(spec.fields[0].maxLength, 160)
        XCTAssertEqual(spec.fields[1].defaultValue, .string("Hi"))
        XCTAssertEqual(spec.fields[2].defaultValue, .bool(true))
        XCTAssertEqual(spec.fields[3].kind, .select(["A", "B"]))
        XCTAssertEqual(spec.fields[3].defaultValue, .number(1))
        func invalid(_ field: RGJSONValue) -> RGJSONValue {
            return .object(["fields": .array([field])])
        }
        let invalidFields: [RGJSONValue] = [
            .object(["key": .string("x"), "type": .string("unknown"), "label": .string("X")]),
            .object(["key": .string("bad key"), "type": .string("text"), "label": .string("X")]),
            .object(["key": .string("x"), "type": .string("number"), "label": .string("X")]),
            .object(["key": .string("x"), "type": .string("switch"), "label": .string("X"), "defaultValue": .string("yes")]),
            .object(["key": .string("x"), "type": .string("select"), "label": .string("X"), "items": .array([])]),
            .object(["key": .string("x"), "type": .string("select"), "label": .string("X"), "items": .array([.string("A")]), "defaultValue": .number(2)]),
            .object(["key": .string("x"), "type": .string("text"), "label": .string("X"), "maxLength": .number(0)])
        ]
        for bad in invalidFields {
            XCTAssertThrowsError(try RGPluginFormSpec.parse(invalid(bad)))
        }
        XCTAssertThrowsError(try RGPluginFormSpec.parse(.object(["fields": .array([
            .object(["key": .string("x"), "type": .string("text"), "label": .string("X")]),
            .object(["key": .string("x"), "type": .string("text"), "label": .string("Y")])
        ])])))
    }

    func testPluginFileSandbox() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        self.addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let paths = RGPluginPaths(rootDirectory: root.path)
        let store = RGPluginFileStore(paths: paths, pluginId: "tests.sample")
        XCTAssertTrue(store.mkdir("config"))
        XCTAssertTrue(store.writeText("config/a.txt", text: "hello"))
        XCTAssertEqual(store.readText("config/a.txt"), "hello")
        XCTAssertNil(store.readText("../escape.txt"))
        XCTAssertFalse(store.writeText("../escape.txt", text: "no"))
        XCTAssertFalse(store.writeText("/tmp/raygram-escape.txt", text: "no"))
        XCTAssertTrue(store.writeBase64("data.bin", base64: "aGk="))
        XCTAssertEqual(store.readBase64("data.bin"), "aGk=")
        let entries = try XCTUnwrap(store.list(""))
        XCTAssertTrue(entries.contains { entry in
            entry["name"]?.stringValue == "config" && entry["isDir"]?.boolValue == true
        })
        XCTAssertTrue(store.remove("config"))
        XCTAssertFalse(store.exists("config"))
        let storage = RGPluginStorage(paths: paths)
        storage.bootstrap()
        XCTAssertTrue(store.writeText("persisted.txt", text: "value"))
        storage.deletePlugin("tests.sample")
        XCTAssertFalse(store.exists("persisted.txt"))
    }

    func testFormPromptPassesOptionsThroughBridge() throws {
        let host = Host()
        let received = self.expectation(description: "Form options received")
        host.onInvoke = { operation, args, _, completion in
            XCTAssertEqual(operation, "ui.presentForm")
            XCTAssertEqual(args.count, 1)
            if case let .object(options)? = args.first {
                XCTAssertEqual(options["title"], .string("Form"))
            } else {
                XCTFail("Expected form options object")
            }
            received.fulfill()
            completion(.success(.null))
        }
        _ = try self.makeRuntime(self.makeStorage(), """
        definePlugin({ onLoad() {
            rg.ui.presentForm({ title: "Form", fields: [{ key: "name", type: "text", label: "Name" }] });
        }});
        """, grants: [.ui], host: host)
        self.wait(for: [received], timeout: 2)
    }

    func testPythonAsyncHookAndPermissions() throws {
        let host = Host()
        host.onInvoke = { _, _, _, _ in XCTFail("Denied request reached the host") }
        let runtime = try self.makeRuntime(self.makeStorage(), """
        from raygram import BasePlugin, rg, fetch
        class Example(BasePlugin):
            async def on_will_send_text(self, event):
                await rg.utils.sleep(1)
                try:
                    await fetch("https://example.com/")
                except Exception:
                    return {"text": event["text"] + " 👋"}
            def on_incoming_message(self, event):
                pass
        """, grants: [.composer], host: host, language: .python)
        XCTAssertEqual(runtime.snapshot.hookKinds, [.willSendText])
        let done = self.expectation(description: "Python Promise resolved")
        runtime.invoke(.willSendText, payload: ["text": .string("Hi")]) { value in
            XCTAssertEqual(value, .object(["text": .string("Hi 👋")]))
            done.fulfill()
        }
        self.wait(for: [done], timeout: 2)
    }

    func testPythonLegacySendAndSettings() throws {
        let runtime = try self.makeRuntime(self.makeStorage(), """
        from base_plugin import BasePlugin, HookResult, HookStrategy
        from ui.settings import Switch
        class Example(BasePlugin):
            def on_plugin_load(self):
                self.add_on_send_message_hook()
            def create_settings(self):
                return [Switch("test", "Enabled", False, on_change=self.changed)]
            def changed(self, value):
                self.set_setting("enabled", value)
            def on_send_message_hook(self, account, params):
                if self.get_setting("enabled", False):
                    params.message += str(params.peer)
                    return HookResult(strategy=HookStrategy.MODIFY, params=params)
                return HookResult(strategy=HookStrategy.CANCEL)
        """, grants: [.composer], language: .python)
        XCTAssertEqual(runtime.snapshot.settings.first?.defaultValue, .bool(false))
        let payload: [String: RGJSONValue] = ["text": .string("Chat "), "dialogId": .string("-123")]
        let cancel = self.expectation(description: "Cancel")
        runtime.invoke(.willSendText, payload: payload) { value in
            XCTAssertEqual(value, .object(["cancel": .bool(true)]))
            cancel.fulfill()
        }
        runtime.changeSetting("0", value: .bool(true))
        let modify = self.expectation(description: "Modify")
        runtime.invoke(.willSendText, payload: payload) { value in
            XCTAssertEqual(value, .object(["text": .string("Chat -123")]))
            modify.fulfill()
        }
        self.wait(for: [cancel, modify], timeout: 2)
    }

    func testExtendedHostBridgePermissionsAndOperations() throws {
        let storage = self.makeStorage()
        let host = Host()
        var operations: [String] = []
        host.onInvoke = { operation, _, _, completion in
            operations.append(operation)
            completion(.success(.object(["ok": .bool(true)])))
        }
        _ = try self.makeRuntime(storage, """
        definePlugin({
            async onLoad() {
                rg.storage.set('lang', rg.utils.language());
                rg.storage.set('account', rg.accounts.selected());
                await rg.ui.pickFile({ types: ['video'] });
                await rg.telegram.sendMedia('123', 'picked/a.mp4', { mediaType: 'video', round: true });
                await rg.telegram.sendPhoto('123', 'picked/a.jpg', { caption: 'hi' });
                await rg.telegram.searchMessages('123', { fromSelf: true, all: true });
                await rg.telegram.forwardMessages('123', [1, 2], '456', { hideAuthors: true });
                await rg.telegram.pinMessage('123', 0, 1, { silent: true });
                await rg.telegram.archiveChat('123', true);
                await rg.telegram.setMuted('123', true);
                await rg.telegram.markChatRead('123');
                await rg.telegram.markAllChatsRead();
                await rg.ui.pickPeer({ multiple: true });
                await rg.ui.notify({ title: 'Title', body: 'Body' });
                await rg.ui.openProfile('123');
            }
        });
        """, grants: [.ui, .files, .send, .messages, .manage], host: host)
        XCTAssertEqual(storage.getStorageValue(pluginId: "tests.sample", key: "lang"), .string("en"))
        XCTAssertEqual(storage.getStorageValue(pluginId: "tests.sample", key: "account"), .number(0))
        for expected in [
            "ui.pickFile", "telegram.sendMedia", "telegram.sendPhoto", "telegram.searchMessages",
            "telegram.forwardMessages", "telegram.pinMessage", "telegram.archiveChat",
            "telegram.setMuted", "telegram.markChatRead", "telegram.markAllChatsRead",
            "ui.pickPeer", "ui.notify", "ui.openProfile"
        ] {
            XCTAssertTrue(operations.contains(expected), "Missing operation \(expected)")
        }
    }

    func testNewPermissionDeniedBeforeHostDispatch() throws {
        let storage = self.makeStorage()
        let host = Host()
        host.onInvoke = { _, _, _, _ in XCTFail("Denied request reached the native host") }
        _ = try self.makeRuntime(storage, """
        definePlugin({
            async onLoad() {
                try { await rg.ui.pickFile({}); }
                catch (error) { rg.storage.set('pick', error.message.includes('files')); }
                try { await rg.telegram.sendMedia('123', 'picked/a.mp4', {}); }
                catch (error) { rg.storage.set('media', error.message.includes('files')); }
                try { await rg.telegram.markAllChatsRead(); }
                catch (error) { rg.storage.set('manage', error.message.includes('manage')); }
            }
        });
        """, grants: [.ui, .send], host: host)
        XCTAssertEqual(storage.getStorageValue(pluginId: "tests.sample", key: "pick"), .bool(true))
        XCTAssertEqual(storage.getStorageValue(pluginId: "tests.sample", key: "media"), .bool(true))
        XCTAssertEqual(storage.getStorageValue(pluginId: "tests.sample", key: "manage"), .bool(true))
    }

    func testScreenshotHookDiscoveredAndDelivered() throws {
        let storage = self.makeStorage()
        let host = Host()
        host.onInvoke = { _, _, _, _ in XCTFail("Unexpected native operation") }
        let runtime = try self.makeRuntime(storage, """
        definePlugin({ onScreenshot(event) { rg.storage.set('shot', event.timestamp); } });
        """, grants: [], host: host)
        XCTAssertTrue(runtime.snapshot.hookKinds.contains(.screenshot))
        let done = self.expectation(description: "Screenshot hook delivered")
        runtime.invoke(.screenshot, payload: ["timestamp": .number(42)]) { _ in done.fulfill() }
        self.wait(for: [done], timeout: 2)
        XCTAssertEqual(storage.getStorageValue(pluginId: "tests.sample", key: "shot"), .number(42))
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
