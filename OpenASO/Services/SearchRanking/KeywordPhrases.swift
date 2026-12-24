import Foundation

/// Finds phrases in an app's texts that people could search for.
enum KeywordPhrases {
    enum Source: String, Sendable {
        case name = "app_name"
        case subtitle
    }

    // MARK: - For people

    /// Short phrases from the name and the subtitle, the most promising first.
    ///
    /// A name such as "Granola - AI Meeting Notes" has two parts. No phrase
    /// goes from one part into the next, because nobody searches for "granola ai".
    static func suggestions(name: String, subtitle: String?) -> [String] {
        let parts = [name, subtitle].compactMap { $0 }.flatMap(parts)
        let pairs = parts.flatMap(neighbours)
        var seen: Set<String> = []
        // Whole parts come first. The very first one is the name people know the app by.
        return (parts.map(normalized) + pairs).filter { phrase in
            phrase.split(separator: " ").count <= 4 && phrase.count > 2 && seen.insert(phrase).inserted
        }
    }

    private static func parts(of text: String) -> [String] {
        text.split(separator: /[|:;,·•–—&+()\n]|\s-\s|\.\s/).map(String.init)
    }

    /// Two words that stand next to each other in the text and both mean something.
    private static func neighbours(in text: String) -> [String] {
        let words = normalized(text).split(separator: " ").map(String.init)
        return zip(words, words.dropFirst()).compactMap { first, second in
            let isUseful = [first, second].allSatisfy {
                $0.count > 1 && Int($0) == nil && !stopWords.contains($0) && !smallWords.contains($0)
            }
            return isUseful ? "\(first) \(second)" : nil
        }
    }

    /// Two words with one of them are only a piece of a sentence.
    private static let smallWords: Set<String> = [
        "an", "as", "at", "be", "by", "do", "in", "is", "it", "my", "no", "of", "on", "or", "so", "to", "we",
        "am", "de", "el", "en", "et", "im", "la", "le", "un", "zu",
    ]

    // MARK: - For assistants

    static func nameBasedPhrases(name: String, subtitle: String?) -> [(text: String, source: Source)] {
        var phrases: [(text: String, source: Source)] = []
        let cleanedName = normalized(name.replacingOccurrences(of: "-", with: " "))
        if !cleanedName.isEmpty {
            phrases.append((cleanedName, .name))
        }
        if let subtitle = subtitle.map(normalized), !subtitle.isEmpty {
            phrases.append((subtitle, .subtitle))
        }
        let words = words(in: [name, subtitle].compactMap { $0 }.joined(separator: " "))
        return phrases + groups(of: 2, in: words).prefix(8).map { ($0, .name) }
    }

    /// Phrases of two and three words that a long text repeats or that sound like a search.
    static func repeatedPhrases(in text: String) -> [String] {
        let words = words(in: text)
        var counts: [String: Int] = [:]
        for phrase in groups(of: 2, in: words) + groups(of: 3, in: words) {
            counts[phrase, default: 0] += 1
        }
        return counts
            .filter { isUseful($0.key, count: $0.value) }
            .sorted {
                if $0.value == $1.value { return $0.key < $1.key }
                return $0.value > $1.value
            }
            .map(\.key)
    }

    private static let intentWords: Set<String> = [
        "block", "blocker", "blocking", "detox", "focus", "limit", "limits", "lock", "restrict",
        "restriction", "schedule", "screen", "screentime", "time", "tracker", "web", "website",
        "websites", "zeitlimit", "bildschirmzeit", "sperre", "sperren", "bloqueo", "bloquear",
        "pantalla", "tiempo",
    ]

    private static let stopWords: Set<String> = [
        "the", "and", "for", "with", "your", "you", "our", "are", "this", "that", "from", "into",
        "will",
        "app", "apps", "get", "use", "using", "help", "helps", "any", "all", "new", "best", "less",
        "more",
        "have", "has", "but", "not", "can", "than", "then", "there", "their", "them", "was", "were",
        "out", "just", "simply", "whether", "need", "ace", "achieve", "build", "conquer", "master",
        "dein", "deine", "deinen", "deiner", "der", "die", "das", "und", "oder", "mit", "von", "zu",
        "para", "por", "con", "las", "los", "una", "uno", "del",
    ]

    private static func isUseful(_ phrase: String, count: Int) -> Bool {
        let words = phrase.split(separator: " ").map(String.init)
        guard (2...4).contains(words.count) else { return false }
        if words.contains(where: { intentWords.contains($0) }) { return true }
        if phrase.contains("ai") || phrase.contains("tracker") || phrase.contains("counter") {
            return true
        }
        return count > 2
    }

    private static func words(in text: String) -> [String] {
        text
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count > 1 && !stopWords.contains($0) && Int($0) == nil }
    }

    private static func groups(of size: Int, in words: [String]) -> [String] {
        guard words.count >= size else { return [] }
        return (0...(words.count - size)).map { index in
            words[index..<(index + size)].joined(separator: " ")
        }
    }

    private static func normalized(_ value: String) -> String {
        value
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
