import Foundation
import XCTest

// Host tests of «Без перехода к следующему каналу и теме» as one switch (2026-10-27), compiled together
// with Sources/Messages/RGScrollToNextMerge.swift (target RGFeaturesSharedTests).
// Run: ./build-input/bazel-9.2.0-darwin-arm64 test //RayGram/Features/Shared:RGFeaturesSharedTests

final class RGScrollToNextMergeTests: XCTestCase {
    func testEitherOldSwitchTurnsTheOneOn() {
        XCTAssertNil(RGScrollToNextMerge.merged(channel: nil, topic: nil))
        XCTAssertEqual(RGScrollToNextMerge.merged(channel: true, topic: nil), true)
        XCTAssertEqual(RGScrollToNextMerge.merged(channel: nil, topic: true), true)
        XCTAssertEqual(RGScrollToNextMerge.merged(channel: true, topic: false), true)
        XCTAssertEqual(RGScrollToNextMerge.merged(channel: false, topic: true), true)
        XCTAssertEqual(RGScrollToNextMerge.merged(channel: true, topic: true), true)
    }

    func testBothStoredOffStaysOff() {
        XCTAssertEqual(RGScrollToNextMerge.merged(channel: false, topic: false), false)
        XCTAssertEqual(RGScrollToNextMerge.merged(channel: false, topic: nil), false)
        XCTAssertEqual(RGScrollToNextMerge.merged(channel: nil, topic: false), false)
    }
}
