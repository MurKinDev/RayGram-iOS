import Foundation
import RayContracts
import RayTools

/// Errors thrown by `RayAgentRunner.respond(to:input:)` when a card can not be used.
/// A duplicate tap or an outdated card after an edit fails with `alreadyDecided` / `staleCard`.
public enum RayApprovalResponseError: Error, Equatable, Sendable {
    case unknownCard
    case staleCard
    case alreadyDecided
    case notEditable
    case invalidInput(String)
    case unavailable

    public var localizedDescription: String {
        switch self {
        case .unknownCard: return "the approval card is not pending"
        case .staleCard: return "the approval card is outdated"
        case .alreadyDecided: return "the approval card was already decided"
        case .notEditable: return "the approval card can not be edited"
        case let .invalidInput(detail): return detail
        case .unavailable: return "the approval is unavailable"
        }
    }
}

/// Serializes approval transitions (respond, edit, expiry, cancellation) without blocking threads.
actor RayApprovalSerializer {
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        if !self.busy {
            self.busy = true
            return
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            self.waiters.append(continuation)
        }
    }

    func release() {
        if self.waiters.isEmpty {
            self.busy = false
        } else {
            let next = self.waiters.removeFirst()
            self.busy = true
            next.resume()
        }
    }
}

/// One-shot continuation wrapper. The first resolution wins; late resolutions are ignored.
final class RayApprovalGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<RayApprovalDecisionOutcome, Error>?
    private var storedResult: Result<RayApprovalDecisionOutcome, Error>?
    private var finished = false

    func wait(onCancel: @escaping @Sendable () -> Void) async throws -> RayApprovalDecisionOutcome {
        return try await withTaskCancellationHandler(operation: {
            return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<RayApprovalDecisionOutcome, Error>) in
                self.lock.lock()
                if let result = self.storedResult {
                    self.storedResult = nil
                    self.lock.unlock()
                    continuation.resume(with: result)
                } else {
                    self.continuation = continuation
                    self.lock.unlock()
                }
            }
        }, onCancel: {
            onCancel()
        })
    }

    /// Returns true when this call delivered the result.
    @discardableResult
    func resolve(_ result: Result<RayApprovalDecisionOutcome, Error>) -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        if self.finished {
            return false
        }
        self.finished = true
        if let continuation = self.continuation {
            self.continuation = nil
            continuation.resume(with: result)
        } else {
            self.storedResult = result
        }
        return true
    }
}

struct RayPendingApproval {
    let runID: UUID
    let cardID: RayApprovalID
    let definition: RayToolDefinition
    let tool: RayTool
    let operationID: RayOperationID
    let baseContext: RayToolExecutionContext
    let isEditable: Bool
    let gate: RayApprovalGate
    var arguments: RayJSONValue
    var argumentsDigest: String
    var preview: RayToolPreview
    var targetBinding: String
    var binding: RayApprovalBinding
    var record: RayApprovalRecord
    var timerTask: Task<Void, Never>?
}

/// Thread-safe state shared between the running turn and `respond(to:input:)`.
final class RayApprovalStateBox: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: AsyncThrowingStream<RayRunEvent, Error>.Continuation?
    private var activeRunID: UUID?
    private var pending: RayPendingApproval?

    func beginRun(id: UUID, continuation: AsyncThrowingStream<RayRunEvent, Error>.Continuation) {
        self.lock.lock()
        self.activeRunID = id
        self.continuation = continuation
        self.pending = nil
        self.lock.unlock()
    }

    func endRun(id: UUID) {
        var timer: Task<Void, Never>?
        self.lock.lock()
        if self.activeRunID == id {
            timer = self.pending?.timerTask
            self.pending = nil
            self.continuation = nil
            self.activeRunID = nil
        }
        self.lock.unlock()
        timer?.cancel()
    }

    func clear() {
        var timer: Task<Void, Never>?
        self.lock.lock()
        timer = self.pending?.timerTask
        self.pending = nil
        self.continuation = nil
        self.activeRunID = nil
        self.lock.unlock()
        timer?.cancel()
    }

    func emit(_ event: RayRunEvent) {
        self.lock.lock()
        let continuation = self.continuation
        self.lock.unlock()
        continuation?.yield(event)
    }

    func installPending(_ value: RayPendingApproval) -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard self.pending == nil else { return false }
        guard self.activeRunID == value.runID else { return false }
        self.pending = value
        return true
    }

    func currentPending() -> RayPendingApproval? {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.pending
    }

    @discardableResult
    func setTimer(cardID: RayApprovalID, task: Task<Void, Never>?) -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        if var value = self.pending, value.cardID == cardID {
            value.timerTask?.cancel()
            value.timerTask = task
            self.pending = value
            return true
        }
        return false
    }

    @discardableResult
    func updatePending(cardID: RayApprovalID, _ body: (inout RayPendingApproval) -> Void) -> RayPendingApproval? {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard var value = self.pending, value.cardID == cardID else { return nil }
        body(&value)
        self.pending = value
        return value
    }

    func removePending(cardID: RayApprovalID) -> RayPendingApproval? {
        var timer: Task<Void, Never>?
        self.lock.lock()
        let removed: RayPendingApproval?
        if let value = self.pending, value.cardID == cardID {
            timer = value.timerTask
            self.pending = nil
            removed = value
        } else {
            removed = nil
        }
        self.lock.unlock()
        timer?.cancel()
        return removed
    }

    func activeRun() -> UUID? {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.activeRunID
    }
}
