import Foundation
import RayContracts

/// The four safe tools of the alpha slice. Each one is deterministic, local and has no access to
/// Telegram, the network, the account or the model's instructions.
public enum RayBuiltinTools {
    public static func all() -> [RayTool] {
        return [
            RayCalculateTool(),
            RayCurrentTimeTool(),
            RayDeviceContextTool(),
            RaySessionInfoTool()
        ]
    }

    public static let names: Set<String> = [
        "calculate",
        "get_current_time",
        "get_device_context",
        "get_session_info"
    ]
}

public struct RayCalculateTool: RayTool {
    public let definition = RayToolDefinition(
        name: "calculate",
        description: "Evaluate a simple arithmetic expression with +, -, *, / and parentheses. Returns the exact result.",
        parameters: RayToolSchema(parameters: [
            RayToolParameter(name: "expression", type: .string, description: "Arithmetic expression, for example (2 + 3) * 4", required: true)
        ]),
        access: .owner
    )

    public init() {}

    public func execute(arguments: RayJSONValue, context: RayToolExecutionContext) async -> RayToolResult {
        guard let expression = arguments.objectValue?["expression"]?.stringValue else {
            return RayToolResult(callID: RayToolCallID("invalid"), name: self.definition.name, status: .error, output: "missing expression", durationMilliseconds: 0)
        }
        switch RayCalculator.evaluate(expression) {
        case let .success(value):
            let output = RayJSONValue.object([
                "expression": .string(expression),
                "result": .double(value),
                "formatted": .string(RayCalculator.format(value))
            ]).encodedString()
            return self.result(output: output, status: .ok)
        case let .failure(error):
            let output = RayJSONValue.object([
                "expression": .string(expression),
                "error": .string(error.message)
            ]).encodedString()
            return self.result(output: output, status: .error)
        }
    }

    private func result(output: String, status: RayToolResultStatus) -> RayToolResult {
        return RayToolResult(callID: RayToolCallID("calculate"), name: self.definition.name, status: status, output: output, durationMilliseconds: 0)
    }
}

public struct RayCurrentTimeTool: RayTool {
    public let definition = RayToolDefinition(
        name: "get_current_time",
        description: "Return the current time of the device: ISO 8601, local time and the time zone.",
        parameters: RayToolSchema(parameters: []),
        access: .owner
    )

    public init() {}

    public func execute(arguments: RayJSONValue, context: RayToolExecutionContext) async -> RayToolResult {
        let date = context.now
        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.timeZone = context.timeZone
        let localFormatter = DateFormatter()
        localFormatter.locale = context.locale
        localFormatter.timeZone = context.timeZone
        localFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let offset = context.timeZone.secondsFromGMT(for: date)
        let output = RayJSONValue.object([
            "iso8601": .string(isoFormatter.string(from: date)),
            "local": .string(localFormatter.string(from: date)),
            "timeZone": .string(context.timeZone.identifier),
            "offsetSeconds": .int(Int64(offset)),
            "epochSeconds": .int(Int64(date.timeIntervalSince1970))
        ]).encodedString()
        return RayToolResult(callID: RayToolCallID("time"), name: self.definition.name, status: .ok, output: output, durationMilliseconds: 0)
    }
}

public struct RayDeviceContextTool: RayTool {
    public let definition = RayToolDefinition(
        name: "get_device_context",
        description: "Return the OS version, the user's language and the time zone. Nothing else.",
        parameters: RayToolSchema(parameters: []),
        access: .owner
    )

    public init() {}

    public func execute(arguments: RayJSONValue, context: RayToolExecutionContext) async -> RayToolResult {
        let processInfo = ProcessInfo.processInfo
        let version = processInfo.operatingSystemVersion
        let versionString = "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
        let output = RayJSONValue.object([
            "osVersion": .string(versionString),
            "osName": .string(processInfo.operatingSystemVersionString),
            "language": .string(context.locale.identifier),
            "timeZone": .string(context.timeZone.identifier)
        ]).encodedString()
        return RayToolResult(callID: RayToolCallID("device"), name: self.definition.name, status: .ok, output: output, durationMilliseconds: 0)
    }
}

public struct RaySessionInfoTool: RayTool {
    public let definition = RayToolDefinition(
        name: "get_session_info",
        description: "Return counters of the current Ray session: messages, iteration and model. No text or identifiers.",
        parameters: RayToolSchema(parameters: []),
        access: .owner
    )

    public init() {}

    public func execute(arguments: RayJSONValue, context: RayToolExecutionContext) async -> RayToolResult {
        let output = RayJSONValue.object([
            "messageCount": .int(Int64(context.messageCount)),
            "iteration": .int(Int64(context.iteration)),
            "model": .string(context.model)
        ]).encodedString()
        return RayToolResult(callID: RayToolCallID("session"), name: self.definition.name, status: .ok, output: output, durationMilliseconds: 0)
    }
}
