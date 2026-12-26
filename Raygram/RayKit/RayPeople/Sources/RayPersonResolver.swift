import Foundation
import RayContracts

/// Deterministic, account-local person resolution. Identity is always the stable PeerId; a
/// changed display name or username never changes which person a card refers to. Ranking order:
/// exact PeerId, owner alias, display name, username. Ambiguity is reported instead of silently
/// choosing a recipient, and the resolver keeps no state between calls (a task-scoped choice is
/// the caller's decision, not a stored merge).
public enum RayPersonResolver {
    public static func author(of message: RayTelegramMessage, in chat: RayTelegramChatInfo, owner: Int64, scope: RayPeopleScope) -> RayAgreementAuthor? {
        guard chat.type == .privateChat, chat.canReadHistory, !chat.protection.isRestrictedForRay,
              chat.peerID != owner, scope.permits(chat.peerID), message.ref.accountID == scope.accountID,
              message.ref.peerID == chat.peerID, message.ref.threadID == nil, message.ref.namespace == 0,
              message.ref.messageID > 0, message.isReadable, !message.isPaid, message.isForwarded == false,
              message.restrictions.isEmpty, message.isOwn == message.isOutgoing else { return nil }
        if message.isOwn { return message.authorID == owner ? .owner : nil }
        return message.authorID == chat.peerID ? .other : nil
    }

    public static func normalize(_ text: String) -> String {
        return text.precomposedStringWithCanonicalMapping.lowercased()
            .replacingOccurrences(of: "ё", with: "е")
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    public static func resolve(query: String, people: [RayPerson], allowedPeerIDs: Set<Int64>, limit: Int = 5) -> [RayPersonCandidate] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = self.normalize(trimmed)
        guard !trimmed.isEmpty, !normalized.isEmpty, limit > 0 else { return [] }
        let numeric = Int64(trimmed)
        // A weak hint for Russian dative names in addressed drafts (Саше → Саша).
        // This only adds options to the picker; it never binds an action.
        let stem = String(normalized.dropLast())
        let dative = normalized.hasSuffix("е") && stem.count >= 2 && !normalized.contains(" ")
        var matches: [RayPersonCandidate] = []
        for person in people where person.peerID != 0 && allowedPeerIDs.contains(person.peerID) {
            var best: (RayPersonMatchKind, Int)?
            func offer(_ kind: RayPersonMatchKind, _ score: Int) {
                if best == nil || score > best!.1 || (score == best!.1 && kind.rank < best!.0.rank) {
                    best = (kind, score)
                }
            }
            if let numeric {
                if numeric == person.peerID {
                    matches.append(RayPersonCandidate(person: person, match: .id, score: 100))
                }
                continue
            }
            let aliasValues = person.aliases.map(self.normalize).filter { !$0.isEmpty }
            if !normalized.hasPrefix("@"), aliasValues.contains(normalized) {
                offer(.alias, 90)
            } else if !normalized.hasPrefix("@"), aliasValues.contains(where: { $0.contains(normalized) }) {
                offer(.alias, 45)
            }
            if !normalized.hasPrefix("@"), let name = person.displayName.map(self.normalize), !name.isEmpty {
                if name == normalized {
                    offer(.displayName, 60)
                } else if name.contains(normalized) {
                    offer(.displayName, 50)
                } else if dative, let first = name.split(separator: " ").first,
                          first == stem + "а" || first == stem + "я" {
                    offer(.context, 20)
                }
            }
            if let username = person.username.map(self.normalize) {
                let bare = username.hasPrefix("@") ? String(username.dropFirst()) : username
                let queryBare = normalized.hasPrefix("@") ? String(normalized.dropFirst()) : normalized
                if !bare.isEmpty, bare == queryBare {
                    offer(.username, 40)
                } else if !normalized.hasPrefix("@"), !bare.isEmpty, bare.contains(queryBare) {
                    offer(.username, 30)
                }
            }
            if let best {
                matches.append(RayPersonCandidate(person: person, match: best.0, score: best.1))
            }
        }
        matches.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.match.rank != rhs.match.rank { return lhs.match.rank < rhs.match.rank }
            return lhs.person.peerID < rhs.person.peerID
        }
        return Array(matches.prefix(limit))
    }
}

private extension RayPersonMatchKind {
    var rank: Int {
        switch self {
        case .id: return 0
        case .alias: return 1
        case .displayName: return 2
        case .username: return 3
        case .context: return 4
        }
    }
}
