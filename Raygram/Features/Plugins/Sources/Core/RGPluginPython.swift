import Foundation
import JavaScriptCore

/// Shared immutable source only. Each enabled Python plugin gets its own
/// interpreter and module state inside its existing JavaScriptCore VM.
struct RGPluginPython {
    static let resources = Result<RGPluginPython, Error>(catching: { try RGPluginPython() })

    let scripts: [(url: URL, source: String)]
    let sdk: String
    let compat: [String: String]

    private static func resource(_ name: String) throws -> URL {
        let base = (name as NSString).lastPathComponent
        if let url = Bundle.main.url(forResource: base, withExtension: nil) {
            return url
        }
        #if os(macOS)
        // swift_test runs as a macOS executable with Bazel data runfiles.
        let environment = ProcessInfo.processInfo.environment
        if let root = environment["TEST_SRCDIR"], let workspace = environment["TEST_WORKSPACE"] {
            let directory = URL(fileURLWithPath: root).appendingPathComponent(workspace)
                .appendingPathComponent("Raygram/Features/Plugins/Python")
            return (name.hasPrefix("RGBrython") ? directory.appendingPathComponent("Vendor") : directory)
                .appendingPathComponent(name)
        }
        #endif
        throw RGPluginRuntimeError.script("Missing Python runtime resource: \(name)")
    }

    private init() throws {
        self.scripts = try ["RGPythonEnvironment.js", "RGBrython.min.js", "RGBrythonModules.js", "RGPythonBridge.js"].map { name in
            let url = try Self.resource(name)
            return (url: url, source: try String(contentsOf: url, encoding: .utf8))
        }
        self.sdk = try String(contentsOf: Self.resource("RGPythonSDK.py"), encoding: .utf8)
        self.compat = try [
            ("base_plugin", "Compat/base_plugin.py"),
            ("client_utils", "Compat/client_utils.py"),
            ("android_utils", "Compat/android_utils.py"),
            ("ui_bulletin", "Compat/ui_bulletin.py"),
            ("ui_alert", "Compat/ui_alert.py"),
            ("typing", "Compat/typing.py"),
            ("base64", "Compat/base64.py"),
            ("uuid", "Compat/uuid.py"),
            ("extera_text_formatting", "Compat/extera_text_formatting.py"),
            ("extera_classes", "Compat/extera_classes.py"),
            ("file_utils", "Compat/file_utils.py"),
            ("markdown_utils", "Compat/markdown_utils.py"),
            ("hook_utils", "Compat/hook_utils.py"),
            ("log_utils", "Compat/log_utils.py"),
            ("urllib_parse", "Compat/urllib_parse.py"),
            ("re", "Compat/re.py"),
            ("datetime", "Compat/datetime.py"),
            ("collections", "Compat/collections.py")
        ].reduce(into: [String: String]()) { result, item in
            result[item.0] = try String(contentsOf: Self.resource(item.1), encoding: .utf8)
        }
    }

    /// Include only a known exception class and a numeric plugin frame. Raw
    /// tracebacks can contain message bodies, URLs, credentials or plugin output.
    static func errorHint(_ trace: String) -> String? {
        let types = ["AttributeError", "ImportError", "ModuleNotFoundError", "KeyError", "NameError",
                     "TypeError", "ValueError", "IndexError", "SyntaxError", "IndentationError",
                     "PermissionError", "NotImplementedError", "UnboundLocalError", "RuntimeError"]
        let lines = trace.prefix(4096).split(whereSeparator: \.isNewline)
        guard let type = types.first(where: { type in lines.contains { $0.hasPrefix(type + ":") } }) else { return nil }
        for line in lines.reversed() {
            guard let marker = line.range(of: "main.py#plugin\", line "),
                  let number = Int(line[marker.upperBound...].prefix(while: { $0.isNumber })),
                  (1...99999).contains(number) else { continue }
            return "\(type), line \(number)"
        }
        return type
    }

    /// Strict subset for model output only. No plugin code, SDK code, permissions,
    /// native callbacks, timers or access to the user's existing plugin state.
    static func rewriteDiagnostic(source: String, expectedID: String?) -> String? {
        guard source.utf8.count <= 128 * 1024, !source.utf8.contains(0) else {
            return "Output must be a single UTF-8 Python file under 128 KiB without NUL characters."
        }
        guard source.hasPrefix("# @language python\n") else { return "Start with # @language python" }
        do {
            let metadata = try RGPluginMetadataParser.parse(code: source)
            guard metadata.isPython else { return "Python source required." }
            if let expectedID, metadata.id != expectedID { return "Use __id__ = \"\(expectedID)\" and no # @id override." }
            if let unknown = metadata.permissions.first(where: { RGPluginPermission(rawValue: $0) == nil }) {
                return "Unknown permission: \(unknown)"
            }
            let python = try Self.resources.get()
            let url = try Self.resource("RGPythonPreflight.js")
            let checker: JSContext? = JSContext()
            guard let context = checker else { return "Python checker unavailable." }
            context.evaluateScript(RGPluginPolyfills.preludeScript)
            for script in python.scripts where ["RGPythonEnvironment.js", "RGBrython.min.js"].contains(script.url.lastPathComponent) {
                context.evaluateScript(script.source, withSourceURL: script.url)
            }
            context.evaluateScript(try String(contentsOf: url, encoding: .utf8), withSourceURL: url)
            guard let check = context.objectForKeyedSubscript("__rgCheckPython"),
                  let result = check.call(withArguments: [source, python.sdk, metadata.id, metadata.permissions]),
                  result.isString, let message = result.toString() else {
                return "Could not check the Python file. Simplify the implementation."
            }
            return message.isEmpty ? nil : String(message.prefix(1200))
        } catch {
            return String(String(describing: error).prefix(300))
        }
    }
}
