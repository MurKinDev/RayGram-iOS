import Foundation
import RayContracts

// Pure, Foundation-only helpers of the read-only Telegram adapter. This file never imports
// Telegram, Postbox or UI modules: it is compiled into the host test target together with the
// tool wrappers, so policy, parsing, escaping and formatting are verified without an account.

enum RGRayReadLimits {
    static let defaultHistoryLimit = 20
    static let maxHistoryLimit = 50
    static let maxSearchLimit = 30
    static let maxReadRefs = 30
    static let maxContextWindow = 20
    static let maxChatListLimit = 50
    static let maxMembersLimit = 50
    static let maxMessageTextLength = 1_200
    static let maxAuthorLength = 120
    static let maxTitleLength = 200
    static let maxNoteLength = 300
    static let maxToolOutputCharacters = 7_000
    static let maxToolInputQueryLength = 200
}

// MARK: - Strict decimal parsing

enum RGRayReadDecimal {
    /// Strict ASCII decimal integer: optional leading `-`, digits only, no `+`, whitespace or hex.
    static func int64(_ string: String) -> Int64? {
        guard isValidDecimalSyntax(string) else { return nil }
        return Int64(string)
    }

    static func int32(_ string: String) -> Int32? {
        guard isValidDecimalSyntax(string) else { return nil }
        return Int32(string)
    }

    private static func isValidDecimalSyntax(_ string: String) -> Bool {
        let bytes = Array(string.utf8)
        guard !bytes.isEmpty, bytes.count <= 21 else { return false }
        var index = 0
        if bytes[0] == 45 { // '-'
            guard bytes.count > 1 else { return false }
            index = 1
        }
        guard index < bytes.count else { return false }
        for i in index ..< bytes.count {
            let byte = bytes[i]
            guard byte >= 48, byte <= 57 else { return false }
        }
        // Reject "-0" and non-canonical leading zeroes only when they could mean something else:
        // "0" itself is valid, "-0" is rejected as a malformed negative identifier.
        if index == 1, bytes.count == 2, bytes[1] == 48 {
            return false
        }
        return true
    }
}

// MARK: - Reference codec

enum RGRayReadRefCodec {
    static func parseMessageRef(_ raw: String, accountID: RayAccountID) -> Result<RayTelegramMessageRef, RGRayReadToolError> {
        let parts = raw.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3 || parts.count == 4 else {
            return .failure(.invalidArgument("ref must be peer:namespace:message[:thread]"))
        }
        guard let peerID = RGRayReadDecimal.int64(parts[0]), peerID != 0 else {
            return .failure(.invalidArgument("ref has an invalid peer id"))
        }
        guard let namespace = RGRayReadDecimal.int32(parts[1]), namespace >= 0 else {
            return .failure(.invalidArgument("ref has an invalid namespace"))
        }
        guard let messageID = RGRayReadDecimal.int32(parts[2]), messageID > 0 else {
            return .failure(.invalidArgument("ref has an invalid message id"))
        }
        var threadID: Int64?
        if parts.count == 4 {
            guard let parsed = RGRayReadDecimal.int64(parts[3]), parsed > 0 else {
                return .failure(.invalidArgument("ref has an invalid thread id"))
            }
            threadID = parsed
        }
        return .success(RayTelegramMessageRef(accountID: accountID, peerID: peerID, namespace: namespace, messageID: messageID, threadID: threadID))
    }

    static func parseChatRef(peerIDString: String, threadIDString: String?, accountID: RayAccountID) -> Result<RayTelegramChatRef, RGRayReadToolError> {
        guard let peerID = RGRayReadDecimal.int64(peerIDString), peerID != 0 else {
            return .failure(.invalidArgument("peer_id must be a decimal Int64 string"))
        }
        var threadID: Int64?
        if let threadIDString {
            guard let parsed = RGRayReadDecimal.int64(threadIDString), parsed > 0 else {
                return .failure(.invalidArgument("thread_id must be a decimal positive Int64 string"))
            }
            threadID = parsed
        }
        return .success(RayTelegramChatRef(accountID: accountID, peerID: peerID, threadID: threadID))
    }

    static func isValid(_ ref: RayTelegramMessageRef) -> Bool {
        return ref.peerID != 0 && ref.namespace >= 0 && ref.messageID > 0 && (ref.threadID == nil || (ref.threadID ?? 0) > 0)
    }

    static func link(for ref: RayTelegramMessageRef) -> String {
        var value = "[[tg:\(ref.peerID):\(ref.namespace):\(ref.messageID)"
        if let threadID = ref.threadID {
            value += ":\(threadID)"
        }
        value += "]]"
        return value
    }
}

// MARK: - Untrusted text handling

enum RGRayReadUntrustedText {
    /// Neutralizes any citation-like marker inside data coming from Telegram. Inserting U+200B
    /// between repeated square brackets keeps the text readable while guaranteeing that the result
    /// never contains `[[` or `]]` and therefore can not forge a `[[tg:...]]` marker.
    static func escapeMarkers(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        var result = text
        while let range = result.range(of: "[[") {
            result.replaceSubrange(range, with: "[\u{200B}[")
        }
        while let range = result.range(of: "]]") {
            result.replaceSubrange(range, with: "]\u{200B}]")
        }
        return result
    }

    static func sanitize(_ text: String, maxLength: Int) -> String {
        guard !text.isEmpty, maxLength > 0 else { return "" }
        var normalized = ""
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x0A, 0x09:
                normalized.unicodeScalars.append(scalar)
            case 0x0D:
                normalized.append("\n")
            case 0x00 ... 0x08, 0x0B, 0x0C, 0x0E ... 0x1F, 0x7F:
                continue
            case 0x202A ... 0x202E, 0x2066 ... 0x2069:
                // Directional overrides can hide text from the owner; drop them.
                continue
            default:
                normalized.unicodeScalars.append(scalar)
            }
        }
        let escaped = self.escapeMarkers(normalized)
        if escaped.count > maxLength {
            return String(escaped.prefix(maxLength)) + "…"
        }
        return escaped
    }

    static func sanitizeTitle(_ text: String) -> String {
        return self.sanitize(text, maxLength: RGRayReadLimits.maxTitleLength)
    }

    static func sanitizeAuthor(_ text: String) -> String {
        return self.sanitize(text, maxLength: RGRayReadLimits.maxAuthorLength)
    }
}

// MARK: - Dates and time zones

enum RGRayReadDate {
    /// Parses ISO 8601 with an explicit offset, or a local date/time without an offset interpreted
    /// in `timeZone`. A date-only upper bound covers the whole day in that time zone.
    static func parseFilter(_ raw: String, timeZone: TimeZone, endOfDayForDateOnly: Bool) -> Date? {
        let string = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !string.isEmpty else { return nil }
        let isoFractional = ISO8601DateFormatter()
        isoFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        isoFractional.timeZone = TimeZone(secondsFromGMT: 0)
        let isoSeconds = ISO8601DateFormatter()
        isoSeconds.formatOptions = [.withInternetDateTime]
        isoSeconds.timeZone = TimeZone(secondsFromGMT: 0)
        if let date = isoFractional.date(from: string) ?? isoSeconds.date(from: string) {
            return date
        }
        if let date = self.dateFormatter("yyyy-MM-dd", timeZone: timeZone).date(from: string) {
            if endOfDayForDateOnly {
                return date.addingTimeInterval(86_400.0 - 0.001)
            }
            return date
        }
        let localPatterns = ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm"]
        for pattern in localPatterns {
            if let date = self.dateFormatter(pattern, timeZone: timeZone).date(from: string) {
                return date
            }
        }
        return nil
    }

    static func format(_ date: Date, timeZone: TimeZone) -> String {
        let formatter = self.dateFormatter("yyyy-MM-dd'T'HH:mm:ssXXXXX", timeZone: timeZone)
        return formatter.string(from: date)
    }

    private static func dateFormatter(_ format: String, timeZone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = format
        return formatter
    }
}

// MARK: - Errors

enum RGRayReadToolError: Error, Equatable {
    case invalidArgument(String)
    case denied(String)
    case unavailable(String)
    case failed(String)
    case cancelled

    var message: String {
        switch self {
        case let .invalidArgument(detail): return detail
        case let .denied(detail): return detail
        case let .unavailable(detail): return detail
        case let .failed(detail): return detail
        case .cancelled: return "cancelled"
        }
    }

    var code: String {
        switch self {
        case .invalidArgument: return "invalid_argument"
        case .denied: return "denied"
        case .unavailable: return "unavailable"
        case .failed: return "failed"
        case .cancelled: return "cancelled"
        }
    }

    var status: RayToolResultStatus {
        switch self {
        case .invalidArgument, .failed: return .error
        case .denied: return .denied
        case .unavailable: return .unavailable
        case .cancelled: return .interrupted
        }
    }
}

extension RayTelegramError {
    var readToolError: RGRayReadToolError {
        switch self {
        case .notFound:
            return .unavailable("not found")
        case .unavailable:
            return .unavailable("unavailable")
        case let .protected(reason):
            return .denied(reason ?? "chat is protected")
        case let .forbidden(detail):
            return .denied(detail)
        case .noSelection:
            return .unavailable("nothing is selected")
        case let .ambiguous(detail):
            return .failed(detail)
        case let .unsupported(detail):
            return .unavailable(detail)
        case let .network(detail):
            return .failed(detail)
        case .cancelled:
            return .cancelled
        case let .failed(detail):
            return .failed(detail)
        }
    }
}

// MARK: - Access policy

/// Pure evaluation of the captured owner policy for one turn. The reader and the tools share the
/// same rules; the Reader remains the authority because it also checks the real chat protection and
/// the live `isValid` closure.
struct RGRayReadAccess: Sendable {
    let accountID: RayAccountID
    let snapshot: RayClientContextSnapshot
    let policy: RayAccessPolicy

    init(accountID: RayAccountID, snapshot: RayClientContextSnapshot, policy: RayAccessPolicy) {
        self.accountID = accountID
        self.snapshot = snapshot
        self.policy = policy
    }

    var currentChat: RayTelegramChatInfo? {
        return self.isAccountConsistent ? self.snapshot.currentChat : nil
    }

    var currentPeerID: Int64? {
        return self.currentChat?.peerID
    }

    var currentThreadID: Int64? {
        return self.isAccountConsistent ? self.snapshot.currentThreadID : nil
    }

    var isAccountConsistent: Bool {
        return self.snapshot.accountID == self.accountID
    }

    func isCurrent(peerID: Int64) -> Bool {
        return self.currentPeerID == peerID
    }

    func allowsChat(peerID: Int64) -> Bool {
        guard self.isAccountConsistent else { return false }
        let isCurrent = self.isCurrent(peerID: peerID)
        return self.policy.allowsChat(peerID: peerID, isCurrent: isCurrent)
    }

    /// Any non-current chat needs an explicit grant and the "search outside" permission is a
    /// separate switch: it gates discovery (list/search chats and searching other chats).
    func allowsDiscoveryOfOtherChats() -> Bool {
        return self.policy.allowSearchOutsideCurrentChat
    }

    func checkDiscoveryOfOtherChats() -> RGRayReadToolError? {
        guard self.isAccountConsistent else {
            return .denied("the request does not belong to the active account")
        }
        guard self.allowsDiscoveryOfOtherChats() else {
            return .denied("search outside the current chat is not allowed")
        }
        guard !self.policy.allowedPeerIDs.isEmpty else {
            return .denied("no other chats are allowed")
        }
        return nil
    }

    func allowsTool(_ name: String) -> Bool {
        return self.policy.allowsTool(name)
    }

    /// Validates a direct target (chat info, history, context, members, unread, etc.).
    func checkChat(peerID: Int64, threadID: Int64?) -> RGRayReadToolError? {
        guard self.isAccountConsistent else {
            return .denied("the request does not belong to the active account")
        }
        guard self.allowsChat(peerID: peerID) else {
            return .denied("chat is outside the allowed scope")
        }
        if let threadID {
            if let currentPeer = self.currentPeerID, currentPeer == peerID, let currentThread = self.currentThreadID, threadID != currentThread {
                return .denied("topic is outside the current scope")
            }
        }
        return nil
    }

    func effectiveThreadID(peerID: Int64, requested: Int64?) -> Int64? {
        if requested != nil {
            return requested
        }
        if self.isCurrent(peerID: peerID) {
            return self.currentThreadID
        }
        return nil
    }

    /// Validates a search request before any data is read. `includeOtherChats` needs both the
    /// explicit grants and the "search outside current chat" permission.
    func checkSearch(peerID: Int64?, includeOtherChats: Bool) -> RGRayReadToolError? {
        guard self.isAccountConsistent else {
            return .denied("the request does not belong to the active account")
        }
        if let peerID {
            if self.isCurrent(peerID: peerID) {
                guard self.allowsChat(peerID: peerID) else {
                    return .denied("chat is outside the allowed scope")
                }
            } else {
                guard self.allowsChat(peerID: peerID) else {
                    return .denied("chat is outside the allowed scope")
                }
                guard self.policy.allowSearchOutsideCurrentChat else {
                    return .denied("search outside the current chat is not allowed")
                }
            }
        }
        if includeOtherChats {
            guard self.policy.allowSearchOutsideCurrentChat else {
                return .denied("search outside the current chat is not allowed")
            }
            guard !self.policy.allowedPeerIDs.isEmpty else {
                return .denied("no other chats are allowed")
            }
        }
        return nil
    }

    /// Peer ids this adapter may expose in lists/unread scans: the current chat (when allowed) and
    /// the explicitly granted chats. Nothing else is ever enumerated.
    var visiblePeerIDs: [Int64] {
        guard self.isAccountConsistent else { return [] }
        var ids: [Int64] = []
        if let current = self.currentPeerID, self.policy.allowCurrentChat {
            ids.append(current)
        }
        for peerID in self.policy.orderedAllowedPeers where peerID != self.currentPeerID {
            // The current chat is controlled by `allowCurrentChat`: when it is off, even an
            // explicit peer id grant does not expose the current chat.
            if self.allowsChat(peerID: peerID) {
                ids.append(peerID)
            }
        }
        return ids
    }

    /// Explicit grants usable for searches/discovery of other chats.
    var searchableOtherPeerIDs: [Int64] {
        guard self.isAccountConsistent, self.policy.allowSearchOutsideCurrentChat else { return [] }
        return self.policy.orderedAllowedPeers.filter { peerID in
            return !self.isCurrent(peerID: peerID) && self.allowsChat(peerID: peerID)
        }
    }

    func checkMessageRef(_ ref: RayTelegramMessageRef) -> RGRayReadToolError? {
        guard ref.accountID == self.accountID else {
            return .denied("reference belongs to another account")
        }
        guard RGRayReadRefCodec.isValid(ref) else {
            return .invalidArgument("reference is malformed")
        }
        if let threadID = ref.threadID {
            return self.checkChat(peerID: ref.peerID, threadID: threadID)
        }
        return self.checkChat(peerID: ref.peerID, threadID: nil)
    }

    func filterRefs(_ refs: [RayTelegramMessageRef]) -> [RayTelegramMessageRef] {
        var result: [RayTelegramMessageRef] = []
        var seen = Set<RayTelegramMessageRef>()
        for ref in refs {
            guard self.checkMessageRef(ref) == nil else { continue }
            if seen.insert(ref).inserted {
                result.append(ref)
            }
        }
        return result
    }

    func allowsProtected(ref: RayTelegramMessageRef, actualThreadID: Int64?) -> Bool {
        guard self.isAccountConsistent else { return false }
        guard self.allowsChat(peerID: ref.peerID) else { return false }
        if self.isCurrent(peerID: ref.peerID), let currentThread = self.currentThreadID {
            // The allowed scope of the current chat is its topic; the actual message topic wins.
            let actual = actualThreadID ?? ref.threadID
            if actual != currentThread {
                return false
            }
        }
        return true
    }
}

// MARK: - Protection and message filtering

enum RGRayReadContentPolicy {
    static func isReadable(_ message: RayTelegramMessage, protection: RayTelegramChatProtection) -> Bool {
        if protection.isRestrictedForRay {
            return false
        }
        if !message.isReadable {
            return false
        }
        if message.isPaid {
            return false
        }
        if !message.restrictions.isEmpty {
            return false
        }
        return true
    }

    static func isReadableChat(_ info: RayTelegramChatInfo) -> Bool {
        if info.protection.isRestrictedForRay {
            return false
        }
        if !info.canReadHistory {
            return false
        }
        return true
    }

    static func matchesTopic(_ message: RayTelegramMessage, topicID: Int64?) -> Bool {
        guard let topicID else { return true }
        if let messageTopic = message.forumTopicID {
            return messageTopic == topicID
        }
        // The General topic is represented as 1 in Telegram, while messages of a non-forum chat
        // have no topic id at all. A forum topic filter must never match a different topic.
        return topicID == 1
    }

    static func matchesDate(_ date: Date, from: Date?, to: Date?) -> Bool {
        if let from, date < from { return false }
        if let to, date > to { return false }
        return true
    }

    static func matches(_ message: RayTelegramMessage, fromUserID: Int64?, fromDate: Date?, toDate: Date?, topicID: Int64?, protection: RayTelegramChatProtection) -> Bool {
        guard self.isReadable(message, protection: protection) else { return false }
        if !self.matchesTopic(message, topicID: topicID) {
            return false
        }
        if let fromUserID, message.authorID != fromUserID {
            return false
        }
        if !self.matchesDate(message.date, from: fromDate, to: toDate) {
            return false
        }
        return true
    }
}

// MARK: - Output formatting

/// Metadata and content come from the same authorized Postbox read. No tool call
/// per chat is needed to resolve names, counts or personal mentions.
struct RGRayUnreadBatch: Sendable {
    let page: RayTelegramHistoryPage
    let chats: [Int64: RayTelegramChatInfo]
    let mentions: Set<RayTelegramMessageRef>
}

protocol RGRayUnreadBatchReading: RayTelegramReading {
    func unreadBatch(chats: [RayTelegramChatRef]?, limit: Int) async -> Result<RGRayUnreadBatch, RayTelegramError>
}

struct RGRayActivityFilter: Sendable {
    let pending: Bool
    let from: Date?
    let to: Date?

    // Called newest first. Stop at any outgoing message, including one sent
    // after the requested interval. Never infer that a question was resolved.
    func candidate(_ recent: [RayTelegramMessage], peer: Int64) -> RayTelegramMessage? {
        var latest: RayTelegramMessage?
        for message in recent {
            guard message.ref.peerID == peer, !message.isOwn, !message.isOutgoing,
                  message.authorID == peer, message.isForwarded == false,
                  RGRayReadContentPolicy.isReadable(message, protection: .open) else { break }
            guard RGRayReadContentPolicy.matchesDate(message.date, from: from, to: to) else { continue }
            if latest == nil { latest = message }
            if message.displayText.contains("?") || message.displayText.contains("？") { return message }
        }
        return latest
    }
}

protocol RGRayActivityReading: RayTelegramReading {
    func activity(chats: [RayTelegramChatRef], filter: RGRayActivityFilter, limit: Int) async -> Result<RGRayUnreadBatch, RayTelegramError>
}

protocol RGRayFolderReading: RayTelegramReading {
    func folderPeers(named name: String) async -> Result<Set<Int64>, RayTelegramError>
}

protocol RGRaySearchChatReading: RayTelegramReading {
    func searchChatInfo(_ chats: [RayTelegramChatRef]) async -> Result<[Int64: RayTelegramChatInfo], RayTelegramError>
}

enum RGRayDigest {
    static let maxChats = 30

    /// One representative message per peer. The schema travels once per page,
    /// leaving room for up to 50 distinct citations within the same wire cap.
    static func brief(_ messages: [RayTelegramMessage], batch: RGRayUnreadBatch, targets: [RayTelegramChatRef],
                      offset: Int, nextOffset: Int?) -> (items: [RayJSONValue], represented: Int, next: Int?, partial: Bool) {
        let groups = Dictionary(grouping: messages, by: { $0.ref.peerID })
        var remaining = RGRayReadLimits.maxToolOutputCharacters - 700
        var rows: [RayJSONValue] = []
        var partial = false
        for (index, chat) in targets.enumerated() {
            guard let group = groups[chat.peerID], let info = batch.chats[chat.peerID],
                  let message = group.first(where: { batch.mentions.contains($0.ref) }) ?? group.first else { continue }
            let link = RGRayReadRefCodec.link(for: message.ref)
            let title = excerpt(info.title, bytes: 32)
            let quota = remaining / (targets.count - index)
            let text = excerpt(message.displayText, bytes: min(320, max(24, quota - link.utf8.count - title.utf8.count - 32)))
            let row = RayJSONValue.array([.string(link), .string(title), .int(Int64(max(0, info.unreadCount))),
                .bool(batch.mentions.contains(message.ref)), .string(text)])
            let size = row.encodedString().utf8.count + 1
            guard size <= remaining else { return (rows, rows.count, offset + index, true) }
            rows.append(row)
            remaining -= size
            if group.count > 1 || text != message.displayText || title != info.title || info.unreadCount > 1 { partial = true }
        }
        return (rows, rows.count, nextOffset, partial)
    }

    static func annotate(_ row: inout [String: RayJSONValue], message: RayTelegramMessage) {
        if let reactions = message.reactionSummary {
            row["reactions"] = .string(excerpt(reactions, bytes: 72))
        }
        if message.isOwn { row["own"] = .bool(true) }
        if message.isForwarded == true { row["forwarded"] = .bool(true) }
        if message.editDate != nil { row["edited"] = .bool(true) }
        if let parent = message.replyTo, parent.accountID == message.ref.accountID,
           parent.peerID == message.ref.peerID, parent.threadID == message.ref.threadID,
           RGRayReadRefCodec.isValid(parent) {
            row["replyTo"] = .string(parent.modelReference)
        }
    }

    // Keep whole characters, even for Cyrillic and emoji. Measure the encoded
    // object too: escaping quotes and line breaks consumes the output budget.
    static func excerpt(_ text: String, bytes: Int) -> String {
        guard bytes >= 3 else { return "" }
        let value = RGRayReadUntrustedText.sanitize(text, maxLength: bytes)
        guard value.utf8.count > bytes else { return value }
        var result = ""
        var left = bytes - 3
        for character in value {
            let size = String(character).utf8.count
            guard size <= left else { break }
            result.append(character)
            left -= size
        }
        return result + "…"
    }

    static func history(_ messages: [RayTelegramMessage], timeZone: TimeZone) -> (items: [RayJSONValue], partial: Bool) {
        var remaining = RGRayReadLimits.maxToolOutputCharacters - 900
        var items: [RayJSONValue] = []
        var partial = false
        for message in messages {
            let author = message.isOwn ? "you" : excerpt(message.authorName ?? "unknown", bytes: 48)
            var row: [String: RayJSONValue] = [
                "link": .string(RGRayReadRefCodec.link(for: message.ref)),
                "author": .string(author),
                "date": .string(RGRayReadDate.format(message.date, timeZone: timeZone))
            ]
            annotate(&row, message: message)
            if message.kind != .text { row["kind"] = .string(message.kind.rawValue) }
            let quota = remaining / (messages.count - items.count)
            let overhead = RayJSONValue.object(row).encodedString().utf8.count + 12
            let text = excerpt(message.displayText, bytes: max(64, min(600, quota - overhead)))
            row["text"] = .string(text)
            let object = RayJSONValue.object(row)
            let size = object.encodedString().utf8.count + 1
            guard size <= remaining else { return (items, true) }
            remaining -= size
            items.append(object)
            if text != message.displayText { partial = true }
        }
        return (items, partial)
    }

    /// Reserve one source per conversation before spending space on follow-ups.
    static func ordered(_ messages: [RayTelegramMessage], mentions: Set<RayTelegramMessageRef>) -> [RayTelegramMessage] {
        var represented = Set<Int64>()
        var first: [RayTelegramMessage] = []
        var extra: [RayTelegramMessage] = []
        let prioritized = messages.filter { mentions.contains($0.ref) } + messages.filter { !mentions.contains($0.ref) }
        for message in prioritized {
            if represented.insert(message.ref.peerID).inserted {
                first.append(message)
            } else {
                extra.append(message)
            }
        }
        return first + extra
    }

    static func format(_ messages: [RayTelegramMessage], batch: RGRayUnreadBatch, targets: [RayTelegramChatRef],
                       offset: Int, nextOffset: Int?, timeZone: TimeZone) -> (items: [RayJSONValue], represented: Int, next: Int?, partial: Bool) {
        let groups = Dictionary(grouping: messages, by: { $0.ref.peerID })
        let first = targets.compactMap { groups[$0.peerID]?.first }
        let firstRefs = Set(first.map(\.ref))
        var remaining = RGRayReadLimits.maxToolOutputCharacters - 700
        var items: [RayJSONValue] = []
        var partial = false
        var represented = 0
        // Pack first excerpts in cursor order. If a chat cannot fit, resume at
        // that exact chat instead of silently stepping past it on the next page.
        let extra = messages.filter { !firstRefs.contains($0.ref) }
        for (index, message) in (first + extra).enumerated() {
            let peer = message.ref.peerID
            let info = batch.chats[peer]
            let isFirst = index < first.count
            let quota = isFirst ? max(220, remaining / max(1, first.count - index)) : remaining
            let text = message.displayText
            var row: [String: RayJSONValue] = [
                "ref": .string(message.ref.modelReference),
                "link": .string(RGRayReadRefCodec.link(for: message.ref)),
                "date": .string(RGRayReadDate.format(message.date, timeZone: timeZone))
            ]
            if let info, isFirst {
                row["chat"] = .string(excerpt(info.title, bytes: 72))
                if info.type == .privateChat { row["personal"] = .bool(true) }
                if info.isPinned { row["pinned"] = .bool(true) }
                row["unreadCount"] = .int(Int64(max(0, info.unreadCount)))
                if info.isArchived { row["archived"] = .bool(true) }
                if info.isMuted { row["muted"] = .bool(true) }
            }
            if let name = message.authorName, name != info?.title {
                row["author"] = .string(excerpt(name, bytes: 48))
            }
            if batch.mentions.contains(message.ref) { row["mention"] = .bool(true) }
            annotate(&row, message: message)
            if message.kind != .text { row["kind"] = .string(message.kind.rawValue) }
            let overhead = RayJSONValue.object(row).encodedString().utf8.count + 12
            let space = max(32, min(480, min(remaining, quota) - overhead))
            let snippet = excerpt(text, bytes: space)
            row["text"] = .string(snippet)
            let object = RayJSONValue.object(row)
            let size = object.encodedString().utf8.count + 1
            guard size <= remaining else {
                if isFirst, let position = targets.firstIndex(where: { $0.peerID == peer }), position > 0 {
                    return (items, represented, offset + position, true)
                }
                partial = true
                continue
            }
            remaining -= size
            if isFirst { represented += 1 }
            if snippet != text { partial = true }
            items.append(object)
        }
        return (items, represented, nextOffset, partial)
    }
}

enum RGRayReadOutput {
    static func encode(_ object: [String: RayJSONValue]) -> String {
        return RayJSONValue.object(object).encodedString()
    }

    static func errorOutput(_ error: RGRayReadToolError, extra: [String: RayJSONValue] = [:]) -> String {
        var object: [String: RayJSONValue] = [
            "ok": .bool(false),
            "error": .string(error.code),
            "message": .string(RGRayReadUntrustedText.sanitize(error.message, maxLength: RGRayReadLimits.maxNoteLength))
        ]
        for (key, value) in extra {
            object[key] = value
        }
        return self.encode(object)
    }

    static func okOutput(_ fields: [String: RayJSONValue]) -> String {
        var object = fields
        object["ok"] = .bool(true)
        return self.encode(object)
    }

    static func sanitizedNote(_ note: String?) -> RayJSONValue {
        guard let note, !note.isEmpty else { return .null }
        return .string(RGRayReadUntrustedText.sanitize(note, maxLength: RGRayReadLimits.maxNoteLength))
    }
}

struct RGRayReadMessageFormatter: Sendable {
    let accountID: RayAccountID
    let timeZone: TimeZone
    let maxTextLength: Int

    init(accountID: RayAccountID, timeZone: TimeZone, maxTextLength: Int = RGRayReadLimits.maxMessageTextLength) {
        self.accountID = accountID
        self.timeZone = timeZone
        self.maxTextLength = maxTextLength
    }

    func messageObject(_ message: RayTelegramMessage) -> [String: RayJSONValue]? {
        guard message.ref.accountID == self.accountID, RGRayReadRefCodec.isValid(message.ref) else {
            return nil
        }
        // Defense in depth: messages that are not readable must never reach model output, even if
        // a reader implementation accidentally returned them.
        guard message.isReadable, !message.isPaid, message.restrictions.isEmpty else {
            return nil
        }
        let rawText = message.displayText
        let text = RGRayReadUntrustedText.sanitize(rawText, maxLength: self.maxTextLength)
        let author: String
        if let name = message.authorName, !name.isEmpty {
            author = RGRayReadUntrustedText.sanitizeAuthor(name)
        } else {
            author = message.isOutgoing ? "you" : "unknown"
        }
        var object: [String: RayJSONValue] = [
            "ref": .string(message.ref.modelReference),
            "link": .string(RGRayReadRefCodec.link(for: message.ref)),
            "author": .string(author),
            "outgoing": .bool(message.isOutgoing),
            "date": .string(RGRayReadDate.format(message.date, timeZone: self.timeZone)),
            "kind": .string(message.kind.rawValue),
            "text": .string(text),
            "isAlbum": .bool(message.isAlbum)
        ]
        if let authorID = message.authorID {
            object["authorId"] = .string(String(authorID))
        }
        if let reactions = message.reactionSummary {
            object["reactions"] = .string(RGRayReadUntrustedText.sanitize(reactions, maxLength: 72))
        }
        if message.isForwarded == true { object["forwarded"] = .bool(true) }
        if let threadID = message.ref.threadID {
            object["threadId"] = .string(String(threadID))
        }
        if let albumID = message.albumID, !albumID.isEmpty {
            object["albumId"] = .string(RGRayReadUntrustedText.sanitize(albumID, maxLength: 120))
        }
        if let replyTo = message.replyTo, RGRayReadRefCodec.isValid(replyTo), replyTo.accountID == self.accountID {
            object["replyTo"] = .string(replyTo.modelReference)
        }
        if message.editDate != nil {
            object["edited"] = .bool(true)
        }
        if message.isUnread {
            object["unread"] = .bool(true)
        }
        return object
    }

    func boundedMessages(_ messages: [RayTelegramMessage], budgetCharacters: Int, contiguous: Bool = false) -> (objects: [RayJSONValue], partial: Bool) {
        var objects: [RayJSONValue] = []
        var used = 0
        var dropped = false
        let budget = max(0, budgetCharacters)
        for message in messages {
            guard let object = self.messageObject(message) else {
                dropped = true
                continue
            }
            let encodedLength = RayJSONValue.object(object).encodedString().utf8.count
            if used + encodedLength + 1 > budget {
                dropped = true
                if contiguous { break }
                continue
            }
            objects.append(.object(object))
            used += encodedLength + 1
        }
        return (objects, dropped)
    }
}

enum RGRayReadChatFormatter {
    static func chatObject(_ info: RayTelegramChatInfo, accountID: RayAccountID) -> [String: RayJSONValue]? {
        guard RGRayReadContentPolicy.isReadableChat(info) else { return nil }
        var object: [String: RayJSONValue] = [
            "peerId": .string(String(info.peerID)),
            "type": .string(info.type.rawValue),
            "title": .string(RGRayReadUntrustedText.sanitizeTitle(info.title)),
            "isForum": .bool(info.isForum),
            "isMuted": .bool(info.isMuted),
            "isArchived": .bool(info.isArchived),
            "isPinned": .bool(info.isPinned),
            "unreadCount": .int(Int64(max(0, info.unreadCount))),
            "canSendMessages": .bool(info.canSendMessages),
            "canReadHistory": .bool(info.canReadHistory),
            "isCurrent": .bool(info.isCurrent),
            "accountId": .string(accountID.rawValue)
        ]
        if let username = info.username, !username.isEmpty {
            object["username"] = .string(RGRayReadUntrustedText.sanitize(username, maxLength: 120))
        }
        if let participants = info.participantsCount {
            object["participantsCount"] = .int(Int64(max(0, participants)))
        }
        if !info.restrictions.isEmpty {
            object["restrictions"] = .array(info.restrictions.prefix(10).map { .string(RGRayReadUntrustedText.sanitize($0, maxLength: 80)) })
        }
        if let reason = info.protection.reason, !reason.isEmpty {
            object["protectionReason"] = .string(RGRayReadUntrustedText.sanitize(reason, maxLength: 120))
        }
        return object
    }

    static func refObject(_ ref: RayTelegramChatRef, threadTitle: String? = nil) -> [String: RayJSONValue] {
        var object: [String: RayJSONValue] = [
            "peerId": .string(String(ref.peerID)),
            "accountId": .string(ref.accountID.rawValue)
        ]
        if let threadID = ref.threadID {
            object["threadId"] = .string(String(threadID))
        }
        if let threadTitle {
            object["threadTitle"] = .string(RGRayReadUntrustedText.sanitizeTitle(threadTitle))
        }
        return object
    }
}

// MARK: - Strict tool arguments

struct RGRayReadArguments {
    private let object: [String: RayJSONValue]

    init?(_ value: RayJSONValue) {
        guard let object = value.objectValue else { return nil }
        self.object = object
    }

    init(object: [String: RayJSONValue]) {
        self.object = object
    }

    func optionalString(_ name: String) throws -> String? {
        guard let value = self.object[name] else { return nil }
        guard case let .string(string) = value else {
            throw RGRayReadToolError.invalidArgument("\(name) must be a string")
        }
        return string
    }

    func requiredString(_ name: String) throws -> String {
        guard let value = try self.optionalString(name) else {
            throw RGRayReadToolError.invalidArgument("missing \(name)")
        }
        return value
    }

    func optionalInt(_ name: String, min minimum: Int, max maximum: Int) throws -> Int? {
        guard let value = self.object[name] else { return nil }
        guard let intValue = value.intValue, let int = Int(exactly: intValue) else {
            throw RGRayReadToolError.invalidArgument("\(name) must be an integer")
        }
        guard int >= minimum, int <= maximum else {
            throw RGRayReadToolError.invalidArgument("\(name) must be between \(minimum) and \(maximum)")
        }
        return int
    }

    func optionalBool(_ name: String) throws -> Bool? {
        guard let value = self.object[name] else { return nil }
        guard case let .bool(bool) = value else {
            throw RGRayReadToolError.invalidArgument("\(name) must be a boolean")
        }
        return bool
    }

    func optionalInt64(_ name: String) throws -> Int64? {
        guard let string = try self.optionalString(name) else { return nil }
        guard let value = RGRayReadDecimal.int64(string) else {
            throw RGRayReadToolError.invalidArgument("\(name) must be a decimal Int64 string")
        }
        return value
    }

    func optionalInt32(_ name: String) throws -> Int32? {
        guard let string = try self.optionalString(name) else { return nil }
        guard let value = RGRayReadDecimal.int32(string) else {
            throw RGRayReadToolError.invalidArgument("\(name) must be a decimal Int32 string")
        }
        return value
    }

    func optionalStringArray(_ name: String) throws -> [String]? {
        guard let value = self.object[name] else { return nil }
        guard case let .array(array) = value else {
            throw RGRayReadToolError.invalidArgument("\(name) must be an array of strings")
        }
        var strings: [String] = []
        for element in array {
            guard case let .string(string) = element else {
                throw RGRayReadToolError.invalidArgument("\(name) must contain only strings")
            }
            strings.append(string)
        }
        return strings
    }
}

// MARK: - Tool-side scope gate

/// Checks the captured policy from the trusted tool context before any reader call, so forbidden
/// requests never reach Postbox or the network.
struct RGRayReadToolGate: Sendable {
    let accountID: RayAccountID
    let policy: RayAccessPolicy
    let snapshot: RayClientContextSnapshot?

    init(context: RayToolExecutionContext) {
        self.accountID = context.accountID
        self.policy = context.accessPolicy
        self.snapshot = context.clientContext
    }

    var currentPeerID: Int64? {
        return self.snapshot?.currentChat?.peerID
    }

    var currentThreadID: Int64? {
        return self.snapshot?.currentThreadID
    }

    func checkTool(_ name: String) -> RGRayReadToolError? {
        guard self.policy.allowsTool(name) else {
            return .denied("tool is not enabled by the access policy")
        }
        guard self.policy.allowContextTransfer else {
            return .denied("transfer of Telegram context to the provider is not allowed")
        }
        if let snapshot = self.snapshot, snapshot.accountID != self.accountID {
            return .denied("client context belongs to another account")
        }
        return nil
    }

    func cappedHistoryLimit(_ requested: Int) -> Int {
        return min(requested, max(1, self.policy.maxHistoryLimit))
    }

    func isCurrent(peerID: Int64) -> Bool {
        return self.currentPeerID == peerID
    }

    func allowsChat(peerID: Int64) -> Bool {
        if let snapshot = self.snapshot, snapshot.accountID != self.accountID {
            return false
        }
        return self.policy.allowsChat(peerID: peerID, isCurrent: self.isCurrent(peerID: peerID))
    }

    func checkChat(peerID: Int64, threadID: Int64?) -> RGRayReadToolError? {
        guard self.allowsChat(peerID: peerID) else {
            return .denied("chat is outside the allowed scope")
        }
        if let threadID, let currentPeer = self.currentPeerID, currentPeer == peerID, let currentThread = self.currentThreadID, threadID != currentThread {
            return .denied("topic is outside the current scope")
        }
        return nil
    }

    func resolvePeerID(_ raw: String?) throws -> Int64 {
        if let raw {
            guard let peerID = RGRayReadDecimal.int64(raw), peerID != 0 else {
                throw RGRayReadToolError.invalidArgument("peer_id must be a decimal Int64 string")
            }
            return peerID
        }
        guard let current = self.currentPeerID else {
            throw RGRayReadToolError.unavailable("there is no current chat")
        }
        return current
    }

    func resolveThreadID(_ raw: String?, peerID: Int64) throws -> Int64? {
        let requested: Int64?
        if let raw {
            guard let parsed = RGRayReadDecimal.int64(raw), parsed > 0 else {
                throw RGRayReadToolError.invalidArgument("thread_id must be a positive decimal Int64 string")
            }
            requested = parsed
        } else {
            requested = nil
        }
        if let requested, let currentPeer = self.currentPeerID, currentPeer == peerID, let currentThread = self.currentThreadID, requested != currentThread {
            throw RGRayReadToolError.denied("topic is outside the current scope")
        }
        if let requested {
            return requested
        }
        if self.isCurrent(peerID: peerID) {
            return self.currentThreadID
        }
        return nil
    }

    func chatRef(peerID: Int64, threadID: Int64?) -> RayTelegramChatRef {
        return RayTelegramChatRef(accountID: self.accountID, peerID: peerID, threadID: threadID)
    }

    func checkSearch(peerID: Int64?, includeOtherChats: Bool) -> RGRayReadToolError? {
        if let snapshot = self.snapshot, snapshot.accountID != self.accountID {
            return .denied("client context belongs to another account")
        }
        if let peerID {
            guard self.allowsChat(peerID: peerID) else {
                return .denied("chat is outside the allowed scope")
            }
            if !self.isCurrent(peerID: peerID), !self.policy.allowSearchOutsideCurrentChat {
                return .denied("search outside the current chat is not allowed")
            }
        }
        if includeOtherChats {
            guard self.policy.allowSearchOutsideCurrentChat else {
                return .denied("search outside the current chat is not allowed")
            }
            guard !self.policy.allowedPeerIDs.isEmpty else {
                return .denied("no other chats are allowed")
            }
        }
        return nil
    }

    func checkDiscovery() -> RGRayReadToolError? {
        if let snapshot = self.snapshot, snapshot.accountID != self.accountID {
            return .denied("client context belongs to another account")
        }
        guard self.policy.allowSearchOutsideCurrentChat else {
            return .denied("search outside the current chat is not allowed")
        }
        guard !self.policy.allowedPeerIDs.isEmpty else {
            return .denied("no other chats are allowed")
        }
        return nil
    }
}
