import Foundation

protocol RGMenuSearchable {
    associatedtype Target: Hashable
    var target: Target { get }
    var focusRowId: String? { get }
    var title: String { get }
    var keywords: [String] { get }
    var subtitle: String? { get }
    var path: [String] { get }
}

private enum RGMenuMatch: Int {
    case exactTitle, leadingPhrase, wholeWords, leadingPrefix, wordPrefixes, contextualTitle, keyword
    case substring, descriptionOnly, typo
}

private func rgSearchWords(_ text: String) -> [String] {
    let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).lowercased()
    return folded.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
}

func rgRankMenuSearch<Entry: RGMenuSearchable>(query: String, entries: [Entry]) -> [Entry] {
    let words = rgSearchWords(query)
    guard !words.isEmpty else {
        return []
    }
    let phrase = words.joined(separator: " ")
    var matches: [(rank: RGMenuMatch, index: Int, entry: Entry)] = []
    var bestRank = RGMenuMatch.typo
    for (index, entry) in entries.enumerated() {
        guard let rank = rgMenuMatch(words: words, phrase: phrase, entry: entry, allowFallback: bestRank.rawValue > RGMenuMatch.keyword.rawValue) else {
            continue
        }
        if rank.rawValue < bestRank.rawValue {
            bestRank = rank
        }
        matches.append((rank, index, entry))
    }

    // Only use loose matches if nothing more specific was found. Keep menu order within a tier.
    let cutoff = max(bestRank.rawValue, RGMenuMatch.keyword.rawValue)
    let results = matches.filter { $0.rank.rawValue <= cutoff }.sorted { lhs, rhs in
        if lhs.rank != rhs.rank {
            return lhs.rank.rawValue < rhs.rank.rawValue
        }
        return lhs.index < rhs.index
    }

    // A tab and its identically named switch open the same screen. Keep the link that focuses
    // the switch, without merging equally named settings on different screens.
    var focusedTitles: [Entry.Target: Set<String>] = [:]
    for result in results where result.entry.focusRowId != nil {
        focusedTitles[result.entry.target, default: []].insert(result.entry.title)
    }
    return results.compactMap { result in
        let entry = result.entry
        if entry.focusRowId == nil && focusedTitles[entry.target]?.contains(entry.title) == true {
            return nil
        }
        return entry
    }
}

private func rgMenuMatch<Entry: RGMenuSearchable>(words: [String], phrase: String, entry: Entry, allowFallback: Bool) -> RGMenuMatch? {
    let title = rgSearchWords(entry.title)
    if title == words {
        return .exactTitle
    }
    if title.starts(with: words) {
        return .leadingPhrase
    }
    if words.allSatisfy({ title.contains($0) }) {
        return .wholeWords
    }
    if title.joined(separator: " ").hasPrefix(phrase) {
        return .leadingPrefix
    }
    let outsideTitle = words.filter { word in !title.contains(where: { $0.hasPrefix(word) }) }
    if outsideTitle.isEmpty {
        return .wordPrefixes
    }

    // A path may qualify a local match ("privacy online"), never supply the whole query.
    let hasTitleMatch = outsideTitle.count < words.count
    let keywords = entry.keywords.flatMap(rgSearchWords)
    let remaining = outsideTitle.filter { word in
        !keywords.contains(where: { $0 == word || (word.count >= 3 && $0.hasPrefix(word)) })
    }
    let hasKeywordMatch = remaining.count < outsideTitle.count
    let path = words.count > 1 ? entry.path.flatMap(rgSearchWords) : []
    let missing = remaining.filter { word in !path.contains(where: { $0.hasPrefix(word) }) }
    if missing.isEmpty && (hasTitleMatch || hasKeywordMatch) {
        return hasTitleMatch ? .contextualTitle : .keyword
    }
    guard allowFallback, !missing.isEmpty else {
        return nil
    }
    if missing.allSatisfy({ word in word.count >= 4 && title.contains(where: { $0.contains(word) }) }) {
        return .substring
    }
    if let subtitle = entry.subtitle, missing.allSatisfy({ $0.count >= 3 }) {
        let details = rgSearchWords(subtitle)
        if missing.allSatisfy({ word in details.contains(where: { $0.hasPrefix(word) }) }) {
            return .descriptionOnly
        }
    }
    if missing.count == 1, let word = missing.first, word.count >= 5, title.contains(where: { rgSingleTypo(word, $0) }) {
        return .typo
    }
    return nil
}

/// One missing, extra, replaced or transposed character in a complete title word.
private func rgSingleTypo(_ query: String, _ candidate: String) -> Bool {
    guard abs(query.count - candidate.count) <= 1 else {
        return false
    }
    let common = query.commonPrefix(with: candidate).count
    let lhs = query.dropFirst(common)
    let rhs = candidate.dropFirst(common)
    if lhs.count != rhs.count {
        return lhs.count > rhs.count ? lhs.dropFirst() == rhs : lhs == rhs.dropFirst()
    }
    if lhs.dropFirst() == rhs.dropFirst() {
        return true
    }
    return lhs.first == rhs.dropFirst().first && rhs.first == lhs.dropFirst().first && lhs.dropFirst(2) == rhs.dropFirst(2)
}
