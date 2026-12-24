import SwiftUI

extension String {
    func highlightingMatches(of keyword: String) -> AttributedString {
        var attributed = AttributedString(self)
        for match in keywordHighlightRanges(of: keyword) {
            if let lowerBound = AttributedString.Index(match.lowerBound, within: attributed),
               let upperBound = AttributedString.Index(match.upperBound, within: attributed) {
                attributed[lowerBound..<upperBound].backgroundColor = .yellow.opacity(0.35)
            }
        }

        return attributed
    }

    func keywordHighlightRanges(of keyword: String) -> [Range<String.Index>] {
        let phrase = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !phrase.isEmpty else { return [] }

        var ranges: [Range<String.Index>] = []
        ranges.append(contentsOf: wholePhraseRanges(matching: phrase))

        let words = phrase.keywordHighlightWords()
        for word in words {
            for variant in word.keywordHighlightWordVariants() {
                ranges.append(contentsOf: wholeWordRanges(matching: variant))
            }
        }

        return mergedHighlightRanges(ranges)
    }

    private func wholePhraseRanges(matching phrase: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        var searchStart = startIndex
        while searchStart < endIndex,
              let match = range(
                of: phrase,
                options: [.caseInsensitive, .diacriticInsensitive],
                range: searchStart..<endIndex
              ) {
            ranges.append(match)
            searchStart = match.upperBound
        }
        return ranges
    }

    private func wholeWordRanges(matching word: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        var searchStart = startIndex
        while searchStart < endIndex,
              let match = range(
                of: word,
                options: [.caseInsensitive, .diacriticInsensitive],
                range: searchStart..<endIndex
              ) {
            if isKeywordWordBoundary(match.lowerBound, direction: .before),
               isKeywordWordBoundary(match.upperBound, direction: .after) {
                ranges.append(match)
            }
            searchStart = match.upperBound
        }
        return ranges
    }

    private enum KeywordBoundaryDirection {
        case before
        case after
    }

    private func isKeywordWordBoundary(_ index: String.Index, direction: KeywordBoundaryDirection) -> Bool {
        switch direction {
        case .before:
            guard index > startIndex else { return true }
            return !self[self.index(before: index)].isLetterOrNumber
        case .after:
            guard index < endIndex else { return true }
            return !self[index].isLetterOrNumber
        }
    }

    private func mergedHighlightRanges(_ ranges: [Range<String.Index>]) -> [Range<String.Index>] {
        let sortedRanges = ranges.sorted {
            if $0.lowerBound == $1.lowerBound {
                return $0.upperBound < $1.upperBound
            }
            return $0.lowerBound < $1.lowerBound
        }
        guard var current = sortedRanges.first else { return [] }

        var merged: [Range<String.Index>] = []
        for range in sortedRanges.dropFirst() {
            if range.lowerBound <= current.upperBound {
                current = current.lowerBound..<Swift.max(current.upperBound, range.upperBound)
            } else {
                merged.append(current)
                current = range
            }
        }
        merged.append(current)
        return merged
    }
}

private extension String {
    func keywordHighlightWords() -> [String] {
        components(separatedBy: CharacterSet.alphanumerics.inverted)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    func keywordHighlightWordVariants() -> [String] {
        let normalized = trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return [] }

        var variants = [normalized]
        let lowercase = normalized.lowercased()

        if lowercase.count > 3 {
            if lowercase.hasSuffix("ies") {
                variants.append(String(normalized.dropLast(3)) + "y")
            } else if lowercase.hasSuffix("es"), lowercase.hasAnySuffix(["ches", "shes", "xes", "zes", "ses"]) {
                variants.append(String(normalized.dropLast(2)))
            } else if lowercase.hasSuffix("s"), !lowercase.hasSuffix("ss"), !lowercase.hasSuffix("us") {
                variants.append(String(normalized.dropLast()))
            }
        }

        if lowercase.count > 2, !lowercase.hasSuffix("s") {
            if lowercase.hasSuffix("y"), let previous = lowercase.dropLast().last, !previous.isVowel {
                variants.append(String(normalized.dropLast()) + "ies")
            } else if lowercase.hasAnySuffix(["ch", "sh", "x", "z", "s"]) {
                variants.append(normalized + "es")
            } else {
                variants.append(normalized + "s")
            }
        }

        return Array(Set(variants)).sorted { lhs, rhs in
            if lhs.count == rhs.count {
                return lhs < rhs
            }
            return lhs.count > rhs.count
        }
    }
}

private extension String {
    func hasAnySuffix(_ suffixes: [String]) -> Bool {
        suffixes.contains { hasSuffix($0) }
    }
}

private extension Character {
    var isVowel: Bool {
        guard let scalar = lowercased().unicodeScalars.first else { return false }
        return CharacterSet(charactersIn: "aeiou").contains(scalar)
    }
}

private extension Character {
    var isLetterOrNumber: Bool {
        unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) }
    }
}

struct RankingPositionBadge: View {
    let rank: Int?
    let hasSnapshot: Bool

    @ViewBuilder
    var body: some View {
        switch rank {
        case 1:
            RankingBadgeIcon(color: .medalGold)
        case 2:
            RankingBadgeIcon(color: .medalSilver)
        case 3:
            RankingBadgeIcon(color: .medalBronze)
        default:
            if hasSnapshot {
                RankingBadgeIcon(color: .secondary.opacity(0.55), systemImage: "number")
            } else {
                Color.clear
                    .frame(width: 22, height: 22)
            }
        }
    }
}

struct RankingBadgeIcon: View {
    let color: Color
    var systemImage = "medal.fill"

    var body: some View {
        Image(systemName: systemImage)
            .font(.body.weight(.semibold))
            .foregroundStyle(color)
            .frame(width: 22, height: 22)
    }
}

extension Color {
    static let medalGold = Color(red: 0.83, green: 0.64, blue: 0.16)
    static let medalSilver = Color(red: 0.72, green: 0.72, blue: 0.70)
    static let medalBronze = Color(red: 0.72, green: 0.42, blue: 0.18)
}

#Preview("Keyword Table Support") {
    KeywordTableSupportPreview()
}
