import Foundation
import RayContracts
import RayPeople

/// Only an explicit addressing pattern triggers the picker. It never grants permission to send.
enum RGRayRecipientCommand {
    static func agreementAuthor(_ text: String) -> RayAgreementAuthor? {
        let query = RayPersonResolver.normalize(text).trimmingCharacters(in: CharacterSet(charactersIn: "?.! "))
        switch query {
        case "что я обещал", "что я обещала", "что я ему обещал", "что я ей обещал",
             "мои обещания", "what did i promise", "my promises":
            return .owner
        case "что мне обещали", "что он обещал", "что она обещала", "что он мне обещал",
             "что она мне обещала", "обещания собеседника", "what did they promise", "their promises":
            return .other
        default:
            return nil
        }
    }

    static func recipient(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["напиши ", "отправь сообщение ", "message ", "send to ", "найди в чате с ", "search chat with "] where trimmed.lowercased().hasPrefix(prefix) {
            let rest = trimmed.dropFirst(prefix.count)
            let end = rest.firstIndex(where: { $0 == ":" || $0.isNewline }) ?? rest.endIndex
            let name = rest[..<end].trimmingCharacters(in: .whitespacesAndNewlines)
            if prefix == "найди в чате с " || prefix == "search chat with " {
                guard end != rest.endIndex, !rest[rest.index(after: end)...].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            }
            guard !name.isEmpty, name.count <= 80,
                  end != rest.endIndex || !name.contains(where: { $0.isWhitespace }) else { return nil }
            return name
        }
        return nil
    }
}
