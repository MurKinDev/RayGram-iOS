import Foundation
import XCTest

// Host tests of «Записывать звонки» as one choice (2026-10-27), compiled together with
// Sources/Settings/RGCallRecordingMode.swift only.
// Run: ./build-input/bazel-9.2.0-darwin-arm64 test //RayGram/Features/CallsMedia:RGCallRecordingModeTests

final class RGCallRecordingModeTests: XCTestCase {
    func testMergeOfTheTwoOldSwitches() {
        // Nothing stored: keep the default.
        XCTAssertNil(RGCallRecordingMode.merged(audio: nil, video: nil))
        // Video on wins, also without audio (a video-only setting is not a choice any more).
        XCTAssertEqual(RGCallRecordingMode.merged(audio: true, video: true), .audioAndVideo)
        XCTAssertEqual(RGCallRecordingMode.merged(audio: false, video: true), .audioAndVideo)
        XCTAssertEqual(RGCallRecordingMode.merged(audio: nil, video: true), .audioAndVideo)
        // Audio only.
        XCTAssertEqual(RGCallRecordingMode.merged(audio: true, video: false), .audio)
        XCTAssertEqual(RGCallRecordingMode.merged(audio: true, video: nil), .audio)
        // Both stored off, or one stored off and the other never written.
        XCTAssertEqual(RGCallRecordingMode.merged(audio: false, video: false), .off)
        XCTAssertEqual(RGCallRecordingMode.merged(audio: false, video: nil), .off)
        XCTAssertEqual(RGCallRecordingMode.merged(audio: nil, video: false), .off)
    }

    func testWhatEachChoiceRecords() {
        XCTAssertFalse(RGCallRecordingMode.off.isOn)
        XCTAssertFalse(RGCallRecordingMode.off.recordsVideo)
        XCTAssertTrue(RGCallRecordingMode.audio.isOn)
        XCTAssertFalse(RGCallRecordingMode.audio.recordsVideo)
        XCTAssertTrue(RGCallRecordingMode.audioAndVideo.isOn)
        XCTAssertTrue(RGCallRecordingMode.audioAndVideo.recordsVideo)
    }

    func testStoredValues() {
        // The raw values are what `calls.record` stores: they must not change.
        XCTAssertEqual(RGCallRecordingMode.allCases.map(\.rawValue), ["off", "audio", "audioAndVideo"])
        for mode in RGCallRecordingMode.allCases {
            XCTAssertEqual(RGCallRecordingMode.resolved(mode.rawValue), mode)
        }
        XCTAssertEqual(RGCallRecordingMode.resolved(""), .off)
        XCTAssertEqual(RGCallRecordingMode.resolved("video"), .off)
    }
}
