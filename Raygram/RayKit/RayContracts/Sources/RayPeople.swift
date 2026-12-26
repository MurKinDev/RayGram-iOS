import Foundation

/// The runtime-fixed access scope for people and relationship memory. The account is implicit in
/// the per-account database; `allowedPeerIDs` limits every read, write and returned source. An
/// empty set fails closed. The model never chooses the scope.
public struct RayPeopleScope: Hashable, Sendable {
    public let accountID: RayAccountID
    public let allowedPeerIDs: Set<Int64>

    public init(accountID: RayAccountID, allowedPeerIDs: Set<Int64>) {
        self.accountID = accountID
        self.allowedPeerIDs = allowedPeerIDs
    }

    public func permits(_ peerID: Int64) -> Bool {
        return peerID != 0 && self.allowedPeerIDs.contains(peerID)
    }
}

/// One person card. `peerID` is the stable identity key (the account is implicit); display name
/// and username are mutable Telegram snapshots. Aliases are owner-confirmed names stored
/// separately and never derived automatically from a number, name or username.
public struct RayPerson: Codable, Equatable, Sendable {
    public let peerID: Int64
    public var displayName: String?
    public var username: String?
    public var aliases: [String]
    public var observationsEnabled = false
    public var lastObservedMessageID: Int32?
    public var updatedAt: Date

    public init(peerID: Int64, displayName: String? = nil, username: String? = nil, aliases: [String] = [], updatedAt: Date) {
        self.peerID = peerID
        self.displayName = displayName
        self.username = username
        self.aliases = aliases
        self.updatedAt = updatedAt
    }
}

public enum RayPersonMatchKind: String, Codable, Equatable, Sendable {
    case id
    case alias
    case displayName
    case username
    case context
}

public struct RayPersonCandidate: Equatable, Sendable {
    public let person: RayPerson
    public let match: RayPersonMatchKind
    public let score: Int

    public init(person: RayPerson, match: RayPersonMatchKind, score: Int) {
        self.person = person
        self.match = match
        self.score = score
    }
}

/// A statement or a model inference about a person. Automatic observation collection is off by
/// default; the store checks the card's explicit switch and keeps the source kind separate.
public enum RayObservationKind: String, Codable, Equatable, Sendable {
    case statement
    case modelInference
    case ownerCorrection
}

public struct RayPersonObservation: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let peerID: Int64
    public let text: String
    public let kind: RayObservationKind
    public let source: RayTelegramMessageRef
    public let createdAt: Date

    public init(id: String, peerID: Int64, text: String, kind: RayObservationKind, source: RayTelegramMessageRef, createdAt: Date) {
        self.id = id
        self.peerID = peerID
        self.text = text
        self.kind = kind
        self.source = source
        self.createdAt = createdAt
    }
}

public enum RayAgreementAuthor: String, Codable, Equatable, Sendable {
    case owner
    case other
}

public enum RayAgreementStatus: String, Codable, Equatable, Sendable {
    case open
    case fulfilled
    case cancelled
}

/// A promise or agreement tied to its author, recipient, optional due date, status and source
/// message. `author == .owner` has `authorPeerID == nil`; another participant's promise must name
/// their peer. The whole agreement is excluded when its chat is outside the scope.
public struct RayAgreement: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let text: String
    public let author: RayAgreementAuthor
    public let authorPeerID: Int64?
    public let recipientPeerID: Int64?
    public let dueAt: Date?
    public let status: RayAgreementStatus
    public let source: RayTelegramMessageRef?
    public let createdAt: Date
    public let updatedAt: Date
    public let revision: Int64

    public init(
        id: String, text: String, author: RayAgreementAuthor, authorPeerID: Int64? = nil,
        recipientPeerID: Int64? = nil, dueAt: Date? = nil, status: RayAgreementStatus = .open,
        source: RayTelegramMessageRef? = nil, createdAt: Date, updatedAt: Date, revision: Int64
    ) {
        self.id = id
        self.text = text
        self.author = author
        self.authorPeerID = authorPeerID
        self.recipientPeerID = recipientPeerID
        self.dueAt = dueAt
        self.status = status
        self.source = source
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.revision = revision
    }
}

public enum RayPeopleError: Error, Equatable, Sendable {
    case denied
    case conflict
    case invalid
    case unavailable
}

/// Per-account store of people cards, owner aliases, observations and agreements. Every call
/// checks the immutable scope before reading or writing; permissions on a peer never widen because
/// of a model argument.
public protocol RayPeopleStore: Sendable {
    func people(scope: RayPeopleScope, limit: Int) async throws -> [RayPerson]
    func person(peerID: Int64, scope: RayPeopleScope) async throws -> RayPerson?
    func upsertPerson(peerID: Int64, displayName: String?, username: String?, scope: RayPeopleScope) async throws -> RayPerson
    func replaceAliases(peerID: Int64, aliases: [String], scope: RayPeopleScope) async throws -> RayPerson
    func deletePerson(peerID: Int64, scope: RayPeopleScope) async throws

    func observations(peerID: Int64, scope: RayPeopleScope) async throws -> [RayPersonObservation]
    func setObservationsEnabled(_ enabled: Bool, peerID: Int64, scope: RayPeopleScope) async throws
    func addObservation(source: RayTelegramMessageRef, text: String, kind: RayObservationKind, scope: RayPeopleScope) async throws -> RayPersonObservation?
    func correctObservation(_ item: RayPersonObservation, text: String, scope: RayPeopleScope) async throws
    func deleteObservation(id: String, peerID: Int64, scope: RayPeopleScope) async throws

    func agreements(scope: RayPeopleScope, author: RayAgreementAuthor?, status: RayAgreementStatus?, peerID: Int64?, limit: Int) async throws -> [RayAgreement]
    func addAgreement(text: String, author: RayAgreementAuthor, authorPeerID: Int64?, recipientPeerID: Int64?, dueAt: Date?, source: RayTelegramMessageRef?, scope: RayPeopleScope) async throws -> RayAgreement
    func updateAgreement(id: String, revision: Int64, text: String, dueAt: Date?, status: RayAgreementStatus, scope: RayPeopleScope) async throws -> RayAgreement
    func deleteAgreement(id: String, scope: RayPeopleScope) async throws
}
