import XCTest
import RayContracts

// Host tests of the owner-only "remember" command parser. No UIKit, no Telegram, no network:
//   ./build-input/bazel-9.2.0-darwin-arm64 test //Raygram/Features/RGRayAgent:RGRayTurnStateTests

final class RGRayRememberCommandTests: XCTestCase {
    func testPersonSearchAndLocalAgreementQuestions() {
        XCTAssertEqual(RGRayRecipientCommand.recipient("Найди в чате с @alex: адрес"), "@alex")
        XCTAssertNil(RGRayRecipientCommand.recipient("Найди в чате с утра"))
        XCTAssertEqual(RGRayRecipientCommand.agreementAuthor("Что она мне обещала?"), .other)
        XCTAssertEqual(RGRayRecipientCommand.agreementAuthor("Что я обещал?"), .owner)
        XCTAssertNil(RGRayRecipientCommand.agreementAuthor("Проверь, что она мне обещала в пятницу"))
    }

    func testAddressedDraftNeedsARecipientChoice() {
        XCTAssertEqual(RGRayRecipientCommand.recipient("Напиши Саша: отправь файл"), "Саша")
        XCTAssertEqual(RGRayRecipientCommand.recipient("send to @alex: hello"), "@alex")
        XCTAssertNil(RGRayRecipientCommand.recipient("Перепиши вежливее: напиши Саше"))
        XCTAssertNil(RGRayRecipientCommand.recipient("Напиши краткое резюме диалога"))
    }

    func testParsesOwnerCommands() {
        XCTAssertEqual(RGRayRememberCommand.parse("запомни Проект Феникс использует PostgreSQL 16"), "Проект Феникс использует PostgreSQL 16")
        XCTAssertEqual(RGRayRememberCommand.parse("  /запомни: Встреча в 10:00  "), "Встреча в 10:00")
        XCTAssertEqual(RGRayRememberCommand.parse("ЗАПОМНИ, что кот любит рыбу"), "что кот любит рыбу")
        XCTAssertEqual(RGRayRememberCommand.parse("remember: Prefers dark mode"), "Prefers dark mode")
        XCTAssertEqual(RGRayRememberCommand.parse("/Remember   two\nlines"), "two\nlines")
        XCTAssertEqual(RGRayRememberCommand.parse("запомни\nНовая строка"), "Новая строка")
    }

    func testRejectsNonCommandsAndEmptyPayloads() {
        XCTAssertNil(RGRayRememberCommand.parse(""))
        XCTAssertNil(RGRayRememberCommand.parse("   "))
        XCTAssertNil(RGRayRememberCommand.parse("запомни"))
        XCTAssertNil(RGRayRememberCommand.parse("remember"))
        XCTAssertNil(RGRayRememberCommand.parse("/запомни:"))
        XCTAssertNil(RGRayRememberCommand.parse("запомнила это имя"))
        XCTAssertNil(RGRayRememberCommand.parse("remembering the past"))
        XCTAssertNil(RGRayRememberCommand.parse("не запомни это"))
        XCTAssertNil(RGRayRememberCommand.parse("перед запомни"))
        XCTAssertNil(RGRayRememberCommand.parse("Please remember this"))
    }
}
