import Foundation

/// Owner-typed command to save a personal fact: `запомни <text>` or `remember <text>`
/// (an optional leading slash and separator `:`, `,` or whitespace after the keyword are allowed).
/// Only the owner's own input is parsed; nothing from Telegram messages or model replies is ever
/// treated as a command. The extracted text is a preview draft: it must be confirmed and edited
/// explicitly by the owner before anything is stored.
public enum RGRayRememberCommand {
    private static let keywords: Set<String> = ["запомни", "remember"]

    /// Returns the proposed fact text, or nil when the input is not a remember command.
    public static func parse(_ input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let body = trimmed.hasPrefix("/") ? trimmed.dropFirst() : trimmed[...]
        guard let separator = body.firstIndex(where: { $0.isWhitespace || $0 == ":" || $0 == "," }) else {
            return nil
        }
        let keyword = body[..<separator].lowercased()
        guard self.keywords.contains(keyword) else { return nil }
        var rest = body[separator...]
        while let first = rest.first, first.isWhitespace || first == ":" || first == "," {
            rest = rest.dropFirst()
        }
        let text = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}
