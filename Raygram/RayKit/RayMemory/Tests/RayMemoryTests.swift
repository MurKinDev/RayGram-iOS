import Foundation
import XCTest
import RayContracts

final class RayMemoryTests: XCTestCase {
    func testCanonicalKeepsMeaning() {
        XCTAssertEqual(RayMemoryText.canonical("  ВЁЛ   отчёт "), RayMemoryText.canonical("вел отчет"))
        XCTAssertNotEqual(RayMemoryText.canonical("Люблю кофе"), RayMemoryText.canonical("Не люблю кофе"))
        XCTAssertNotEqual(RayMemoryText.canonical("1.2"), RayMemoryText.canonical("12"))
        XCTAssertEqual(RayMemoryText.tokens("Феникса PHOENIX"), ["феникс", "phoenix"])
    }

    func testBoundedLiteralMatch() {
        XCTAssertNil(RayMemoryText.match("и the OR * \""))
        XCTAssertEqual(RayMemoryText.match("NEAR(\"Сыр\" OR сыр*)"), "\"near\" OR \"сыр\"")
        let long = (0..<2000).map { "word" + String($0) }.joined(separator: " ")
        XCTAssertEqual(RayMemoryText.match(long)?.components(separatedBy: " OR ").count, 16)
        XCTAssertLessThanOrEqual(RayMemoryText.match(String(repeating: "x", count: 30000))?.count ?? 0, 66)
    }

    func testRejectWithoutTruncation() throws {
        XCTAssertThrowsError(try RayMemoryText.validated(" \n", tags: []))
        XCTAssertThrowsError(try RayMemoryText.validated("ok\0bad", tags: []))
        XCTAssertThrowsError(try RayMemoryText.validated(String(repeating: "ф", count: 501), tags: []))
        XCTAssertThrowsError(try RayMemoryText.validated("ok", tags: Array(repeating: "tag", count: 9)))
        XCTAssertThrowsError(try RayMemoryText.validated("ok", tags: [String(repeating: "a", count: 33)]))
        let result = try RayMemoryText.validated("  Кофе  ", tags: [" напитки "])
        XCTAssertEqual(result.0, "Кофе")
        XCTAssertEqual(result.1, ["напитки"])
    }

    func testRequestCannotDispatchWithRevokedConsent() async {
        var request = RayModelRequest(messages: [], tools: [], temperature: nil, maxOutputTokens: nil, stream: false)
        request.validity = { @Sendable in false }
        do {
            try await request.checkBeforeDispatch()
            XCTFail("revoked")
        } catch { XCTAssertTrue(error is CancellationError) }
    }
}
