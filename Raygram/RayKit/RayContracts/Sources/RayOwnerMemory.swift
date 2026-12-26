import Foundation

/// Constructed by the runtime from the selected profile, never from tool arguments.
public struct RayMemoryDomain: Hashable, Sendable {
    public let accountID: RayAccountID
    public let profileID: RayProfileID
    public let baseURL: String

    public init(accountID: RayAccountID, profileID: RayProfileID, baseURL: String) {
        self.accountID = accountID
        self.profileID = profileID
        self.baseURL = baseURL
    }
}

public struct RayMemoryAccess: Equatable, Sendable {
    public let domain: RayMemoryDomain
    public let revision: Int64
    public let enabled: Bool
    public let model: String?
    public let searchAvailable: Bool
    public let epoch: String

    public init(domain: RayMemoryDomain, revision: Int64, enabled: Bool, model: String?, searchAvailable: Bool, epoch: String) {
        self.domain = domain
        self.revision = revision
        self.enabled = enabled
        self.model = model
        self.searchAvailable = searchAvailable
        self.epoch = epoch
    }

    public var sessionPrefix: String { "panel-memory-" + self.epoch + "-" }

    public func permits(_ profile: RayProfile, accountID: RayAccountID, normalizedURL: String) -> Bool {
        self.enabled && self.searchAvailable && !self.epoch.isEmpty && !profile.model.isEmpty &&
        self.domain.accountID == accountID && self.domain.profileID == profile.id &&
        self.domain.baseURL == normalizedURL && RayEndpoint.address(profile.baseURL) == normalizedURL && self.model == profile.model
    }
}

public struct RayOwnerFact: Codable, Equatable, Sendable, Identifiable {
    public let formatVersion: Int
    public let revision: Int64
    public let id: String
    public let text: String
    public let tags: [String]
    public let category: String
    public let createdAt: Date
    public let updatedAt: Date
    public let origin: RayOrigin
    public let audience: RayAudience

    public init(id: String, revision: Int64, text: String, tags: [String], createdAt: Date, updatedAt: Date) {
        self.formatVersion = 1
        self.revision = revision
        self.id = id
        self.text = text
        self.tags = tags
        self.category = "general"
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.origin = .owner
        self.audience = .ownerPrivate
    }

    public var item: RayMemoryItem {
        RayMemoryItem(id: self.id, category: self.category, content: self.text, source: nil, origin: self.origin, audience: self.audience, createdAt: self.createdAt)
    }
}

public enum RayMemoryChange: Sendable {
    case storage(Bool)
    case consent(model: String?)
    case add(text: String, tags: [String])
    case replace(id: String, revision: Int64, text: String, tags: [String])
    case forget(id: String, revision: Int64)
    case clear
}

public enum RayMemoryError: Error, Equatable, Sendable {
    case denied, conflict, duplicate, invalidText, unsupported, unavailable
}

public protocol RayOwnerMemoryStore: Sendable {
    func memoryAccess(_ domain: RayMemoryDomain) async throws -> RayMemoryAccess
    func changeMemory(_ change: RayMemoryChange, expected: RayMemoryAccess) async throws -> RayMemoryAccess
    func listFacts(_ access: RayMemoryAccess) async throws -> [RayOwnerFact]
    func searchFacts(_ query: String, access: RayMemoryAccess, limit: Int) async throws -> [RayOwnerFact]
}
