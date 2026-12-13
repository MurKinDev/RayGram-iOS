import Foundation
import XCTest

// Host tests of «Скругление углов» (one setting since 2026-10-27), compiled together with
// Sources/Settings/RGAvatarCorners.swift only.
// Run: ./build-input/bazel-9.2.0-darwin-arm64 test //RayGram/Features/Interface:RGAvatarCornersTests

final class RGAvatarCornersTests: XCTestCase {
    func testShape() {
        XCTAssertFalse(RGAvatarCorners.isSquare(RGAvatarCorners.round))
        XCTAssertEqual(RGAvatarCorners.squareness("0"), 0.0)
        XCTAssertEqual(RGAvatarCorners.squareness("50"), 0.5)
        XCTAssertEqual(RGAvatarCorners.squareness("100"), 1.0)
        XCTAssertTrue(RGAvatarCorners.isSquare("25"))
        // Garbage and out-of-range values never break the shape.
        XCTAssertEqual(RGAvatarCorners.squareness("square"), 0.0)
        XCTAssertEqual(RGAvatarCorners.squareness("250"), 1.0)
        XCTAssertEqual(RGAvatarCorners.squareness("-5"), 0.0)
    }

    func testOptionsStartWithTheCircleAndEndWithTheSquare() {
        XCTAssertEqual(RGAvatarCorners.options.first, RGAvatarCorners.round)
        XCTAssertEqual(RGAvatarCorners.options.last, "100")
    }

    func testMergeOfBuild185() {
        // Off or never touched: the circle (the default), nothing to write.
        XCTAssertNil(RGAvatarCorners.merged(square: nil, squareness: nil))
        XCTAssertNil(RGAvatarCorners.merged(square: false, squareness: "50"))
        XCTAssertNil(RGAvatarCorners.merged(square: nil, squareness: "25"))
        // On: the level, absent = the old default 100.
        XCTAssertEqual(RGAvatarCorners.merged(square: true, squareness: nil), "100")
        XCTAssertEqual(RGAvatarCorners.merged(square: true, squareness: "50"), "50")
        XCTAssertEqual(RGAvatarCorners.merged(square: true, squareness: "75"), "75")
        // An odd stored value goes to the nearest level, never to the circle.
        XCTAssertEqual(RGAvatarCorners.merged(square: true, squareness: "0"), "25")
        XCTAssertEqual(RGAvatarCorners.merged(square: true, squareness: "x"), "100")
    }

    func testOldRayGram() {
        XCTAssertNil(RGAvatarCorners.fromLegacy(square: nil, level: 50))
        XCTAssertNil(RGAvatarCorners.fromLegacy(square: false, level: 100))
        XCTAssertEqual(RGAvatarCorners.fromLegacy(square: true, level: nil), "100")
        XCTAssertEqual(RGAvatarCorners.fromLegacy(square: true, level: 40), "50")
        XCTAssertEqual(RGAvatarCorners.fromLegacy(square: true, level: 10), "25")
        XCTAssertEqual(RGAvatarCorners.fromLegacy(square: true, level: 90), "100")
    }
}
