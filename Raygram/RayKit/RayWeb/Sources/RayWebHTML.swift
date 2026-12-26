import Foundation

enum RayWebText {
    static func decode(data: Data, contentType: String?) -> String {
        let name = self.charset(fromContentType: contentType) ?? self.charset(fromMeta: data) ?? "utf-8"
        if let encoding = self.encoding(named: name), let value = String(data: data, encoding: encoding) {
            return value
        }
        if let value = String(data: data, encoding: .utf8) {
            return value
        }
        return String(data: data, encoding: .isoLatin1) ?? ""
    }

    private static func charset(fromContentType value: String?) -> String? {
        guard let value else { return nil }
        let pattern = "charset\\s*=\\s*[\"']?([A-Za-z0-9._-]+)"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(value.startIndex..., in: value)
        guard let match = regex.firstMatch(in: value, options: [], range: range),
              let tokenRange = Range(match.range(at: 1), in: value) else {
            return nil
        }
        return String(value[tokenRange])
    }

    private static func charset(fromMeta data: Data) -> String? {
        let prefix = data.prefix(4096)
        guard let head = String(data: Data(prefix), encoding: .isoLatin1) else { return nil }
        let pattern = "<meta[^>]+charset\\s*=\\s*[\"']?([A-Za-z0-9._-]+)"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(head.startIndex..., in: head)
        guard let match = regex.firstMatch(in: head, options: [], range: range),
              let tokenRange = Range(match.range(at: 1), in: head) else {
            return nil
        }
        return String(head[tokenRange])
    }

    private static func encoding(named name: String) -> String.Encoding? {
        switch name.lowercased() {
        case "utf-8", "utf8":
            return .utf8
        case "windows-1251", "cp1251":
            return .windowsCP1251
        case "iso-8859-1", "latin1", "windows-1252", "cp1252":
            return .isoLatin1
        case "us-ascii", "ascii":
            return .ascii
        default:
            return nil
        }
    }
}

enum RayWebHTML {
    private static let hiddenTags = ["script", "style", "noscript", "nav", "footer", "header", "aside", "svg", "iframe"]

    private static let namedEntities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'",
        "nbsp": "\u{00a0}", "mdash": "\u{2014}", "ndash": "\u{2013}", "hellip": "\u{2026}",
        "laquo": "\u{00ab}", "raquo": "\u{00bb}", "lsquo": "\u{2018}", "rsquo": "\u{2019}",
        "ldquo": "\u{201c}", "rdquo": "\u{201d}", "middot": "\u{00b7}", "copy": "\u{00a9}",
        "reg": "\u{00ae}", "trade": "\u{2122}", "euro": "\u{20ac}", "deg": "\u{00b0}",
        "times": "\u{00d7}"
    ]

    static func headTailTruncate(_ content: String, cap: Int) -> String {
        guard cap > 0 else { return "" }
        if content.count <= cap {
            return content
        }
        let headCount = Int(Double(cap) * 0.7)
        let tailCount = Int(Double(cap) * 0.25)
        if tailCount <= 0 {
            return String(content.prefix(cap))
        }
        let head = String(content.prefix(headCount))
        let tail = String(content.suffix(tailCount))
        let omitted = content.count - head.count - tail.count
        return "\(head)\n\n[... \(omitted) characters omitted — middle of the page ...]\n\n\(tail)"
    }

    static func extractReadableText(_ html: String, maxLength: Int) -> String {
        let cleaned = self.stripHidden(html)
        var content = cleaned
        let containerMatches = self.matches("<(article|main|body)\\b[^>]*>", in: cleaned)
        if let first = containerMatches.first,
           let tagRange = Range(first.range(at: 1), in: cleaned),
           let openRange = Range(first.range, in: cleaned) {
            let tag = String(cleaned[tagRange]).lowercased()
            let after = String(cleaned[openRange.upperBound...])
            let closeMatches = self.matches("</\(tag)\\s*>", in: after)
            if let close = closeMatches.first, let closeRange = Range(close.range, in: after) {
                content = String(after[..<closeRange.lowerBound])
            } else {
                content = after
            }
        }
        let text = self.cleanText(content)
        let result = text.isEmpty ? "No readable content" : text
        return String(result.prefix(max(0, maxLength)))
    }

    static func cleanText(_ raw: String) -> String {
        let withoutTags = self.replaceMatches("<[^>]+>", in: raw, with: " ")
        let decoded = self.decodeEntities(withoutTags)
        return self.collapseWhitespace(decoded)
    }

    private static func stripHidden(_ html: String) -> String {
        var result = html
        for tag in self.hiddenTags {
            let pattern = "<\(tag)\\b[^>]*>.*?</\(tag)\\s*>"
            result = self.replaceMatches(pattern, in: result, with: "")
            result = self.replaceMatches("<\(tag)\\b[^>]*/>", in: result, with: "")
        }
        result = self.replaceMatches("<!--.*?-->", in: result, with: "")
        return result
    }

    private static func collapseWhitespace(_ value: String) -> String {
        let collapsed = self.replaceMatches("\\s+", in: value, with: " ", options: [])
        return collapsed.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decodeEntities(_ value: String) -> String {
        let pattern = "&(#x[0-9A-Fa-f]+|#[0-9]+|[A-Za-z][A-Za-z0-9]+);"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return value }
        let full = NSRange(value.startIndex..., in: value)
        let matches = regex.matches(in: value, options: [], range: full)
        guard !matches.isEmpty else { return value }
        var result = ""
        var cursor = value.startIndex
        for match in matches {
            guard let matchRange = Range(match.range, in: value),
                  let tokenRange = Range(match.range(at: 1), in: value) else {
                continue
            }
            result += String(value[cursor ..< matchRange.lowerBound])
            let token = String(value[tokenRange])
            let original = String(value[matchRange])
            if token.hasPrefix("#x") || token.hasPrefix("#X") {
                if let code = UInt32(token.dropFirst(2), radix: 16), let scalar = UnicodeScalar(code) {
                    result += String(scalar)
                } else {
                    result += original
                }
            } else if token.hasPrefix("#") {
                if let code = UInt32(token.dropFirst()), let scalar = UnicodeScalar(code) {
                    result += String(scalar)
                } else {
                    result += original
                }
            } else if let entity = self.namedEntities[token.lowercased()] {
                result += entity
            } else {
                result += original
            }
            cursor = matchRange.upperBound
        }
        if cursor < value.endIndex {
            result += String(value[cursor...])
        }
        return result
    }

    // MARK: - DuckDuckGo Lite

    static func parseDuckDuckGoLite(_ html: String, maxResults: Int) -> [RayWebSearchResult] {
        guard maxResults > 0 else { return [] }
        let rows = self.rowBlocks(in: html)
        var results: [RayWebSearchResult] = []
        var pendingSnippetIndex: Int?
        for row in rows {
            if let link = self.resultLink(in: row) {
                let snippet = self.snippet(in: row) ?? ""
                let url = self.decodeDDGURL(link.href)
                if !link.title.isEmpty && !url.isEmpty {
                    results.append(RayWebSearchResult(title: link.title, url: url, snippet: snippet))
                    pendingSnippetIndex = snippet.isEmpty ? results.count - 1 : nil
                }
                if results.count >= maxResults {
                    break
                }
            } else if let index = pendingSnippetIndex, let snippet = self.snippet(in: row), !snippet.isEmpty {
                let existing = results[index]
                results[index] = RayWebSearchResult(title: existing.title, url: existing.url, snippet: snippet)
                pendingSnippetIndex = nil
            }
        }
        return Array(results.prefix(maxResults))
    }

    private static func rowBlocks(in html: String) -> [String] {
        let pattern = "<tr\\b[^>]*>(.*?)</tr\\s*>"
        return self.matches(pattern, in: html).compactMap { match in
            guard let range = Range(match.range(at: 1), in: html) else { return nil }
            return String(html[range])
        }
    }

    private static func resultLink(in row: String) -> (title: String, href: String)? {
        let pattern = "<a\\b([^>]*)>(.*?)</a\\s*>"
        for match in self.matches(pattern, in: row) {
            guard let attributesRange = Range(match.range(at: 1), in: row),
                  let innerRange = Range(match.range(at: 2), in: row) else {
                continue
            }
            let attributes = String(row[attributesRange])
            guard let classValue = self.attribute("class", in: attributes) else { continue }
            let classes = classValue.split(whereSeparator: { $0.isWhitespace })
            guard classes.contains(where: { String($0) == "result-link" }) else { continue }
            guard let href = self.attribute("href", in: attributes), !href.isEmpty else { continue }
            let title = self.cleanText(String(row[innerRange]))
            if !title.isEmpty {
                return (title, href)
            }
        }
        return nil
    }

    private static func snippet(in row: String) -> String? {
        let pattern = "<(td|div|span|a)\\b[^>]*\\bclass\\s*=\\s*[\"'][^\"']*result-snippet[^\"']*[\"'][^>]*>(.*?)</\\1\\s*>"
        guard let match = self.matches(pattern, in: row).first,
              let innerRange = Range(match.range(at: 2), in: row) else {
            return nil
        }
        return self.cleanText(String(row[innerRange]))
    }

    private static func attribute(_ name: String, in tag: String) -> String? {
        let pattern = "\\b\(name)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(tag.startIndex..., in: tag)
        guard let match = regex.firstMatch(in: tag, options: [], range: range) else { return nil }
        for group in 1 ... 3 {
            if let valueRange = Range(match.range(at: group), in: tag) {
                return String(tag[valueRange])
            }
        }
        return nil
    }

    private static func decodeDDGURL(_ href: String) -> String {
        guard let marker = href.range(of: "uddg=") else { return href }
        let rest = href[marker.upperBound...]
        let encoded = rest.split(separator: "&", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? String(rest)
        return encoded.removingPercentEncoding ?? href
    }

    // MARK: - Regex helpers

    private static func replaceMatches(
        _ pattern: String,
        in string: String,
        with replacement: String,
        options: NSRegularExpression.Options = [.caseInsensitive, .dotMatchesLineSeparators]
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return string }
        let range = NSRange(string.startIndex..., in: string)
        return regex.stringByReplacingMatches(in: string, options: [], range: range, withTemplate: replacement)
    }

    private static func matches(
        _ pattern: String,
        in string: String,
        options: NSRegularExpression.Options = [.caseInsensitive, .dotMatchesLineSeparators]
    ) -> [NSTextCheckingResult] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return [] }
        let range = NSRange(string.startIndex..., in: string)
        return regex.matches(in: string, options: [], range: range)
    }
}
