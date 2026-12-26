import Foundation
import RayContracts
import RayTools

public enum RayToolExecutionError: Error, Equatable, Sendable {
    case unknownTool(String)
    case notAuthorized(String)
    case invalidArguments(String)
    case timedOut

    public var message: String {
        switch self {
        case let .unknownTool(name): return "unknown tool: \(name)"
        case let .notAuthorized(name): return "tool is not allowed in this context: \(name)"
        case let .invalidArguments(detail): return "invalid arguments: \(detail)"
        case .timedOut: return "tool timed out"
        }
    }
}

/// The only place tools are discovered and executed. The model can not add tools, change access or
/// pick an account: the registry is built by the app and checked against the trusted authorization.
///
/// Mutating tools can not be executed through this entry point without a matching approved effect
/// key in the context. The runner reserves the effect journal entry first and then constructs a
/// fresh context that carries both the runtime operation id and the approved key.
public final class RayToolRegistry: @unchecked Sendable {
    private let tools: [String: RayTool]
    private let defaultTimeoutMilliseconds: Int
    private let limits: RayToolLimits

    public init(tools: [RayTool], defaultTimeoutMilliseconds: Int = 10_000, limits: RayToolLimits = .default) {
        var map: [String: RayTool] = [:]
        for tool in tools {
            map[tool.definition.name] = tool
        }
        self.tools = map
        self.defaultTimeoutMilliseconds = defaultTimeoutMilliseconds
        self.limits = limits
    }

    public func definitions(for authorization: RayAuthorization, toolsMode: RayToolsMode) -> [RayToolDefinition] {
        guard toolsMode != .disabled else { return [] }
        return self.tools.values
            .filter { authorization.allows(tool: $0.definition.name) }
            .map(\.definition)
            .sorted { $0.name < $1.name }
    }

    public func tool(named name: String) -> RayTool? {
        return self.tools[name]
    }

    /// Validates the tool lookup, authorization and schema without checking the approved effect.
    /// Used before reserving a journal claim, so a context carrying an approved key can be built
    /// only after the claim exists.
    func validateBaseCall(call: RayToolCall, context: RayToolExecutionContext) -> RayToolResult? {
        guard let tool = self.tools[call.name] else {
            return self.failure(call: call, status: .unavailable, output: RayToolExecutionError.unknownTool(call.name).message)
        }
        guard context.authorization.allows(tool: call.name) else {
            return self.failure(call: call, status: .denied, output: RayToolExecutionError.notAuthorized(call.name).message)
        }
        switch RayToolValidator.validateSchema(call.arguments, definition: tool.definition, limits: self.limits) {
        case let .failure(error):
            return self.failure(call: call, status: error.status, output: error.message)
        case .success:
            break
        }
        return nil
    }

    /// Validates everything that must hold before the runner reserves an effect journal claim.
    /// Returns a ready failure result, or nil when the call may be dispatched.
    public func validateExecution(call: RayToolCall, context: RayToolExecutionContext) -> RayToolResult? {
        if let failure = self.validateBaseCall(call: call, context: context) {
            return failure
        }
        guard let tool = self.tools[call.name] else {
            return self.failure(call: call, status: .unavailable, output: RayToolExecutionError.unknownTool(call.name).message)
        }
        let definition = tool.definition
        if RayToolPolicy.isMutation(definition) {
            guard tool is RayPreviewableTool else {
                return self.failure(call: call, status: .denied, output: "the action has no safe preview and can not be executed")
            }
            guard context.operationID != RayOperationID("op-unknown") else {
                return self.failure(call: call, status: .denied, output: "the operation id is missing; the action can not be executed")
            }
            guard let approved = context.approvedEffect else {
                return self.failure(call: call, status: .denied, output: "the action requires an approved effect")
            }
            guard approved.operationID == context.operationID else {
                return self.failure(call: call, status: .denied, output: "the approved effect does not belong to this operation")
            }
            guard approved.effectKind == definition.name else {
                return self.failure(call: call, status: .denied, output: "the approved effect kind does not match the tool")
            }
            let digest = (try? RayArgumentDigest.make(call.arguments)) ?? ""
            guard !digest.isEmpty, digest == approved.argumentsDigest else {
                return self.failure(call: call, status: .denied, output: "the arguments do not match the approved effect")
            }
        }
        return nil
    }

    public func execute(call: RayToolCall, context: RayToolExecutionContext, outputLimit: Int = 8_000) async -> RayToolResult {
        let started = Date()
        guard let tool = self.tools[call.name] else {
            return self.result(call: call, status: .unavailable, output: RayToolExecutionError.unknownTool(call.name).message, started: started)
        }
        if let failure = self.validateExecution(call: call, context: context) {
            return RayToolResult(
                callID: call.id,
                name: call.name,
                status: failure.status,
                output: failure.output,
                durationMilliseconds: self.duration(since: started)
            )
        }

        let timeout = self.timeoutMilliseconds(for: tool.definition)
        let outcome = await withTaskGroup(of: ToolRunOutcome.self, returning: ToolRunOutcome.self) { group in
            group.addTask {
                let value = await tool.execute(arguments: call.arguments, context: context)
                return .result(value)
            }
            group.addTask {
                do {
                    try await Task.sleep(nanoseconds: UInt64(max(1, timeout)) * 1_000_000)
                    return .timedOut
                } catch {
                    return .cancelled
                }
            }
            let first = await group.next() ?? .cancelled
            group.cancelAll()
            if case .cancelled = first {
                // The parent task was cancelled while the handler was running. Wait for the
                // handler's own result and keep it when it returned one, instead of replacing an
                // already produced result with a synthetic interruption.
                var resolved: ToolRunOutcome = .cancelled
                for await item in group {
                    if case let .result(value) = item {
                        resolved = .result(value)
                    }
                }
                return resolved
            }
            return first
        }

        switch outcome {
        case let .result(value):
            // A handler that returned before cancellation still produced a real result; it is
            // preserved instead of being replaced by a synthetic interruption.
            let boundedOutput = String(value.output.prefix(max(0, outputLimit)))
            return RayToolResult(
                callID: call.id,
                name: call.name,
                status: value.status,
                output: boundedOutput,
                durationMilliseconds: self.duration(since: started)
            )
        case .timedOut:
            return self.result(call: call, status: .timeout, output: RayToolExecutionError.timedOut.message, started: started)
        case .cancelled:
            return self.result(call: call, status: .interrupted, output: "[cancelled]", started: started)
        }
    }

    private func timeoutMilliseconds(for definition: RayToolDefinition) -> Int {
        let requested = definition.timeoutMilliseconds > 0 ? definition.timeoutMilliseconds : self.defaultTimeoutMilliseconds
        return min(max(1, requested), max(1, self.limits.maxTimeoutMilliseconds))
    }

    private func duration(since started: Date) -> Int {
        return max(0, Int(Date().timeIntervalSince(started) * 1000.0))
    }

    private func failure(call: RayToolCall, status: RayToolResultStatus, output: String) -> RayToolResult {
        return RayToolResult(callID: call.id, name: call.name, status: status, output: output, durationMilliseconds: 0)
    }

    private func result(call: RayToolCall, status: RayToolResultStatus, output: String, started: Date) -> RayToolResult {
        return RayToolResult(
            callID: call.id,
            name: call.name,
            status: status,
            output: output,
            durationMilliseconds: self.duration(since: started)
        )
    }
}

private enum ToolRunOutcome: Sendable {
    case result(RayToolResult)
    case timedOut
    case cancelled
}
