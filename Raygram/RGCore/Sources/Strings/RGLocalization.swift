import Foundation
import SwiftSignalKit

/// A language RayGram has strings for, named in that language.
public struct RGLanguageInfo: Equatable {
    public let code: String
    public let nativeName: String
}

/// Runtime of the RayGram strings. Code reads strings only through the generated `RGAppStrings`
/// accessors; this class resolves the language and looks keys up.
///
/// Language: the manual override (`core.language`, "" follows Telegram) → Telegram's language as
/// the UI layer reports it → "en". A missing key falls back to English, never to Russian.
/// Region and variant suffixes are dropped (`ru-RU`, `ru-raw` → `ru`).
public final class RGLocalization {
    public static let shared = RGLocalization(dataSource: RGGeneratedStringsDataSource())

    /// "" follows Telegram's language. App Group scope, so the extensions use it too.
    public static let languageOverride = RGSetting<String>("core.language", default: "", scope: .appGroup, flags: [.extensions])

    static let fallbackLanguage = "en"

    private let dataSource: RGAppStringsDataSource
    private let lock = RGUnfairLock()
    private var telegramLanguageCode: String = ""
    /// The language a custom Telegram language pack is built on (`strings.baseLanguageCode`): a pack
    /// has its own code («jdflag»), and RayGram follows the base language then, not English.
    private var telegramBaseLanguageCode: String = ""
    private var resolvedLanguageCode: String = RGLocalization.fallbackLanguage
    private var tables: [String: [String: String]] = [:]
    private let languageCell = RGValueCell<String>(RGLocalization.fallbackLanguage)
    private var overrideDisposable: Disposable?

    init(dataSource: RGAppStringsDataSource) {
        self.dataSource = dataSource
        self.resolve()
        // Resolution is thread-safe, so the change is applied on the writer's thread at once.
        self.overrideDisposable = RGLocalization.languageOverride.signal.start(next: { [weak self] _ in
            self?.resolve()
        })
    }

    deinit {
        self.overrideDisposable?.dispose()
    }

    /// From the UI layer whenever Telegram's `PresentationData` changes
    /// (`presentationData.strings.primaryComponent.languageCode`).
    /// `baseCode` — `presentationData.strings.baseLanguageCode`, the base of a custom language pack.
    public func setTelegramLanguageCode(_ code: String, baseCode: String = "") {
        let normalized = RGLocalization.normalizedLanguageCode(code)
        let normalizedBase = RGLocalization.normalizedLanguageCode(baseCode)
        let changed = self.lock.withLock { () -> Bool in
            if self.telegramLanguageCode == normalized && self.telegramBaseLanguageCode == normalizedBase {
                return false
            }
            self.telegramLanguageCode = normalized
            self.telegramBaseLanguageCode = normalizedBase
            return true
        }
        if changed {
            self.resolve()
        }
    }

    /// Resolved: override ?? Telegram's ?? "en".
    public var languageCode: String {
        return self.lock.withLock {
            return self.resolvedLanguageCode
        }
    }

    /// The resolved language first, then every change.
    public var languageCodeSignal: Signal<String, NoError> {
        return self.languageCell.signal()
    }

    /// Languages with RayGram strings, each named in itself, for the language picker.
    public var availableLanguages: [RGLanguageInfo] {
        return self.dataSource.languages.map { code in
            let name = self.table(for: code)["core.languageNativeName"] ?? code
            return RGLanguageInfo(code: code, nativeName: name)
        }
    }

    // MARK: - Lookup (used by the generated accessors)

    func string(_ key: String) -> String {
        let language = self.languageCode
        if let value = self.table(for: language)[key] {
            return value
        }
        if language != RGLocalization.fallbackLanguage, let value = self.table(for: RGLocalization.fallbackLanguage)[key] {
            return value
        }
        RGLog.debug("strings", "missing string \(key)")
        return key
    }

    func format(_ key: String, _ arguments: [(String, String)]) -> String {
        return RGLocalization.substitute(self.string(key), arguments)
    }

    func plural(_ key: String, count: Int, _ arguments: [(String, String)]) -> String {
        let language = self.languageCode
        var template = RGLocalization.pluralTemplate(self.table(for: language), key: key, category: RGPluralRules.category(for: count, language: language))
        if template == nil && language != RGLocalization.fallbackLanguage {
            let fallback = RGLocalization.fallbackLanguage
            template = RGLocalization.pluralTemplate(self.table(for: fallback), key: key, category: RGPluralRules.category(for: count, language: fallback))
        }
        var allArguments = arguments
        allArguments.append(("count", String(count)))
        guard let resolvedTemplate = template else {
            RGLog.debug("strings", "missing plural \(key)")
            return key
        }
        return RGLocalization.substitute(resolvedTemplate, allArguments)
    }

    /// One table per language, parsed once from the generated JSON chunks.
    func table(for language: String) -> [String: String] {
        if let table = self.lock.withLock({ self.tables[language] }) {
            return table
        }
        var table: [String: String] = [:]
        for chunk in self.dataSource.chunks(for: language) ?? [] {
            guard let object = (try? JSONSerialization.jsonObject(with: Data(chunk.utf8), options: [])) as? [String: String] else {
                assertionFailure("Damaged string table of \(language)")
                continue
            }
            table.merge(object, uniquingKeysWith: { current, _ in current })
        }
        return self.lock.withLock { () -> [String: String] in
            if let existing = self.tables[language] {
                return existing
            }
            self.tables[language] = table
            return table
        }
    }

    // MARK: - Pure helpers

    static func normalizedLanguageCode(_ code: String) -> String {
        let lowercased = code.lowercased()
        if let separator = lowercased.firstIndex(where: { $0 == "-" || $0 == "_" }) {
            return String(lowercased[lowercased.startIndex ..< separator])
        }
        return lowercased
    }

    /// Named substitution: `{name}` → value, `{{` / `}}` → literal braces. Values are inserted as
    /// is and never scanned again; nothing goes through `String(format:)`.
    static func substitute(_ template: String, _ arguments: [(String, String)]) -> String {
        if !template.contains("{") && !template.contains("}") {
            return template
        }
        var result = ""
        var index = template.startIndex
        while index < template.endIndex {
            let character = template[index]
            let next = template.index(after: index)
            if character == "{" {
                if next < template.endIndex && template[next] == "{" {
                    result.append("{")
                    index = template.index(after: next)
                    continue
                }
                if let close = template[next...].firstIndex(of: "}") {
                    let name = String(template[next ..< close])
                    if let argument = arguments.first(where: { $0.0 == name }) {
                        result.append(argument.1)
                        index = template.index(after: close)
                        continue
                    }
                }
            } else if character == "}" {
                if next < template.endIndex && template[next] == "}" {
                    result.append("}")
                    index = template.index(after: next)
                    continue
                }
            }
            result.append(character)
            index = next
        }
        return result
    }

    static func pluralTemplate(_ table: [String: String], key: String, category: RGPluralCategory) -> String? {
        if let value = table["\(key)#\(category.rawValue)"] {
            return value
        }
        if let value = table["\(key)#other"] {
            return value
        }
        for fallback in RGPluralCategory.allCases {
            if let value = table["\(key)#\(fallback.rawValue)"] {
                return value
            }
        }
        return nil
    }

    private func resolve() {
        let override = RGLocalization.normalizedLanguageCode(RGLocalization.languageOverride.value)
        let supported = self.dataSource.languages
        let code = self.lock.withLock { () -> String in
            let resolved: String
            if !override.isEmpty && supported.contains(override) {
                resolved = override
            } else if supported.contains(self.telegramLanguageCode) {
                resolved = self.telegramLanguageCode
            } else if supported.contains(self.telegramBaseLanguageCode) {
                resolved = self.telegramBaseLanguageCode
            } else {
                resolved = RGLocalization.fallbackLanguage
            }
            self.resolvedLanguageCode = resolved
            return resolved
        }
        self.languageCell.update(code)
    }
}

/// CLDR plural categories.
public enum RGPluralCategory: String, CaseIterable {
    case zero
    case one
    case two
    case few
    case many
    case other
}

/// CLDR cardinal rules for whole numbers in the languages RayGram ships.
enum RGPluralRules {
    static func category(for count: Int, language: String) -> RGPluralCategory {
        let n = count.magnitude
        switch language {
        case "ru", "uk", "be":
            let mod10 = n % 10
            let mod100 = n % 100
            if mod10 == 1 && mod100 != 11 {
                return .one
            }
            if mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14) {
                return .few
            }
            return .many
        case "ar":
            if n == 0 {
                return .zero
            }
            if n == 1 {
                return .one
            }
            if n == 2 {
                return .two
            }
            let mod100 = n % 100
            if mod100 >= 3 && mod100 <= 10 {
                return .few
            }
            if mod100 >= 11 {
                return .many
            }
            return .other
        default:
            return n == 1 ? .one : .other
        }
    }
}

protocol RGAppStringsDataSource {
    var languages: [String] { get }
    func chunks(for language: String) -> [String]?
}

struct RGGeneratedStringsDataSource: RGAppStringsDataSource {
    var languages: [String] {
        return RGAppStringsData.languages
    }

    func chunks(for language: String) -> [String]? {
        return RGAppStringsData.chunks(for: language)
    }
}
