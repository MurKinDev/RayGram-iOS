import XCTest

final class RGMenuSearchRankingTests: XCTestCase {
    private struct Entry: RGMenuSearchable {
        let title: String
        var keywords: [String] = []
        var subtitle: String?
        var path: [String] = []
        var target = "root"
        var focusRowId: String?
    }

    private func titles(_ query: String, _ entries: [Entry]) -> [String] {
        return rgRankMenuSearch(query: query, entries: entries).map { $0.title }
    }

    func testDirectHitsExcludeTheCategorySummaryAndUnrelatedChildren() {
        let vpn = ["More", "Subscription VPN"]
        let entries = [
            Entry(title: "More", subtitle: "VPN, badges, gifts and RayGram settings"),
            Entry(title: "Subscription VPN", path: ["More"]),
            Entry(title: "VPN by subscription", path: vpn),
            Entry(title: "Servers and subscriptions", keywords: ["vpn, proxy, vless"], path: vpn),
            Entry(title: "Don't use the proxy with a VPN", path: vpn),
            Entry(title: "Send installation ID", path: vpn)
        ]
        XCTAssertEqual(self.titles(" Vpn ", entries), [
            "VPN by subscription", "Subscription VPN", "Don't use the proxy with a VPN", "Servers and subscriptions"
        ])
        XCTAssertEqual(self.titles("vpn id", entries), ["Send installation ID"])
        XCTAssertTrue(self.titles("vpn", [entries[5]]).isEmpty)
    }

    func testShortQueriesAndWordBoundaries() {
        let entries = [Entry(title: "Video"), Entry(title: "Idle"), Entry(title: "Show ID"), Entry(title: "ID")]
        XCTAssertEqual(self.titles("id", entries), ["ID", "Show ID", "Idle"])
        XCTAssertTrue(self.titles(" -  ", entries).isEmpty)
    }

    func testAllTermsAreRequiredInAnyOrder() {
        let entries = [
            Entry(title: "Скрыть истории", path: ["Список чатов"]),
            Entry(title: "Скрыть папки", path: ["Список чатов"]),
            Entry(title: "Скрыть истории", path: ["Профиль"])
        ]
        XCTAssertEqual(self.titles("  чатов   исто  ", entries), ["Скрыть истории"])
        XCTAssertEqual(self.titles("папки скрыть", entries), ["Скрыть папки"])
        XCTAssertTrue(self.titles("истории папки", entries).isEmpty)
    }

    func testDescriptionsAndSubstringsAreFallbacks() {
        let entries = [
            Entry(title: "Автоблокировка"),
            Entry(title: "Пароль", subtitle: "Блокировка чатов"),
            Entry(title: "Доступ", keywords: ["замок, пароль"])
        ]
        XCTAssertEqual(self.titles("блокировка", entries), ["Автоблокировка"])
        XCTAssertEqual(self.titles("чатов", entries), ["Пароль"])
        XCTAssertEqual(self.titles("замок", entries), ["Доступ"])
        XCTAssertEqual(self.titles("черный", [Entry(title: "Чёрный фон")]), ["Чёрный фон"])
    }

    func testOnlyOneTypoInALongWordWhenNoBetterResultExists() {
        let entries = [Entry(title: "Папки внизу")]
        for query in ["папик", "папкии", "папке", "папки внзиу"] {
            XCTAssertEqual(self.titles(query, entries), ["Папки внизу"], query)
        }
        XCTAssertEqual(self.titles("истори", [Entry(title: "Истории")]), ["Истории"])
        XCTAssertEqual(self.titles("увдомления", [Entry(title: "Уведомления")]), ["Уведомления"])
        XCTAssertTrue(self.titles("папик внзиу", entries).isEmpty)
        XCTAssertTrue(self.titles("папи", entries).isEmpty)
        XCTAssertEqual(self.titles("папик", entries + [Entry(title: "Папик")]), ["Папик"])
    }

    func testPreferFocusedLinkOnlyOnTheSameScreen() {
        let entries = [
            Entry(title: "Запись", target: "calls"),
            Entry(title: "Запись", target: "calls", focusRowId: "record"),
            Entry(title: "Запись", target: "voice")
        ]
        let results = rgRankMenuSearch(query: "запись", entries: entries)
        XCTAssertEqual(results.map { $0.target }, ["calls", "voice"])
        XCTAssertEqual(results.first?.focusRowId, "record")
    }
}
