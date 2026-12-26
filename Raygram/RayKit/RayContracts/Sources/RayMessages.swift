import Foundation

public enum RayRole: String, Codable, Sendable {
    case system
    case user
    case assistant
    case tool
}

public struct RayToolCall: Codable, Equatable, Sendable, Identifiable {
    public let id: RayToolCallID
    public let name: String
    public let arguments: RayJSONValue

    public init(id: RayToolCallID, name: String, arguments: RayJSONValue) {
        self.id = id
        self.name = name
        self.arguments = arguments
    }
}

public enum RayToolResultStatus: String, Codable, Sendable {
    /// The call was journaled and its handler has not returned yet.
    case started
    case ok
    case error
    case denied
    case timeout
    case unavailable
    case interrupted
}

public struct RayToolResult: Codable, Equatable, Sendable {
    public let callID: RayToolCallID
    public let name: String
    public let status: RayToolResultStatus
    public let output: String
    public let durationMilliseconds: Int

    public init(callID: RayToolCallID, name: String, status: RayToolResultStatus, output: String, durationMilliseconds: Int) {
        self.callID = callID
        self.name = name
        self.status = status
        self.output = output
        self.durationMilliseconds = durationMilliseconds
    }

    public var isError: Bool {
        switch self.status {
        case .started, .ok: return false
        case .error, .denied, .timeout, .unavailable, .interrupted: return true
        }
    }
}

/// Ordered content of one message. Blocks preserve their order: text, tool calls and tool results
/// are never reordered or merged.
public enum RayContentBlock: Codable, Equatable, Sendable {
    case text(String)
    case reasoning(String)
    case toolCall(RayToolCall)
    case toolResult(RayToolResult)
}

public struct RayMessage: Codable, Equatable, Sendable, Identifiable {
    public let sequence: RayMessageSequence
    public let role: RayRole
    public let blocks: [RayContentBlock]
    public let createdAt: Date

    public init(sequence: RayMessageSequence, role: RayRole, blocks: [RayContentBlock], createdAt: Date) {
        self.sequence = sequence
        self.role = role
        self.blocks = blocks
        self.createdAt = createdAt
    }

    public var id: Int64 { self.sequence.value }

    public var text: String {
        var parts: [String] = []
        for block in self.blocks {
            if case let .text(value) = block, !value.isEmpty {
                parts.append(value)
            }
        }
        return parts.joined(separator: "\n")
    }

    public var toolCalls: [RayToolCall] {
        var calls: [RayToolCall] = []
        for block in self.blocks {
            if case let .toolCall(call) = block {
                calls.append(call)
            }
        }
        return calls
    }

    public var toolResults: [RayToolResult] {
        var results: [RayToolResult] = []
        for block in self.blocks {
            if case let .toolResult(result) = block {
                results.append(result)
            }
        }
        return results
    }

    public var toolCallID: RayToolCallID? {
        for block in self.blocks {
            if case let .toolResult(result) = block {
                return result.callID
            }
        }
        return nil
    }

    public var toolName: String? {
        for block in self.blocks {
            if case let .toolResult(result) = block {
                return result.name
            }
        }
        return nil
    }

    public static func user(_ text: String, sequence: RayMessageSequence, at date: Date) -> RayMessage {
        return RayMessage(sequence: sequence, role: .user, blocks: [.text(text)], createdAt: date)
    }

    public static func assistant(text: String, toolCalls: [RayToolCall], reasoning: String?, sequence: RayMessageSequence, at date: Date) -> RayMessage {
        var blocks: [RayContentBlock] = []
        if let reasoning, !reasoning.isEmpty {
            blocks.append(.reasoning(reasoning))
        }
        if !text.isEmpty {
            blocks.append(.text(text))
        }
        for call in toolCalls {
            blocks.append(.toolCall(call))
        }
        return RayMessage(sequence: sequence, role: .assistant, blocks: blocks, createdAt: date)
    }

    public static func tool(_ result: RayToolResult, sequence: RayMessageSequence, at date: Date) -> RayMessage {
        return RayMessage(sequence: sequence, role: .tool, blocks: [.toolResult(result)], createdAt: date)
    }
}

// MARK: - Sessions and turns

public struct RaySession: Codable, Equatable, Sendable, Identifiable {
    public let id: RaySessionID
    public var title: String
    public let createdAt: Date
    public var updatedAt: Date
    public let retention: RayRetention
    public var messageCount: Int
    /// The profile and the normalized API address this dialog belongs to. A dialog is never
    /// reattached to another provider implicitly; old rows without a scope stay unbound.
    public let profileID: RayProfileID?
    public let baseURL: String?

    public init(id: RaySessionID, title: String, createdAt: Date, updatedAt: Date, retention: RayRetention, messageCount: Int, profileID: RayProfileID? = nil, baseURL: String? = nil) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.retention = retention
        self.messageCount = messageCount
        self.profileID = profileID
        self.baseURL = baseURL
    }

    public var scope: RaySessionScope? {
        guard let profileID, let baseURL else { return nil }
        return RaySessionScope(profileID: profileID, baseURL: baseURL)
    }
}

public struct RaySessionScope: Equatable, Hashable, Sendable {
    public let profileID: RayProfileID
    /// Normalized API root: scheme, host and prefix, no method suffix and no trailing slash.
    public let baseURL: String

    public init(profileID: RayProfileID, baseURL: String) {
        self.profileID = profileID
        self.baseURL = baseURL
    }

    public init(profile: RayProfile, baseURL: URL) {
        self.profileID = profile.id
        self.baseURL = baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }
}

public enum RayTurnStatus: String, Codable, Sendable {
    case running
    case waitingApproval = "waiting_approval"
    case done
    case cancelled
    case failed
    case interrupted
}

public struct RayTurn: Codable, Equatable, Sendable, Identifiable {
    public let id: RayTurnID
    public let sessionID: RaySessionID
    public var status: RayTurnStatus
    public let startedAt: Date
    public var finishedAt: Date?
    public var failureCode: String?
    /// Monotonic FSM version; increases on every transition and is part of approval bindings.
    public var stateVersion: Int

    public init(id: RayTurnID, sessionID: RaySessionID, status: RayTurnStatus, startedAt: Date, finishedAt: Date?, failureCode: String?, stateVersion: Int = 0) {
        self.id = id
        self.sessionID = sessionID
        self.status = status
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.failureCode = failureCode
        self.stateVersion = stateVersion
    }
}

public struct RayToolCallRecord: Codable, Equatable, Sendable {
    public let callID: RayToolCallID
    public let sessionID: RaySessionID
    public let turnID: RayTurnID
    public let name: String
    public let iteration: Int
    public let argumentsDigest: String
    public var status: RayToolResultStatus
    public let startedAt: Date
    public var finishedAt: Date?

    public init(callID: RayToolCallID, sessionID: RaySessionID, turnID: RayTurnID, iteration: Int = 0, name: String, argumentsDigest: String, status: RayToolResultStatus, startedAt: Date, finishedAt: Date?) {
        self.callID = callID
        self.sessionID = sessionID
        self.turnID = turnID
        self.name = name
        self.iteration = iteration
        self.argumentsDigest = argumentsDigest
        self.status = status
        self.startedAt = startedAt
        self.finishedAt = finishedAt
    }
}
