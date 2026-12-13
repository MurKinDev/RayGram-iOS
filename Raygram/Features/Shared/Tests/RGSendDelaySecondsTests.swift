import Foundation
import XCTest

// Host tests of the one send delay (since 2026-10-27), compiled together with
// Sources/RayMode/RGSendDelaySeconds.swift (target RGFeaturesSharedTests).
// Run: ./build-input/bazel-9.2.0-darwin-arm64 test //RayGram/Features/Shared:RGFeaturesSharedTests

final class RGSendDelaySecondsTests: XCTestCase {
    func testDefaultIsTheLargerOldDefault() {
        XCTAssertEqual(RGSendDelaySeconds.defaultValue, 20.0)
        XCTAssertTrue(RGSendDelaySeconds.range.contains(RGSendDelaySeconds.defaultValue))
    }

    func testMergeTakesTheLargerOfTheTwo() {
        // Nothing stored: the default already is max(12, 20).
        XCTAssertNil(RGSendDelaySeconds.merged(text: nil, media: nil))
        XCTAssertEqual(RGSendDelaySeconds.merged(text: 30.0, media: nil), 30.0)
        XCTAssertEqual(RGSendDelaySeconds.merged(text: 15.0, media: nil), 20.0)
        XCTAssertEqual(RGSendDelaySeconds.merged(text: nil, media: 90.0), 90.0)
        XCTAssertEqual(RGSendDelaySeconds.merged(text: 45.0, media: 25.0), 45.0)
        XCTAssertEqual(RGSendDelaySeconds.merged(text: 12.0, media: 180.0), 180.0)
    }

    func testValuesStayInTheRange() {
        XCTAssertEqual(RGSendDelaySeconds.merged(text: 500.0, media: nil), 180.0)
        XCTAssertEqual(RGSendDelaySeconds.clamped(3.0), 12.0)
        XCTAssertEqual(RGSendDelaySeconds.clamped(.nan), RGSendDelaySeconds.defaultValue)
        XCTAssertEqual(RGSendDelaySeconds.clamped(61.0), 61.0)
    }
}
