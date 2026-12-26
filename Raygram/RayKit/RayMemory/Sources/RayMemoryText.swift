import Foundation
import RayContracts

public enum RayMemoryText {
    // Same lexical lists as Ray/packages/storage/src/repositories/fts-query.ts.
    private static let stop: Set<String> = ["a", "an", "the", "and", "or", "but", "if", "in", "on", "at", "to", "for", "with", "by", "from", "up", "about", "into", "over", "after", "is", "are", "was", "were", "be", "been", "being", "have", "has", "had", "do", "does", "did", "will", "would", "shall", "should", "may", "might", "must", "can", "could", "what", "which", "who", "whom", "this", "that", "these", "those", "there", "here", "when", "where", "why", "how", "all", "any", "both", "each", "few", "more", "most", "other", "some", "such", "no", "nor", "not", "only", "own", "same", "so", "than", "too", "very", "just", "и", "в", "во", "не", "что", "он", "на", "я", "с", "со", "как", "а", "то", "все", "она", "так", "его", "но", "да", "ты", "к", "у", "же", "вы", "за", "бы", "по", "только", "ее", "мне", "было", "вот", "от", "меня", "еще", "нет", "о", "из", "ему", "теперь", "когда", "даже", "ну", "вдруг", "ли", "если", "уже", "или", "ни", "быть", "был", "него", "до", "вас", "нибудь", "опять", "уж", "вам", "ведь", "там", "потом", "себя", "ничего", "ей", "может", "они", "тут", "где", "есть", "надо", "ней", "для", "мы", "тебя", "их", "чем", "была", "сам", "чтоб", "без", "будто", "чего", "раз", "тоже", "себе", "под", "будет", "ж", "тогда", "кто", "этот", "того", "потому", "этого", "какой", "какая", "какие", "какое", "каком", "каких", "какую", "совсем", "ним", "здесь", "этом", "один", "почти", "мой", "моего", "моем", "тем", "чтобы", "нее", "сейчас", "были", "куда", "зачем", "всех", "никогда", "можно", "при", "наконец", "два", "об", "другой", "хоть", "после", "над", "больше", "тот", "через", "эти", "нас", "про", "всего", "них", "много", "разве", "три", "эту", "моя", "хорошо", "свою", "этой", "перед", "иногда", "лучше", "чуть", "том", "нельзя", "такой", "им", "более", "всегда", "конечно", "всю", "между", "это"]
    private static let endings = ["ами", "ями", "ого", "его", "ому", "ему", "ими", "ыми", "ать", "ять", "ить", "еть", "уть", "ает", "яет", "ует", "ала", "али", "ила", "или", "ела", "ели", "иях", "иям", "ией", "ием", "ой", "ей", "ёй", "ом", "ем", "ём", "ах", "ях", "ам", "ям", "ов", "ев", "ёв", "ых", "их", "ую", "юю", "ая", "яя", "ое", "ее", "ие", "ые", "ый", "ий", "ть", "ся", "сь", "ёт", "ет", "ит", "ут", "ют", "ат", "ят", "ал", "ил", "ел", "ол", "ул", "ии", "ию", "ия", "ье", "ьё", "ья", "ью", "а", "я", "у", "ю", "е", "ё", "ы", "и", "о", "ь", "й"]

    private static func words(_ input: String) -> [String] {
        let lower = input.precomposedStringWithCanonicalMapping.lowercased().replacingOccurrences(of: "ё", with: "е")
        return lower.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// Keep negation, inflections and punctuation for duplicate detection.
    public static func canonical(_ input: String) -> String {
        input.precomposedStringWithCanonicalMapping.lowercased().replacingOccurrences(of: "ё", with: "е")
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    public static func tokens(_ text: String) -> [String] {
        self.words(String(text.prefix(16_384))).compactMap { word -> String? in
            guard word.count >= 2, !self.stop.contains(word) else { return nil }
            let bounded = String(word.prefix(64))
            if bounded.unicodeScalars.allSatisfy({ (0x430 ... 0x44f).contains(Int($0.value)) }) {
                for suffix in self.endings where bounded.hasSuffix(suffix) && bounded.count >= suffix.count + 3 {
                    return String(bounded.dropLast(suffix.count))
                }
            }
            return bounded
        }
    }

    public static func match(_ text: String) -> String? {
        var seen = Set<String>()
        let terms = self.tokens(text).filter { seen.insert($0).inserted }.prefix(16)
        guard !terms.isEmpty else { return nil }
        return terms.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }.joined(separator: " OR ")
    }

    public static func validated(_ text: String, tags: [String]) throws -> (String, [String]) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let clean = tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !trimmed.isEmpty, trimmed.count <= 500, trimmed.utf8.count <= 4096,
              !trimmed.utf8.contains(0), clean.count <= 8,
              clean.allSatisfy({ !$0.isEmpty && $0.count <= 32 && $0.utf8.count <= 256 && !$0.utf8.contains(0) }) else {
            throw RayMemoryError.invalidText
        }
        return (trimmed, clean)
    }
}

/// A read-only adapter for a single authorized domain. The UI uses throwing CRUD directly.
public struct RayBoundMemory: RayMemoryProviding {
    private let store: any RayOwnerMemoryStore
    private let access: RayMemoryAccess

    private let onFailure: @Sendable () -> Void

    public init(store: any RayOwnerMemoryStore, access: RayMemoryAccess, onFailure: @escaping @Sendable () -> Void = {}) {
        self.onFailure = onFailure
        self.store = store
        self.access = access
    }

    public func digest(audience: RayAudience) async -> RayMemoryDigest { .empty }

    public func relevant(query: String, audience: RayAudience, limit: Int) async -> [RayMemoryItem] {
        guard audience == .ownerPrivate, self.access.enabled, self.access.model != nil, !Task.isCancelled else { return [] }
        do {
            let rows = try await self.store.searchFacts(query, access: self.access, limit: min(limit, 3))
            return Task.isCancelled ? [] : rows.map(\.item)
        } catch {
            if !Task.isCancelled { self.onFailure() }
            return []
        }
    }
}
