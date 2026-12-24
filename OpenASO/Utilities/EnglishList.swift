import Foundation

extension [String] {
    /// "Otter, Granola and Fireflies". The app only speaks English, also on a Mac in another language.
    var englishList: String {
        formatted(.list(type: .and).locale(Locale(identifier: "en_GB")))
    }

    /// For VoiceOver and tooltips: "Granola. 36 keywords updated." Some of the texts end with a full stop already.
    var joinedSentences: String {
        map { $0.hasSuffix(".") ? $0 : "\($0)." }.joined(separator: " ")
    }
}
