import XCTest

final class RGRaySourceCommandTests: XCTestCase {
    func testRequiresExplicitCommandAndValidLimits() {
        XCTAssertNil(RGRaySourceCommand.parse("Someone said /audio"))
        XCTAssertNil(RGRaySourceCommand.parse("/audiofoo"))
        XCTAssertEqual(RGRaySourceCommand.parse("  /IMAGE question"), .image)
        XCTAssertEqual(RGRaySourceCommand.media.options("/media pages=2,4,8 test")?.pages, [2, 4, 8])
        for value in ["0", "1,1", "1,,3", "501", "1,2,3,4,5,6,7", "-1"] {
            XCTAssertNil(RGRaySourceCommand.media.options("/media pages=" + value))
        }
        XCTAssertEqual(RGRaySourceCommand.audio.options("/audio start=150")?.start, 150)
        XCTAssertNil(RGRaySourceCommand.audio.options("/audio start=151"))
        XCTAssertNil(RGRaySourceCommand.audio.options("/audio start=-1"))
        XCTAssertFalse(RGRaySourceCommand.media.sharesFile)
        XCTAssertTrue(RGRaySourceCommand.audio.sharesFile)
    }
}
