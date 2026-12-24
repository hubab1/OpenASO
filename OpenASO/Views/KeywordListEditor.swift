import SwiftUI

/// The keywords in a text people typed or pasted, without empty and repeated ones.
enum KeywordList {
    static func keywords(in text: String) -> [String] {
        var seen: Set<String> = []
        return text
            .split { $0 == "," || $0.isNewline }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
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
