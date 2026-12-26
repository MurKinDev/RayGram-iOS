import Foundation

enum RGRaySourceCommand: String {
    case analyze = "/analyze"
    case media = "/media"
    case image = "/image"
    case audio = "/audio"

    var sharesFile: Bool { self == .image || self == .audio }

    static func parse(_ text: String) -> Self? {
        guard let first = text.split(whereSeparator: { $0.isWhitespace }).first else { return nil }
        return Self(rawValue: first.lowercased())
    }

    func arguments(_ text: String) -> String {
        String(text.dropFirst(rawValue.count)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Optional `pages=1,3,7` and `start=10` before the owner's question.
    func options(_ text: String) -> (pages: [Int], start: Int)? {
        let token = arguments(text).prefix(while: { !$0.isWhitespace })
        if token.hasPrefix("pages=") {
            let parts = token.dropFirst(6).split(separator: ",", omittingEmptySubsequences: false)
            let pages = parts.compactMap { Int($0) }
            guard self == .media, (1...6).contains(parts.count), parts.count == pages.count,
                  Set(pages).count == pages.count, pages.allSatisfy({ (1...500).contains($0) }) else { return nil }
            return (pages, 0)
        }
        if token.hasPrefix("start=") {
            guard self == .audio, let start = Int(token.dropFirst(6)), (0...150).contains(start) else { return nil }
            return ([], start)
        }
        return ([], 0)
    }
}
