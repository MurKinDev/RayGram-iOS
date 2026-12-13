import Foundation
import XCTest

private struct RGTestStringsDataSource: RGAppStringsDataSource {
    let tables: [String: String]

    var languages: [String] {
        return ["en", "ru", "uk", "ar"].filter { self.tables[$0] != nil }
    }

    func chunks(for language: String) -> [String]? {
        guard let table = self.tables[language] else {
            return nil
        }
        return [table]
    }
}

final class RGLocalizationTests: XCTestCase {
    private var directory: RGTestDirectory!

    override func setUp() {
        super.setUp()
        self.directory = RGTestDirectory()
        RGSettingsStore.shared.resetForTesting(environment: self.directory.environment())
        RGLocalization.languageOverride.set("")
    }

    override func tearDown() {
        RGLocalization.languageOverride.set("")
        RGLocalization.shared.setTelegramLanguageCode("en")
        RGSettingsStore.shared.flushSynchronously()
        RGSettingsStore.shared.resetForTesting(environment: nil)
        self.directory.remove()
        super.tearDown()
    }

    private func makeLocalization() -> RGLocalization {
        let en = """
        {"t.title":"Title","t.only":"English only","t.deleted":"Deleted {date}","t.braces":"{{literal}} {name}",
         "t.files#one":"{count} file","t.files#other":"{count} files","t.named#one":"{count} file in {folder}","t.named#other":"{count} files in {folder}",
         "core.languageNativeName":"English"}
        """
        let ru = """
        {"t.title":"Заголовок","t.deleted":"Удалено {date}",
         "t.files#one":"{count} файл","t.files#few":"{count} файла","t.files#many":"{count} файлов","t.files#other":"{count} файла",
         "t.named#other":"{count} файлов в {folder}",
         "core.languageNativeName":"Русский"}
        """
        let uk = "{\"core.languageNativeName\":\"Українська\"}"
        return RGLocalization(dataSource: RGTestStringsDataSource(tables: ["en": en, "ru": ru, "uk": uk]))
    }

    func testSubstitutionIsNamedAndNeverRescanned() {
        XCTAssertEqual(RGLocalization.substitute("Deleted {date}", [("date", "today")]), "Deleted today")
        XCTAssertEqual(RGLocalization.substitute("{{x}} {a}", [("a", "{b}"), ("b", "no")]), "{x} {b}")
        XCTAssertEqual(RGLocalization.substitute("{missing} {a}", [("a", "1")]), "{missing} 1")
        XCTAssertEqual(RGLocalization.substitute("50% done %@", []), "50% done %@")
        XCTAssertEqual(RGLocalization.substitute("unclosed {a", [("a", "1")]), "unclosed {a")
    }

    func testPluralRules() {
        let ru: [(Int, RGPluralCategory)] = [(0, .many), (1, .one), (2, .few), (4, .few), (5, .many), (11, .many), (12, .many), (14, .many), (21, .one), (22, .few), (111, .many), (112, .many), (-1, .one)]
        for (count, category) in ru {
            XCTAssertEqual(RGPluralRules.category(for: count, language: "ru"), category, "ru \(count)")
            XCTAssertEqual(RGPluralRules.category(for: count, language: "uk"), category, "uk \(count)")
        }
        let ar: [(Int, RGPluralCategory)] = [(0, .zero), (1, .one), (2, .two), (3, .few), (10, .few), (11, .many), (99, .many), (100, .other), (102, .other), (103, .few)]
        for (count, category) in ar {
            XCTAssertEqual(RGPluralRules.category(for: count, language: "ar"), category, "ar \(count)")
        }
        XCTAssertEqual(RGPluralRules.category(for: 1, language: "en"), .one)
        XCTAssertEqual(RGPluralRules.category(for: 0, language: "en"), .other)
        XCTAssertEqual(RGPluralRules.category(for: Int.min, language: "ru"), .many)
    }

    func testLanguageResolution() {
        let localization = self.makeLocalization()
        XCTAssertEqual(localization.languageCode, "en")
        localization.setTelegramLanguageCode("ru-RU")
        XCTAssertEqual(localization.languageCode, "ru")
        localization.setTelegramLanguageCode("ru-raw")
        XCTAssertEqual(localization.languageCode, "ru")
        localization.setTelegramLanguageCode("de")
        XCTAssertEqual(localization.languageCode, "en")

        localization.setTelegramLanguageCode("ru")
        RGLocalization.languageOverride.set("uk")
        XCTAssertEqual(localization.languageCode, "uk")
        RGLocalization.languageOverride.set("xx")
        XCTAssertEqual(localization.languageCode, "ru")
        RGLocalization.languageOverride.set("")
        XCTAssertEqual(localization.languageCode, "ru")
    }

    func testLanguageSignal() {
        let localization = self.makeLocalization()
        let recorder = RGSignalRecorder(localization.languageCodeSignal)
        localization.setTelegramLanguageCode("ru")
        localization.setTelegramLanguageCode("ru-RU")
        localization.setTelegramLanguageCode("en")
        XCTAssertEqual(recorder.values, ["en", "ru", "en"])
        recorder.dispose()
    }

    func testLookupFallsBackToEnglishNeverToRussian() {
        let localization = self.makeLocalization()
        localization.setTelegramLanguageCode("ru")
        XCTAssertEqual(localization.string("t.title"), "Заголовок")
        XCTAssertEqual(localization.string("t.only"), "English only")
        XCTAssertEqual(localization.string("t.nowhere"), "t.nowhere")
        XCTAssertEqual(localization.format("t.deleted", [("date", "вчера")]), "Удалено вчера")
        XCTAssertEqual(localization.format("t.braces", [("name", "x")]), "{literal} x")

        localization.setTelegramLanguageCode("uk")
        XCTAssertEqual(localization.string("t.title"), "Title")
    }

    func testPluralLookup() {
        let localization = self.makeLocalization()
        XCTAssertEqual(localization.plural("t.files", count: 1, []), "1 file")
        XCTAssertEqual(localization.plural("t.files", count: 3, []), "3 files")
        localization.setTelegramLanguageCode("ru")
        XCTAssertEqual(localization.plural("t.files", count: 1, []), "1 файл")
        XCTAssertEqual(localization.plural("t.files", count: 3, []), "3 файла")
        XCTAssertEqual(localization.plural("t.files", count: 25, []), "25 файлов")
        // A missing form falls back to "other" of the same language.
        XCTAssertEqual(localization.plural("t.named", count: 1, [("folder", "Документы")]), "1 файлов в Документы")
        localization.setTelegramLanguageCode("uk")
        XCTAssertEqual(localization.plural("t.named", count: 2, [("folder", "Docs")]), "2 files in Docs")
        XCTAssertEqual(localization.plural("t.none", count: 2, []), "t.none")
    }

    func testAvailableLanguagesAreNamedInThemselves() {
        let localization = self.makeLocalization()
        XCTAssertEqual(localization.availableLanguages, [
            RGLanguageInfo(code: "en", nativeName: "English"),
            RGLanguageInfo(code: "ru", nativeName: "Русский"),
            RGLanguageInfo(code: "uk", nativeName: "Українська")
        ])
    }

    /// The committed generated tables parse and every language has the core keys.
    func testGeneratedTables() {
        for language in RGAppStringsData.languages {
            let chunks = RGAppStringsData.chunks(for: language) ?? []
            XCTAssertFalse(chunks.isEmpty, language)
            for chunk in chunks {
                let object = try? JSONSerialization.jsonObject(with: Data(chunk.utf8), options: [])
                XCTAssertNotNil(object as? [String: String], language)
            }
        }
        let localization = RGLocalization(dataSource: RGGeneratedStringsDataSource())
        XCTAssertEqual(localization.availableLanguages.map { $0.code }, ["en", "ru", "uk", "ar"])
        localization.setTelegramLanguageCode("ru")
        XCTAssertEqual(localization.string("core.requiresRestart"), "Нужен перезапуск")
        XCTAssertEqual(localization.format("core.import.unsupportedVersion", [("version", "2")]).contains("(формат 2)"), true)
    }

    func testGeneratedAccessorsFollowTheSharedLanguage() {
        RGLocalization.shared.setTelegramLanguageCode("en")
        XCTAssertEqual(RGAppStrings.Core.requiresRestart, "Restart required")
        RGLocalization.shared.setTelegramLanguageCode("ru")
        XCTAssertEqual(RGAppStrings.Core.requiresRestart, "Нужен перезапуск")
        XCTAssertEqual(RGSettingsImportError.unsupportedVersion(3).localizedText, RGAppStrings.Core.Import.unsupportedVersion(version: "3"))
        RGLocalization.shared.setTelegramLanguageCode("en")
    }

    /// The summary on the right of «Скрыть в сообщениях» / «Скрыть в шапке чата» (W5-CMP2): both
    /// numbers land in every language.
    func testHiddenCountSummary() {
        let expected: [(String, String)] = [
            ("ru", "скрыто: 2 из 4"),
            ("en", "hidden: 2 of 4"),
            ("uk", "приховано: 2 з 4"),
            ("ar", "مخفي: 2 من 4")
        ]
        for (language, text) in expected {
            RGLocalization.shared.setTelegramLanguageCode(language)
            XCTAssertEqual(RGAppStrings.Appearance.Messages.hiddenCount(selected: "2", total: "4"), text, language)
        }
        RGLocalization.shared.setTelegramLanguageCode("en")
    }
}
