import Foundation

/// The only scope in which stored Ray dialog archives may be searched or cleared. Constructed by
/// the runtime from the active account, profile, normalized address and session-id prefix; never
/// from tool arguments or model text.
public struct RayArchiveScope: Hashable, Sendable {
    public let accountID: RayAccountID
    public let profileID: RayProfileID
    public let baseURL: String
    /// Session-id prefix of the dialogs allowed for the active scope. An empty prefix is valid only
    /// for owner-facing deletion of archived derivatives of this profile and address; search
    /// always requires a non-empty prefix.
    public let sessionPrefix: String

    public init(accountID: RayAccountID, profileID: RayProfileID, baseURL: String, sessionPrefix: String) {
        self.accountID = accountID
        self.profileID = profileID
        self.baseURL = baseURL
        self.sessionPrefix = sessionPrefix
    }

    public func permits(_ sessionID: RaySessionID) -> Bool {
        return !self.sessionPrefix.isEmpty && sessionID.rawValue.hasPrefix(self.sessionPrefix)
    }
}

/// A stable reference to one archived message of a Ray dialog. The account is never part of the
/// reference: it always comes from the runtime. Links use the bounded `[[ray:SESSION:SEQUENCE]]`
/// form and become clickable only after a successful archive tool result confirmed them.
public struct RayArchiveReference: Hashable, Codable, Sendable {
    public let sessionID: RaySessionID
    public let sequence: RayMessageSequence

    public init(sessionID: RaySessionID, sequence: RayMessageSequence) {
        self.sessionID = sessionID
        self.sequence = sequence
    }

    public var modelReference: String {
        return self.sessionID.rawValue + ":" + String(self.sequence.value)
    }

    public var link: String {
        return "[[ray:" + self.modelReference + "]]"
    }

    /// Parses the inner `session:sequence` form. Session ids are bounded ASCII tokens; the sequence
    /// is a non-negative decimal Int64.
    public init?(modelReference: String) {
        let parts = modelReference.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let session = String(parts[0])
        let sequenceText = String(parts[1])
        guard !session.isEmpty, session.count <= 128,
              session.unicodeScalars.allSatisfy({ scalar in
                  let value = scalar.value
                  return (value >= 48 && value <= 57) || (value >= 97 && value <= 122) || (value >= 65 && value <= 90) || value == 45 || value == 95
              }),
              !sequenceText.isEmpty, sequenceText.count <= 19,
              sequenceText.unicodeScalars.allSatisfy({ $0.value >= 48 && $0.value <= 57 }),
              let sequence = Int64(sequenceText), sequence >= 0 else {
            return nil
        }
        self.sessionID = RaySessionID(session)
        self.sequence = RayMessageSequence(sequence)
    }
}

/// One bounded archive hit. `snippet` is untrusted stored text and must be sanitized again before
/// it is shown to the model or to the owner.
public struct RayArchiveRecord: Equatable, Sendable {
    public let reference: RayArchiveReference
    public let sessionTitle: String
    public let role: RayRole
    public let snippet: String
    public let createdAt: Date

    public init(reference: RayArchiveReference, sessionTitle: String, role: RayRole, snippet: String, createdAt: Date) {
        self.reference = reference
        self.sessionTitle = sessionTitle
        self.role = role
        self.snippet = snippet
        self.createdAt = createdAt
    }
}

public enum RayArchiveError: Error, Equatable, Sendable {
    case denied
    case unavailable
}

/// Storage boundary for the searchable archive of Ray dialogs. All queries are limited to one
/// immutable scope; the scope is checked against the account and profile before ranking and again
/// for each returned row.
public protocol RayArchiveStore: Sendable {
    func searchRayArchive(query: String, scope: RayArchiveScope, limit: Int) async throws -> [RayArchiveRecord]
    /// Deletes archived message copies, their full-text index rows and compaction summaries for
    /// the scope's profile and address (and session prefix, when non-empty). Active dialogs,
    /// messages and owner facts are not changed.
    func deleteRayArchiveDerivatives(scope: RayArchiveScope) async throws
}
