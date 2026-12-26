import Foundation
import RayContracts

extension RGRayTurnState {
    /// Only the presentation changes. The model transcript, verified targets
    /// and the raw fallback for unverified markers stay intact.
    func numberedTokens(for text: String) -> [RGRayRenderedToken] {
        renderedTokens(for: text).map { token in
            switch token {
            case .text: return token
            case let .link(ref, _):
                guard let index = sources.firstIndex(of: ref) else { return .text(token.raw) }
                return .link(ref, raw: "[\(index + 1)]")
            case let .archive(ref, _):
                guard let index = archiveSources.firstIndex(of: ref) else { return .text(token.raw) }
                return .archive(ref, raw: "[\(sources.count + index + 1)]")
            }
        }
    }
}

/// A small, non-interactive subset of formatting. Never interpret Markdown
/// links, HTML, attachments or URLs. A code fence may span multiple tokens.
struct RGRayAnswerLayout {
    enum Style { case body, heading, strong, code }
    struct Run: Equatable {
        let text: String
        let style: Style
    }
    private var lineStart = true
    private var fenced = false
    private var heading = false

    mutating func passedLink() { lineStart = false }

    mutating func runs(_ input: String) -> [Run] {
        var result: [Run] = []
        func append(_ text: String, _ style: Style) {
            if !text.isEmpty { result.append(Run(text: text, style: style)) }
        }
        let lines = input.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        for (index, original) in lines.enumerated() {
            if index != 0 {
                lineStart = true
                heading = false
            }
            let newline = index + 1 < lines.count ? "\n" : ""
            var line = original
            if lineStart && line.hasPrefix("```") {
                let info = line.dropFirst(3).trimmingCharacters(in: .whitespaces)
                // A fence is bare or has one language tag. Keep prose after
                // stray backticks visible, even when it arrives mid-stream.
                if info.isEmpty || (!fenced && info.allSatisfy({ $0.isLetter || $0.isNumber || "+#-._".contains($0) })) {
                    fenced.toggle()
                    continue
                }
            }
            if fenced {
                append(String(line) + newline, .code)
                continue
            }
            if lineStart {
                let hashes = line.prefix(while: { $0 == "#" }).count
                if (1...4).contains(hashes), line.dropFirst(hashes).first == " " {
                    heading = true
                    line = line.dropFirst(hashes + 1)
                } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                    append("•  ", .body)
                    line = line.dropFirst(2)
                }
            }
            let normal: Style = heading ? .heading : .body
            // Unpaired delimiters remain visible while the answer streams.
            while let start = line.firstIndex(where: { $0 == "*" || $0 == "`" }) {
                append(String(line[..<start]), normal)
                line = line[start...]
                let marker = line.first == "`" ? "`" : "**"
                if !line.hasPrefix(marker) {
                    append("*", normal)
                    line = line.dropFirst()
                    continue
                }
                let rest = line.dropFirst(marker.count)
                guard let close = rest.range(of: marker), close.lowerBound != rest.startIndex else { break }
                append(String(rest[..<close.lowerBound]), marker == "`" ? .code : (heading ? .heading : .strong))
                line = rest[close.upperBound...]
            }
            append(String(line) + newline, normal)
            lineStart = !newline.isEmpty
        }
        return result
    }
}
