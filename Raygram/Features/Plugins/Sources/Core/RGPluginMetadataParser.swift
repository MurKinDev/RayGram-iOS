import Foundation

public enum RGPluginMetadataError: Error, Equatable, CustomStringConvertible {
    case emptyCode
    case fileTooLarge
    case missingId
    case invalidId(String)
    case androidImport(String, Int)

    public var description: String {
        switch self {
        case .emptyCode:
            return "Plugin source code is empty"
        case .fileTooLarge:
            return "Plugin file exceeds maximum allowed size"
        case .missingId:
            return "Plugin metadata must declare an @id (or __id__)"
        case let .invalidId(value):
            return "Invalid plugin id: \(value)"
        case let .androidImport(module, line):
            return "Line \(line): \(module) requires an Android API. Port this plugin to RayGram for iOS."
        }
    }
}

/// Extracts metadata without executing plugin code or loading an interpreter.
///
/// Supported styles (can be mixed):
/// 1. Header annotations:
///    ```js
///    // ==RayGramPlugin==
///    // @id          my_plugin
///    // @name        My Plugin
///    // @version     1.0.0
///    // @author      Author
///    // @description Does cool stuff
///    // @minVersion  13.2
///    // @icon        Chat/Context Menu/Sparkles
///    // @permissions network, messages
///    // ==/RayGramPlugin==
///    ```
/// 2. Top-level exteraGram-style declarations:
///    `const __id__ = "my_plugin";` / `var __name__ = "...";`
/// 3. Literal fields in `definePlugin({ id: "...", name: "..." })` / `module.exports = { id: "...", ... }`
public enum RGPluginMetadataParser {
    public static let maxPluginBytes = 2 * 1024 * 1024

    public static func isValidId(_ id: String) -> Bool {
        guard !id.isEmpty, id.count <= 80, id != ".", id != ".." else {
            return false
        }
        return id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" || $0 == ".") }
    }

    public static func sanitizeId(_ raw: String) -> String {
        let filtered = raw.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" || $0 == ".") }
        if filtered.isEmpty {
            return "plugin_\(abs(raw.hashValue))"
        }
        return String(filtered.prefix(80))
    }

    public static func parse(code: String, fallbackFileName: String? = nil) throws -> RGPluginMetadata {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw RGPluginMetadataError.emptyCode
        }
        if code.utf8.count > RGPluginMetadataParser.maxPluginBytes {
            throw RGPluginMetadataError.fileTooLarge
        }

        var fields: [String: String] = [:]

        let lines = code.split(maxSplits: 120, omittingEmptySubsequences: false, whereSeparator: \.isNewline).prefix(120)
        let ext = ((fallbackFileName ?? "") as NSString).pathExtension.lowercased()
        let python = RGPluginFileFormats.pythonExtensions.contains(ext) || lines.contains {
            let line = String($0).trimmingCharacters(in: .whitespaces)
            return line.lowercased() == "# @language python" || line.hasPrefix("from base_plugin import ") || line.hasPrefix("from raygram import ")
        }

        // Python decorators are executable syntax, never metadata.
        for rawLine in lines {
            var line = String(rawLine).trimmingCharacters(in: .whitespaces)
            if python {
                guard line.hasPrefix("#") else { continue }
                line = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("/**") {
                line = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("/*") {
                line = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("//") {
                line = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("*") {
                line = String(line.dropFirst(1)).trimmingCharacters(in: .whitespaces)
            }

            guard line.hasPrefix("@") else {
                continue
            }
            let afterAt = String(line.dropFirst())
            let parts = afterAt.split(maxSplits: 1, omittingEmptySubsequences: true, whereSeparator: { $0 == " " || $0 == "\t" || $0 == ":" })
            guard let keyRaw = parts.first else {
                continue
            }
            let key = String(keyRaw).lowercased()
            let value = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespaces) : ""
            if !value.isEmpty && fields[key] == nil {
                fields[key] = value
            }
        }

        // 2. Fallback: `__id__ = "..."`, `__name__ = "..."`, etc.
        let dunderKeys = [
            "id": "__id__",
            "name": "__name__",
            "version": "__version__",
            "author": "__author__",
            "description": "__description__",
            "minversion": "__min_version__",
            "icon": "__icon__"
        ]
        for (normalizedKey, symbol) in dunderKeys where fields[normalizedKey] == nil {
            if python {
                fields[normalizedKey] = firstCapture(pattern: #"^\#(symbol)[ \t]*=[ \t]*(["'])([^"'\r\n]*)\1"#, group: 2, in: code)
            } else if let extracted = RGPluginMetadataParser.extractJSAssignment(symbol: symbol, in: code) {
                fields[normalizedKey] = extracted
            }
        }

        // 3. Fallback: simple `id: "..."`, `name: "..."` inside `definePlugin({ ... })` / `registerPlugin({ ... })` / `module.exports = { ... }`.
        for key in ["id", "name", "version", "author", "description", "minVersion", "icon"] where !python {
            let lower = key.lowercased()
            if fields[lower] == nil, let extracted = RGPluginMetadataParser.extractObjectProperty(key: key, in: code) {
                fields[lower] = extracted
            }
        }

        var id = (fields["id"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if id.isEmpty, !python, let fallbackFileName, RGPluginFileFormats.isAutoDetectedChatFileName(fallbackFileName) {
            let base = ((fallbackFileName as NSString).lastPathComponent as NSString).deletingPathExtension
            let cleanBase = base.hasSuffix(".rg") ? String(base.dropLast(3)) : base
            if !cleanBase.isEmpty {
                id = RGPluginMetadataParser.sanitizeId(cleanBase)
            }
        }
        guard !id.isEmpty else {
            throw RGPluginMetadataError.missingId
        }
        guard RGPluginMetadataParser.isValidId(id) else {
            throw RGPluginMetadataError.invalidId(id)
        }

        let name = (fields["name"]?.isEmpty == false ? fields["name"]! : id)
        let version = (fields["version"]?.isEmpty == false ? fields["version"]! : "1.0.0")
        let author = fields["author"] ?? ""
        let description = fields["description"] ?? ""
        let minVersion = fields["minversion"] ?? fields["min_version"]
        let icon = fields["icon"]
        if python {
            // A diagnostic for common Android-only imports, not a security check.
            let pattern = #"(?m)^[ \t]*(?:from|import)[ \t]+((?:java|android|hook_utils|org\.telegram|com\.exteragram|com\.chaquo)(?:\.\w+)*)\b"#
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: code, range: NSRange(code.startIndex ..< code.endIndex, in: code)),
               let range = Range(match.range(at: 1), in: code) {
                let line = 1 + code[..<range.lowerBound].lazy.filter(\.isNewline).count
                throw RGPluginMetadataError.androidImport(String(code[range]), line)
            }
            // Legacy .plugin files have no RayGram permission header. Request
            // composer in the preview; installation still leaves the plugin off.
            if fields["permissions"] == nil,
               code.range(of: #"(?m)^from[ \t]+base_plugin[ \t]+import\b"#, options: .regularExpression) != nil,
               code.range(of: #"(?m)^[ \t]+self\.add_on_send_message_hook[ \t]*\("#, options: .regularExpression) != nil,
               code.range(of: #"(?m)^[ \t]+def[ \t]+on_send_message_hook[ \t]*\("#, options: .regularExpression) != nil {
                fields["permissions"] = "composer"
            }
        }
        let permissionsRaw = fields["permissions"] ?? ""
        let permissions = permissionsRaw
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        return RGPluginMetadata(
            id: id,
            name: name,
            version: version,
            author: author,
            description: description,
            minAppVersion: minVersion,
            icon: icon,
            permissions: permissions,
            language: python ? .python : nil
        )
    }

    private static func extractJSAssignment(symbol: String, in code: String) -> String? {
        let escaped = NSRegularExpression.escapedPattern(for: symbol)
        let pattern = "(?:const|let|var|globalThis\\.|)\\s*\(escaped)\\s*=\\s*([\"'`])((?:\\\\.|(?!\\1).)*)\\1"
        return RGPluginMetadataParser.firstCapture(pattern: pattern, group: 2, in: code)
    }

    private static func extractObjectProperty(key: String, in code: String) -> String? {
        let escaped = NSRegularExpression.escapedPattern(for: key)
        // Limit scan to first 4000 chars so we do not accidentally match nested config objects later.
        let head = String(code.prefix(4000))
        let pattern = "(?:^|[,{\\s])[\"']?\(escaped)[\"']?\\s*:\\s*([\"'`])((?:\\\\.|(?!\\1).)*)\\1"
        return RGPluginMetadataParser.firstCapture(pattern: pattern, group: 2, in: head)
    }

    private static func firstCapture(pattern: String, group: Int, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]) else {
            return nil
        }
        let nsRange = NSRange(text.startIndex ..< text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: nsRange), group < match.numberOfRanges else {
            return nil
        }
        let range = match.range(at: group)
        guard range.location != NSNotFound, let swiftRange = Range(range, in: text) else {
            return nil
        }
        return String(text[swiftRange])
            .replacingOccurrences(of: "\\\"", with: "\"")
            .replacingOccurrences(of: "\\'", with: "'")
            .replacingOccurrences(of: "\\n", with: "\n")
    }
}
