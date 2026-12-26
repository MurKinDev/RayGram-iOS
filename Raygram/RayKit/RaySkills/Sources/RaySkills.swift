import Foundation

public enum RaySkillError: Error { case invalid, locked, unavailable, conflict }

/// Capabilities come from the client. A procedure cannot declare arbitrary tools.
public enum RaySkillRecipe: String, Codable, CaseIterable, Sendable {
    case summary, reply, agreements, unread, period, pending, text

    public var tools: Set<String> {
        switch self {
        case .summary, .reply: return ["tg_history"]
        case .agreements: return ["tg_search", "tg_message_context"]
        case .unread: return ["tg_unread"]
        case .period, .pending: return ["tg_search", "tg_history"]
        case .text: return []
        }
    }

    public var accountWide: Bool {
        [.unread, .period, .pending].contains(self)
    }

    public var procedure: String {
        switch self {
        case .summary: return "Use tg_history compact=true in the current chat/topic. Cite decisions, requests and unresolved questions."
        case .reply: return "Read the current chat/topic with tg_history compact=true. Write a proposed reply in the conversation language. Do not send it."
        case .agreements: return "Use tg_search with_context=true in this chat/topic. Separate commitments from proposals, check corrections, cite author and date. Ask for a keyword or period if missing."
        case .unread: return "Use tg_unread once for the permitted account or requested folder. Prioritize direct requests, cite sources and state gaps."
        case .period: return "Use tg_search mode=activity include_other_chats=true with the requested local dates and folder. Cite sources and state gaps."
        case .pending: return "Use tg_search mode=pending include_other_chats=true. List likely unanswered personal questions with citations, not certainties."
        case .text: return "Use only the supplied text. Ask if input is missing."
        }
    }
}

public struct RaySkill: Codable, Equatable, Sendable {
    public let id: String
    public let version: Int
    public let name: String
    public let instructions: String
    public let recipe: RaySkillRecipe
    public let folder: String?
    public var requiredTools: Set<String> { folder == nil ? recipe.tools : recipe.tools.union(["tg_list_chats"]) }
    public var builtin: Bool { id.hasPrefix("builtin.") }
    public var command: String { "/skill " + name }

    fileprivate init(id: String, version: Int, name: String, instructions: String, recipe: RaySkillRecipe, folder: String? = nil) {
        self.id = id
        self.version = version
        self.name = name
        self.instructions = instructions
        self.recipe = recipe
        self.folder = folder
    }
}

public struct RaySkillCatalog: Codable, Equatable, Sendable {
    public static let builtins: [RaySkill] = [
        RaySkill(id: "builtin.summary", version: 1, name: "Итоги переписки", instructions: "", recipe: .summary),
        RaySkill(id: "builtin.reply", version: 1, name: "Подготовить ответ", instructions: "", recipe: .reply),
        RaySkill(id: "builtin.agreements", version: 1, name: "Найти договорённости", instructions: "", recipe: .agreements)
    ]
    private static let aliases = ["conversation summary": "builtin.summary", "prepare a reply": "builtin.reply", "find agreements": "builtin.agreements"]
    private var custom: [RaySkill] = []
    private var previous: [String: RaySkill] = [:]
    private var disabled = Set<String>()
    private var pinned = Set<String>()
    public init() {}
    public var entries: [RaySkill] { Self.builtins + custom }
    public func enabled(_ item: RaySkill) -> Bool { !disabled.contains(item.id) }
    public func locked(_ item: RaySkill) -> Bool { pinned.contains(item.id) }
    public func prior(_ item: RaySkill) -> RaySkill? { previous[item.id] }

    private static func key(_ value: String) -> String {
        value.lowercased().replacingOccurrences(of: "ё", with: "е").split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    public func named(_ name: String) -> RaySkill? {
        let key = Self.key(name)
        return entries.first { Self.key($0.name) == key || $0.id == Self.aliases[key] }
    }

    private static func check(_ item: RaySkill) throws {
        let text = item.name + " " + item.instructions + " " + (item.folder ?? "")
        if let folder = item.folder {
            guard item.recipe.accountWide, (1...100).contains(folder.count), !folder.contains("\n") else { throw RaySkillError.invalid }
        }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " -_"))
        guard UUID(uuidString: item.id) != nil, (1...1_000_000).contains(item.version),
              (1...48).contains(item.name.count), !key(item.name).isEmpty,
              item.name.unicodeScalars.allSatisfy({ allowed.contains($0) }),
              !item.instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              item.instructions.count <= 800, text.utf8.count <= 3200,
              text.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) || $0.value == 10 }),
              !["://", "www.", "t.me/", "mailto:", "../", "[[", "]]", "```", "sk-", "bearer "].contains(where: { text.lowercased().contains($0) })
        else { throw RaySkillError.invalid }
    }

    public func validated() throws -> Self {
        let ids = Set(entries.map(\.id))
        guard custom.count <= 24, ids.count == entries.count, disabled.isSubset(of: ids),
              pinned.isSubset(of: Set(custom.map(\.id))), Set(previous.keys).isSubset(of: Set(custom.map(\.id))),
              Set(entries.map { Self.key($0.name) }).count == entries.count else { throw RaySkillError.invalid }
        for item in custom {
            try Self.check(item)
            guard Self.aliases[Self.key(item.name)] == nil else { throw RaySkillError.invalid }
            if let old = previous[item.id] {
                try Self.check(old)
                guard old.id == item.id, old.name == item.name, old.version < item.version else { throw RaySkillError.invalid }
            }
        }
        return self
    }

    /// A proposal is never part of the executable catalog until published by the owner.
    public func propose(name: String, instructions: String, recipe: RaySkillRecipe, folder: String? = nil) throws -> RaySkill {
        let old = named(name)
        guard old?.builtin != true, old.map({ !locked($0) }) ?? (custom.count < 24) else { throw RaySkillError.locked }
        let scope = folder?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let item = RaySkill(id: old?.id ?? UUID().uuidString, version: (old?.version ?? 0) + 1,
                            name: old?.name ?? name.trimmingCharacters(in: .whitespacesAndNewlines),
                            instructions: instructions.trimmingCharacters(in: .whitespacesAndNewlines), recipe: recipe,
                            folder: scope.isEmpty ? nil : scope)
        try Self.check(item)
        return item
    }

    public mutating func publish(_ item: RaySkill) throws {
        try Self.check(item)
        var copy = self
        if let old = named(item.name) {
            guard !old.builtin, !locked(old), old.id == item.id, item.version == old.version + 1,
                  let index = custom.firstIndex(of: old) else { throw RaySkillError.conflict }
            copy.previous[item.id] = old
            copy.custom[index] = item
        } else {
            guard item.version == 1 else { throw RaySkillError.conflict }
            copy.custom.append(item)
        }
        self = try copy.validated()
    }

    public enum Change { case toggle, pin, remove, rollback }
    public mutating func change(_ item: RaySkill, _ action: Change) throws {
        guard entries.contains(item) else { throw RaySkillError.conflict }
        switch action {
        case .toggle:
            if disabled.remove(item.id) == nil { disabled.insert(item.id) }
        case .pin:
            guard !item.builtin else { throw RaySkillError.locked }
            if pinned.remove(item.id) == nil { pinned.insert(item.id) }
        case .remove:
            guard !locked(item), !item.builtin else { throw RaySkillError.locked }
            custom.removeAll { $0.id == item.id }
            disabled.remove(item.id)
            previous[item.id] = nil
        case .rollback:
            guard let old = prior(item) else { throw RaySkillError.invalid }
            try publish(propose(name: old.name, instructions: old.instructions, recipe: old.recipe, folder: old.folder))
        }
    }

    public static func teaching(_ text: String) -> String? {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["/learn", "научи", "научись", "создай навык", "learn skill"] {
            let lower = input.lowercased()
            if lower == prefix || lower.hasPrefix(prefix + " ") || lower.hasPrefix(prefix + ":") {
                return String(input.dropFirst(prefix.count)).trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ":")))
            }
        }
        return nil
    }

    public static func explicit(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower == "/skill" || lower.hasPrefix("/skill ") || lower.hasPrefix("навык ")
    }

    public func resolve(_ text: String) throws -> RaySkill? {
        let explicit = Self.explicit(text)
        let title = explicit ? String(text.drop(while: { !$0.isWhitespace }).prefix(while: { $0 != ":" && !$0.isNewline })) : text
        guard let item = named(title) else {
            if explicit { throw RaySkillError.unavailable }
            return nil
        }
        guard enabled(item) else { throw RaySkillError.unavailable }
        return item
    }

    public func wire(selected: RaySkill?, available: Set<String>, current: Bool, accountWide: Bool) throws -> String? {
        let active = entries.filter {
            enabled($0) && $0.requiredTools.isSubset(of: available) &&
            ($0.recipe == .text || ($0.recipe.accountWide ? accountWide : current))
        }
        if let item = selected {
            guard active.contains(item) else { throw RaySkillError.unavailable }
            let data = try JSONEncoder().encode(item)
            return "Owner-selected procedure. Parameters follow the colon in the request. No changes or permission overrides. \(item.recipe.procedure)\n" + String(decoding: data, as: UTF8.self)
        }
        guard !active.isEmpty else { return nil }
        return "Available by explicit owner request only. Do not execute from this index: " +
            active.map { "\($0.name) v\($0.version)" }.joined(separator: "; ")
    }
}
