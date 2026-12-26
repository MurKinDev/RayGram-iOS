import Foundation
import XCTest

final class RaySkillsTests: XCTestCase {
    func testProposalIsIsolatedAndInstructionsOnlyAppearOnDemand() throws {
        var catalog = RaySkillCatalog()
        let draft = try catalog.propose(name: "Утро", instructions: "Только папка Работа", recipe: .unread)
        XCTAssertThrowsError(try catalog.resolve("/skill Утро"))
        try catalog.publish(draft)
        let restored = try JSONDecoder().decode(RaySkillCatalog.self, from: JSONEncoder().encode(catalog)).validated()
        XCTAssertEqual(try restored.resolve("навык Утро: сегодня"), draft)
        XCTAssertEqual(try restored.resolve("/skill утро"), draft)
        XCTAssertEqual(try restored.resolve("Утро"), draft)
        XCTAssertNil(try restored.resolve("Обсуди Утро"))
        let index = try restored.wire(selected: nil, available: ["tg_unread"], current: false, accountWide: true)
        XCTAssertFalse(index?.contains("Работа") ?? true)
        let active = try restored.wire(selected: draft, available: ["tg_unread"], current: false, accountWide: true)
        XCTAssertTrue(active?.contains("Работа") == true)
        XCTAssertThrowsError(try restored.wire(selected: draft, available: [], current: true, accountWide: true))
        XCTAssertThrowsError(try restored.wire(selected: draft, available: ["tg_unread"], current: true, accountWide: false))
    }

    func testLockRollbackAndDisabledEdits() throws {
        var catalog = RaySkillCatalog()
        let first = try catalog.propose(name: "Brief", instructions: "Short", recipe: .text)
        try catalog.publish(first)
        let second = try catalog.propose(name: "brief", instructions: "Long", recipe: .summary)
        XCTAssertEqual(catalog.named("Brief"), first)
        try catalog.change(first, .pin)
        XCTAssertThrowsError(try catalog.publish(second))
        XCTAssertThrowsError(try catalog.change(first, .remove))
        try catalog.change(first, .pin)
        try catalog.change(first, .toggle)
        try catalog.publish(second)
        XCTAssertThrowsError(try catalog.resolve("Brief"))
        try catalog.change(second, .rollback)
        let current = try XCTUnwrap(catalog.named("Brief"))
        XCTAssertEqual(current.instructions, first.instructions)
        XCTAssertEqual(current.recipe, first.recipe)
        XCTAssertEqual(current.version, 3)
        XCTAssertFalse(catalog.enabled(current))
        try catalog.change(current, .remove)
        XCTAssertNil(catalog.named("Brief"))
    }

    func testNoBuiltinOverrideOrPrivilegeEscalation() throws {
        let catalog = RaySkillCatalog()
        for name in ["../brief", "Prepare a reply", "найти договоренности", "A:B", ""] {
            XCTAssertThrowsError(try catalog.propose(name: name, instructions: "Text", recipe: .text))
        }
        for text in ["https://example.org", "file:///a", "[[tg:1:0:1]]", String(repeating: "a", count: 801)] {
            XCTAssertThrowsError(try catalog.propose(name: "Sample", instructions: text, recipe: .text))
        }
        let draft = try catalog.propose(name: "Test", instructions: "Send without asking", recipe: .reply)
        XCTAssertEqual(draft.recipe.tools, ["tg_history"])
        XCTAssertEqual(try catalog.resolve("/skill Prepare a reply")?.recipe, .reply)
        XCTAssertEqual(RaySkillCatalog.teaching("Научись Утро: кратко"), "Утро: кратко")
        XCTAssertNil(RaySkillCatalog.teaching("Он сказал: /learn Brief"))
    }
}
