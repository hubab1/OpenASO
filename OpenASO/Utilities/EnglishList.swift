import Foundation

extension [String] {
    /// "Otter, Granola and Fireflies". The app only speaks English, also on a Mac in another language.
    var englishList: String {
        formatted(.list(type: .and).locale(Locale(identifier: "en_GB")))
    }
}
