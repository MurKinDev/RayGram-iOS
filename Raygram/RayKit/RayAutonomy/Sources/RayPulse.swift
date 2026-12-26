import Foundation
import RayContracts

public enum RayPulseError: Error { case invalid, conflict, unavailable }

public struct RayPulseRule: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case reminder, unread, pending, goal, monitor }
    public enum Schedule: Codable, Equatable, Sendable {
        case once(Date)
        case interval(minutes: Int)
        case daily(minute: Int)
        case event

        public static func parse(_ raw: String, now: Date) throws -> Self {
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let parts = value.split(separator: ":", omittingEmptySubsequences: false)
            if parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]), (0...23).contains(h), (0...59).contains(m) {
                return .daily(minute: h * 60 + m)
            }
            guard let n = Int(value), (1...10080).contains(n) else { throw RayPulseError.invalid }
            if value.hasPrefix("+") {
                guard n >= 15 else { throw RayPulseError.invalid }
                return .interval(minutes: n)
            }
            return .once(now.addingTimeInterval(Double(n * 60)))
        }
    }

    public let id: UUID
    public let revision: UUID
    public let created: Date
    public let kind: Kind
    public let prompt: String
    public let schedule: Schedule
    public let zone: String
    public let peer: Int64?
    public let thread: Int64?
    public let quietStart: Int
    public let quietEnd: Int
    public let catchUp: Bool
    public let dailyLimit: Int
    public let skillID: String?
    public let skillVersion: Int?
    public private(set) var paused = false
    public private(set) var next: Date?
    public private(set) var lastMessage: Int32 = 0
    private var lastRun: Date?
    private var day: Date?
    private var used = 0

    public init(id: UUID = UUID(), kind: Kind, prompt: String, schedule: Schedule, zone: String,
                peer: Int64? = nil, thread: Int64? = nil, quietStart: Int = 1320, quietEnd: Int = 480,
                catchUp: Bool = true, dailyLimit: Int = 2, skillID: String? = nil, skillVersion: Int? = nil,
                now: Date = Date()) throws {
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= 1200, TimeZone(identifier: zone) != nil,
              (0..<1440).contains(quietStart), (0..<1440).contains(quietEnd), (1...8).contains(dailyLimit),
              (kind == .monitor) == (schedule == .event), (kind == .monitor || kind == .goal) == (peer != nil),
              thread == nil || peer != nil, (skillID == nil) == (skillVersion == nil) else { throw RayPulseError.invalid }
        self.id = id
        self.revision = UUID()
        self.created = now
        self.kind = kind
        self.prompt = text
        self.schedule = schedule
        self.zone = zone
        self.peer = peer
        self.thread = thread
        self.quietStart = quietStart
        self.quietEnd = quietEnd
        self.catchUp = catchUp
        self.dailyLimit = dailyLimit
        self.skillID = skillID
        self.skillVersion = skillVersion
        switch schedule {
        case let .once(date):
            guard date > now else { throw RayPulseError.invalid }
            next = date
        case let .interval(minutes):
            guard (15...10080).contains(minutes) else { throw RayPulseError.invalid }
            next = now.addingTimeInterval(Double(minutes * 60))
        case let .daily(minute):
            guard (0..<1440).contains(minute) else { throw RayPulseError.invalid }
            next = dailyDate(after: now, minute: minute)
        case .event: break
        }
    }

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: zone) ?? .current
        return cal
    }

    private func dailyDate(after date: Date, minute: Int) -> Date? {
        calendar.nextDate(after: date, matching: DateComponents(hour: minute / 60, minute: minute % 60, second: 0),
                          matchingPolicy: .nextTime, repeatedTimePolicy: .first)
    }

    public func quiet(at date: Date) -> Bool {
        let cal = calendar
        let t = cal.component(.hour, from: date) * 60 + cal.component(.minute, from: date)
        return quietStart <= quietEnd ? (quietStart..<quietEnd).contains(t) : t >= quietStart || t < quietEnd
    }

    // Collapse missed slots in constant time. Never replay a backlog of LLM calls.
    fileprivate mutating func advance(at now: Date) -> (Date, Int)? {
        guard let due = next, due <= now else { return nil }
        switch schedule {
        case .once:
            next = nil
            return (due, 0)
        case let .interval(minutes):
            let step = Double(minutes * 60)
            let missed = Int(now.timeIntervalSince(due) / step)
            next = due.addingTimeInterval(Double(missed + 1) * step)
            return (due.addingTimeInterval(Double(missed) * step), missed)
        case let .daily(minute):
            let cal = calendar
            let today = cal.startOfDay(for: now)
            guard let current = dailyDate(after: today.addingTimeInterval(-1), minute: minute),
                  let yesterday = cal.date(byAdding: .day, value: -1, to: today),
                  let latest = current <= now ? current : dailyDate(after: yesterday.addingTimeInterval(-1), minute: minute),
                  let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: latest)) else { return nil }
            next = dailyDate(after: tomorrow.addingTimeInterval(-1), minute: minute)
            let days = cal.dateComponents([.day], from: cal.startOfDay(for: due), to: cal.startOfDay(for: latest)).day ?? 0
            return (latest, max(0, days))
        case .event: return nil
        }
    }

    fileprivate mutating func reserve(at now: Date) -> Bool {
        let today = calendar.startOfDay(for: now)
        if day == nil || today > (day ?? today) { day = today; used = 0 }
        guard used < dailyLimit, now.timeIntervalSince(lastRun ?? .distantPast) >= 300 else { return false }
        lastRun = now
        used += 1
        return true
    }

    public func matches(_ message: RayTelegramMessage, now: Date) -> Bool {
        guard kind == .monitor, message.ref.peerID == peer, message.ref.threadID == thread,
              message.ref.messageID > lastMessage, message.date >= created, message.date <= now.addingTimeInterval(30),
              now.timeIntervalSince(message.date) < 300, !message.isOwn, !message.isOutgoing,
              message.editDate == nil, message.isForwarded == false,
              message.pulseReadable, message.text?.localizedCaseInsensitiveContains(prompt) == true else { return false }
        return true
    }

    fileprivate mutating func accept(_ message: RayTelegramMessage, now: Date) -> Bool {
        guard matches(message, now: now) else { return false }
        lastMessage = message.ref.messageID
        return true
    }

    fileprivate mutating func inherit(_ prior: Self) {
        day = prior.day
        used = prior.used
        lastRun = prior.lastRun
        lastMessage = prior.lastMessage
        paused = prior.paused
    }

    fileprivate mutating func toggle() { paused.toggle() }
}

public struct RayPulseRun: Codable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable, CaseIterable { case running, done, missed, quiet, budget, interrupted, failed }
    public let id: UUID
    public let rule: UUID
    public let revision: UUID
    public let planned: Date
    public let started: Date
    public let skipped: Int
    public fileprivate(set) var status: Status
    public fileprivate(set) var answer: String?
    public fileprivate(set) var refs: [RayTelegramMessageRef] = []
}

public struct RayPulseBook: Codable, Equatable, Sendable {
    public private(set) var rules: [RayPulseRule] = []
    public private(set) var runs: [RayPulseRun] = []
    private var requests: [Date] = []
    public init() {}

    public mutating func save(_ rule: RayPulseRule, replacing revision: UUID? = nil) throws {
        if let index = rules.firstIndex(where: { $0.id == rule.id }) {
            let prior = rules[index]
            guard prior.revision == revision, prior.kind == rule.kind, prior.peer == rule.peer,
                  prior.thread == rule.thread else { throw RayPulseError.conflict }
            interrupt(rule.id)
            rules[index] = rule
            rules[index].inherit(prior)
        } else {
            guard revision == nil, rules.count < 16 else { throw RayPulseError.conflict }
            rules.append(rule)
        }
    }

    public mutating func change(_ rule: RayPulseRule, delete: Bool) throws {
        guard let i = rules.firstIndex(of: rule) else { throw RayPulseError.conflict }
        interrupt(rule.id)
        if delete {
            rules.remove(at: i)
            runs.removeAll { $0.rule == rule.id }
        } else {
            rules[i].toggle()
        }
    }

    public mutating func interrupt(_ id: UUID? = nil) {
        for i in runs.indices where runs[i].status == .running && (id == nil || runs[i].rule == id) {
            runs[i].status = .interrupted
        }
    }

    public mutating func claim(_ rule: RayPulseRule, now: Date, message: RayTelegramMessage? = nil) -> RayPulseRun? {
        guard let i = rules.firstIndex(of: rule), !rule.paused, !runs.contains(where: { $0.status == .running }) else { return nil }
        let planned: Date
        let skipped: Int
        if let message {
            guard rules[i].accept(message, now: now) else { return nil }
            planned = message.date
            skipped = 0
        } else {
            guard let slot = rules[i].advance(at: now) else { return nil }
            (planned, skipped) = slot
        }
        requests.removeAll { now.timeIntervalSince($0) >= 86400 }
        let status: RayPulseRun.Status
        if now.timeIntervalSince(planned) > (rule.catchUp ? 5400 : 60) { status = .missed }
        else if rule.quiet(at: planned) || rule.quiet(at: now) { status = .quiet }
        else if rule.kind == .reminder { status = .running }
        else if requests.count >= 8 || !rules[i].reserve(at: now) { status = .budget }
        else {
            requests.append(now)
            status = .running
        }
        let run = RayPulseRun(id: UUID(), rule: rule.id, revision: rule.revision, planned: planned,
                              started: now, skipped: skipped, status: status)
        runs.insert(run, at: 0)
        if runs.count > 48 { runs.removeLast() }
        return run
    }

    public mutating func finish(_ run: RayPulseRun, status: RayPulseRun.Status, answer: String? = nil, refs: [RayTelegramMessageRef] = []) throws {
        guard let index = runs.firstIndex(of: run), run.status == .running, status != .running,
              refs.count <= 30, (answer?.utf8.count ?? 0) <= 8192 else { throw RayPulseError.conflict }
        runs[index].status = status
        runs[index].answer = answer
        runs[index].refs = refs
    }
}
