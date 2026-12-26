import Foundation
import XCTest
import RayContracts

final class RayMediaInputTests: XCTestCase {
    func testOnlyLatestRequestCarriesApprovedMedia() throws {
        let history: [RayMessage] = [
            .user("first", sequence: RayMessageSequence(0), at: Date()),
            .user("last", sequence: RayMessageSequence(1), at: Date())
        ]
        var request = RayModelRequest(messages: history, tools: [], temperature: nil, maxOutputTokens: nil, stream: false)
        func body(_ model: String) throws -> [[String: Any]] {
            let data = try RayOpenAIRequestBuilder.body(model: model, request: request, toolsMode: .auto, stream: false)
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            return try XCTUnwrap(object["messages"] as? [[String: Any]])
        }
        request.media = .jpeg(Data([255, 216, 255, 217]))
        XCTAssertThrowsError(try body("unknown"))
        let wire = try body("gpt-4o")
        XCTAssertEqual(wire.first?["content"] as? String, "first")
        let parts = try XCTUnwrap(wire.last?["content"] as? [[String: Any]])
        XCTAssertEqual(parts.last?["type"] as? String, "image_url")
        request.media = .wav(Data(repeating: 0, count: 100))
        XCTAssertThrowsError(try body("gpt-4o"))
        let audio = try body("gpt-audio")
        XCTAssertEqual((audio.last?["content"] as? [[String: Any]])?.last?["type"] as? String, "input_audio")
        request.media = .wav(Data(repeating: 0, count: 2_880_045))
        XCTAssertThrowsError(try body("gpt-audio"))
        request.media = nil
        XCTAssertEqual(try body("unknown").last?["content"] as? String, "last")
        XCTAssertEqual(history.last?.text, "last")
    }
}
