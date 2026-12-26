import Foundation

/// Stable identifiers of the Ray runtime. Every kind is its own type: a session id can not be
/// passed where a turn id is expected.
public struct RayAccountID: RawRepresentable, Hashable, Codable, Sendable, CustomStringConvertible {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public var description: String { self.rawValue }
}

public struct RayProfileID: RawRepresentable, Hashable, Codable, Sendable, CustomStringConvertible {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public var description: String { self.rawValue }
}

public struct RaySessionID: RawRepresentable, Hashable, Codable, Sendable, CustomStringConvertible {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public var description: String { self.rawValue }
}

public struct RayTurnID: RawRepresentable, Hashable, Codable, Sendable, CustomStringConvertible {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public var description: String { self.rawValue }
}

public struct RayToolCallID: RawRepresentable, Hashable, Codable, Sendable, CustomStringConvertible {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public var description: String { self.rawValue }
}

/// Identity of a user intent. The runtime creates it at admission; a repeated tap, a redraw or a
/// retry of the same intent keeps it. Only a new explicit owner intent gets a new id.
public struct RayOperationID: RawRepresentable, Hashable, Codable, Sendable, CustomStringConvertible {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public var description: String { self.rawValue }
}

/// Sequence number inside a session. Postbox-style message ids are 32-bit; the transcript uses a
/// 64-bit sequence, so no lossy conversion happens anywhere.
public struct RayMessageSequence: Hashable, Codable, Sendable, Comparable {
    public let value: Int64
    public init(_ value: Int64) { self.value = value }
    public static func < (lhs: RayMessageSequence, rhs: RayMessageSequence) -> Bool {
        return lhs.value < rhs.value
    }
}

// MARK: - Policy dimensions

/// Who may see and consume the data. Independent from retention.
public enum RayAudience: String, Codable, Sendable {
    case ownerPrivate
    case shared
    case unknown
}

/// How long the data lives. Independent from audience: a private session can be ephemeral.
public enum RayRetention: String, Codable, Sendable {
    case ephemeral
    case session
    case persistent
}

/// Where the data came from.
public enum RayOrigin: String, Codable, Sendable {
    case owner
    case telegram
    case tool
    case system
}

/// What this context is allowed to do. Built by the app from settings, never by the model.
public struct RayAuthorization: Codable, Equatable, Sendable {
    public let allowedToolNames: Set<String>
    public let allowedOrigins: Set<RayOrigin>
    public let allowNetwork: Bool

    public init(allowedToolNames: Set<String>, allowedOrigins: Set<RayOrigin>, allowNetwork: Bool) {
        self.allowedToolNames = allowedToolNames
        self.allowedOrigins = allowedOrigins
        self.allowNetwork = allowNetwork
    }

    public func allows(tool name: String) -> Bool {
        return self.allowedToolNames.contains(name)
    }
}

/// Everything the app fixes for a turn. The model can not change any of it.
public struct RayTrustedContext: Codable, Equatable, Sendable {
    public let accountID: RayAccountID
    public let audience: RayAudience
    public let retention: RayRetention
    public let origin: RayOrigin
    public let authorization: RayAuthorization
    public let baseURL: String
    public let capabilityGeneration: Int
    public let accessPolicy: RayAccessPolicy

    public init(accountID: RayAccountID, audience: RayAudience, retention: RayRetention, origin: RayOrigin, authorization: RayAuthorization, baseURL: String, capabilityGeneration: Int, accessPolicy: RayAccessPolicy = .standard) {
        self.accountID = accountID
        self.audience = audience
        self.retention = retention
        self.origin = origin
        self.authorization = authorization
        self.baseURL = baseURL
        self.capabilityGeneration = capabilityGeneration
        self.accessPolicy = accessPolicy
    }
}
