import SwiftUI

/// The keywords in a text people typed or pasted, without empty and repeated ones.
enum KeywordList {
    /// Each keyword stands on its own line, or between commas or tabs.
    static func keywords(in text: String) -> [String] {
        var seen: Set<String> = []
        return text
            .split { $0 == "," || $0 == "\t" || $0.isNewline }
            .map(cleaned)
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    /// Without spaces at the ends and double ones in the middle. The database
    /// compares bytes, so an "é" always has to be written in the same way.
    private static func cleaned(_ keyword: Substring) -> String {
        keyword
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
            .precomposedStringWithCanonicalMapping
    }

    /// Says which keyword is longer than anything the App Store searches for.
    static func lengthProblem(in keywords: [String]) -> String? {
        keywords.first { $0.utf8.count > KeywordResearchProjectStore.maximumTermByteCount }.map {
            "“\($0.prefix(40))…” is too long for a keyword. Put each keyword on its own line."
        }
    }

    /// The text with one more keyword on its own line.
    static func adding(_ keyword: String, to text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? keyword : "\(text)\n\(keyword)"
    }
}

/// Takes many keywords at once: one per line or separated by commas.
struct KeywordListEditor: View {
    @Binding var text: String

    var body: some View {
        TextBox(
            "Keywords, one per line",
            prompt: "One keyword per line,\nor separated by commas",
            text: $text
        )
    }
}
