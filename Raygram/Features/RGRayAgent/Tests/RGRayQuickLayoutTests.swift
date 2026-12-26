import XCTest

final class RGRayQuickLayoutTests: XCTestCase {
    func testTitleAndVisibleHeaderUseTheSameAnchorAsPullPreview() {
        for header: CGFloat? in [nil, 142, 194] {
            let layout = RGRayQuickLayout(titleBottom: 92, panelsBottom: header, screenBottom: 778,
                                          keyboardTop: 476, input: 56, content: 0, needsSpace: false)
            XCTAssertEqual(layout.origin, RGRayQuickLayout.top(titleBottom: 92, panelsBottom: header))
            XCTAssertEqual(layout.origin, header.map { $0 + 8 } ?? 106)
            XCTAssertEqual(layout.height, 56)
            XCTAssertTrue(layout.fitsKeyboard)
        }
    }

    func testLongResponseResizesBelowPinAndAboveKeyboard() {
        var previous: CGFloat = 0
        for length: CGFloat in [0, 20, 60, 120, 480, 2000] {
            let layout = RGRayQuickLayout(titleBottom: 92, panelsBottom: 145, screenBottom: 778,
                                          keyboardTop: 470, input: 80, content: length, needsSpace: false)
            XCTAssertEqual(layout.origin, 153)
            XCTAssertGreaterThanOrEqual(layout.height, previous)
            XCTAssertLessThanOrEqual(layout.origin + layout.height, 462)
            previous = layout.height
        }
    }

    func testCrowdedLandscapeKeepsHeaderVisible() {
        let keyboard = RGRayQuickLayout(titleBottom: 44, panelsBottom: 120, screenBottom: 354,
                                        keyboardTop: 180, input: 56, content: 180, needsSpace: true)
        XCTAssertFalse(keyboard.fitsKeyboard)
        XCTAssertTrue(keyboard.fitsScreen)
        XCTAssertEqual(keyboard.origin, 128)
        XCTAssertLessThanOrEqual(keyboard.origin + keyboard.height, 346)
        let crowded = RGRayQuickLayout(titleBottom: 44, panelsBottom: 294, screenBottom: 354,
                                       keyboardTop: nil, input: 56, content: 0, needsSpace: false)
        XCTAssertFalse(crowded.fitsScreen)
        XCTAssertEqual(crowded.origin, 302)
    }
}
