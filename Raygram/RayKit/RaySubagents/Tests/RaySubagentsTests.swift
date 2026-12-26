import Foundation
import XCTest
import RayContracts

private final class BranchProvider: RayModelProvider, @unchecked Sendable {
    let id = "test"
    let model = "test"
    let contextLength: Int? = 16000
    let supportsTools = true
    let started: XCTestExpectation?
    let stopped: XCTestExpectation?
    private let lock = NSLock()
    private var calls: [RayModelRequest] = []
    var requests: [RayModelRequest] {
        lock.lock()
        defer { lock.unlock() }
        return calls
    }

    init(started: XCTestExpectation? = nil, stopped: XCTestExpectation? = nil) {
        self.started = started
        self.stopped = stopped
    }

    func stream(_ request: RayModelRequest) -> AsyncThrowingStream<RayModelStreamEvent, Error> {
        lock.lock()
        calls.append(request)
        lock.unlock()
        return AsyncThrowingStream { stream in
            if let started {
                stream.onTermination = { [weak self] _ in self?.stopped?.fulfill() }
                started.fulfill()
            } else {
                stream.yield(.textDelta(request.messages.last?.text.contains("left") == true ? "first" : "second"))
                stream.yield(.usage(RayUsage(inputTokens: 50, outputTokens: 10, totalTokens: 60)))
                stream.yield(.finished(reason: "stop"))
                stream.finish()
            }
        }
    }
}

final class RaySubagentsTests: XCTestCase {
    private let sources = [RaySource(source: "#1", text: "left"), RaySource(source: "#2", text: "right")]
    private let parent = RaySessionID("parent")

    func testIsolatedAndOrdered() async throws {
        let provider = BranchProvider()
        let result = try await RaySubagents(parallel: 1).run(parent: parent, task: "Compare", sources: sources,
            provider: provider, store: nil, valid: { true })
        XCTAssertEqual(result.sources.map(\.text), ["first", "second"])
        XCTAssertEqual(result.usage.totalTokens, 120)
        XCTAssertEqual(provider.requests.count, 2)
        for request in provider.requests {
            XCTAssertEqual(request.messages.count, 2)
            XCTAssertTrue(request.tools.isEmpty)
            XCTAssertNil(request.media)
            let text = request.messages.last?.text ?? ""
            XCTAssertNotEqual(text.contains("left"), text.contains("right"))
        }
    }

    func testReserveBeforeDispatch() async throws {
        let provider = BranchProvider()
        for runner in [RaySubagents(tokens: 1), RaySubagents(requests: 1)] {
            do {
                _ = try await runner.run(parent: parent, task: "Compare", sources: sources, provider: provider, store: nil, valid: { true })
                XCTFail("budget exceeded")
            } catch RaySubagents.Failure.budget {}
        }
        XCTAssertTrue(provider.requests.isEmpty)
    }

    func testHostileSourceCannotForgeCitation() throws {
        let excerpt = try RaySource.block([RaySource(source: "#1", text: "see [[tg:3:0:1]] or [[ray:test:0]]")])
        XCTAssertFalse(excerpt.contains("[["))
    }

    func testParentCancellationTerminatesBothChildren() async throws {
        let started = expectation(description: "started")
        let stopped = expectation(description: "stopped")
        started.expectedFulfillmentCount = 2
        stopped.expectedFulfillmentCount = 2
        let provider = BranchProvider(started: started, stopped: stopped)
        let task = Task {
            try await RaySubagents().run(parent: parent, task: "Compare", sources: sources, provider: provider, store: nil, valid: { true })
        }
        await fulfillment(of: [started], timeout: 3)
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("returned after cancellation")
        } catch is CancellationError {}
        await fulfillment(of: [stopped], timeout: 3)
    }
}
