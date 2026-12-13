import Foundation
import XCTest

// Host tests of the choices that replaced switch pairs and the nine screen-edge rows (2026-10-27),
// compiled together with Settings/Sources/RGAppearanceChoices.swift only.
// Run: ./build-input/bazel-9.2.0-darwin-arm64 test //RayGram/Features/Appearance:RGAppearanceChoicesTests

final class RGAppearanceChoicesTests: XCTestCase {
    // MARK: Hidden reactions and formatting

    func testHiddenReactionsFromTwoSwitches() {
        XCTAssertNil(RGHiddenReactions.merged(inChats: nil, inChannels: nil))
        XCTAssertNil(RGHiddenReactions.merged(inChats: false, inChannels: false))
        XCTAssertEqual(RGHiddenReactions.merged(inChats: true, inChannels: nil), .chats)
        XCTAssertEqual(RGHiddenReactions.merged(inChats: false, inChannels: true), .channels)
        XCTAssertEqual(RGHiddenReactions.merged(inChats: true, inChannels: true), .all)
    }

    func testHiddenReactionsPlaces() {
        for value in RGHiddenReactions.allCases {
            XCTAssertEqual(RGHiddenReactions(inChats: value.inChats, inChannels: value.inChannels), value)
        }
        XCTAssertFalse(RGHiddenReactions.off.inChats || RGHiddenReactions.off.inChannels)
        XCTAssertTrue(RGHiddenReactions.chats.inChats && !RGHiddenReactions.chats.inChannels)
        XCTAssertTrue(!RGHiddenReactions.channels.inChats && RGHiddenReactions.channels.inChannels)
        XCTAssertTrue(RGHiddenReactions.all.inChats && RGHiddenReactions.all.inChannels)
    }

    func testHiddenFormattingFromTwoSwitches() {
        XCTAssertNil(RGHiddenFormatting.merged(inIncoming: nil, inOutgoing: false))
        XCTAssertEqual(RGHiddenFormatting.merged(inIncoming: true, inOutgoing: nil), .incoming)
        XCTAssertEqual(RGHiddenFormatting.merged(inIncoming: nil, inOutgoing: true), .outgoing)
        XCTAssertEqual(RGHiddenFormatting.merged(inIncoming: true, inOutgoing: true), .all)
        for value in RGHiddenFormatting.allCases {
            XCTAssertEqual(RGHiddenFormatting(inIncoming: value.inIncoming, inOutgoing: value.inOutgoing), value)
        }
    }

    func testRawValuesAreStable() {
        // Stored in the settings file: never rename.
        XCTAssertEqual(RGHiddenReactions.allCases.map { $0.rawValue }, ["off", "chats", "channels", "all"])
        XCTAssertEqual(RGHiddenFormatting.allCases.map { $0.rawValue }, ["off", "incoming", "outgoing", "all"])
        XCTAssertEqual(RGEdgeStyle.allCases.map { $0.rawValue }, ["off", "blur", "gradient"])
    }

    // MARK: Screen edges

    func testNothingStoredWritesNothing() {
        XCTAssertNil(RGEdgeMerge.merged(RGEdgeMerge.Old()))
        XCTAssertNil(RGEdgeMerge.merged(RGEdgeMerge.Old(blur: false, blurColor: "", gradient: false)))
    }

    func testBlurKeepsItsValues() {
        let merge = RGEdgeMerge.merged(RGEdgeMerge.Old(blur: true, blurColor: "112233", blurSize: 120.0, blurIntensity: 60.0, gradientColor: "445566", gradientSize: 30.0))
        XCTAssertEqual(merge, RGEdgeMerge(style: .blur, color: "112233", size: 120.0, intensity: 60.0))
    }

    func testBlurWithDefaultsKeepsTheOldBlurHeight() {
        XCTAssertEqual(RGEdgeMerge.merged(RGEdgeMerge.Old(blur: true)), RGEdgeMerge(style: .blur, size: 80.0))
    }

    func testGradientKeepsItsOldDefaultHeight() {
        // The gradient was 40 pt by default; the group's default is 80, so 40 is written.
        let merge = RGEdgeMerge.merged(RGEdgeMerge.Old(blurSize: 100.0, gradient: true, gradientHideInChatList: true))
        XCTAssertEqual(merge, RGEdgeMerge(style: .gradient, size: 40.0, hideInChatList: true))
    }

    func testBothOnPicksTheBlur() {
        let merge = RGEdgeMerge.merged(RGEdgeMerge.Old(blur: true, blurIntensity: 70.0, gradient: true, gradientColor: "AABBCC", gradientSize: 20.0, gradientIntensity: 30.0))
        XCTAssertEqual(merge?.style, .blur)
        XCTAssertNil(merge?.color)
        XCTAssertEqual(merge?.size, 80.0)
        XCTAssertEqual(merge?.intensity, 70.0)
    }

    func testBothOffKeepsTunedValuesBlurFirst() {
        let merge = RGEdgeMerge.merged(RGEdgeMerge.Old(blur: false, blurSize: 64.0, gradient: false, gradientColor: "AABBCC", gradientSize: 20.0, gradientIntensity: 30.0))
        XCTAssertEqual(merge, RGEdgeMerge(style: .off, color: "AABBCC", size: 64.0, intensity: 30.0))
    }

    func testValuesAreClamped() {
        let merge = RGEdgeMerge.merged(RGEdgeMerge.Old(blur: true, blurSize: 500.0, blurIntensity: -5.0))
        XCTAssertEqual(merge?.size, RGEdgeStyle.sizeRange.upperBound)
        XCTAssertEqual(merge?.intensity, 0.0)
        XCTAssertEqual(RGEdgeMerge.merged(RGEdgeMerge.Old(gradient: true, gradientSize: 1.0))?.size, RGEdgeStyle.sizeRange.lowerBound)
    }
}
