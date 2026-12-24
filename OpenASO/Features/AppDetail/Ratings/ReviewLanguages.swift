import Foundation
import Synchronization

/// Finds out in which language reviews are written, and remembers that while the app runs.
final class ReviewLanguages: Sendable {
    static let shared = ReviewLanguages()

    private let known = Mutex<[Int: AssumedReviewLanguage]>([:])

    /// Fills in the languages that are not stored. A new review takes some
    /// milliseconds, so never call this on the main thread.
    func detect(in reviews: [AppStoreReviewValue]) throws -> [AppStoreReviewValue] {
        try reviews.concurrentMap(batchSize: 4) { review in
            guard review.assumedLanguageCode == nil, let language = self.language(of: review) else { return review }
            var review = review
            review.assumedLanguageCode = language.code
            review.assumedLanguageConfidence = language.confidence
            return review
        }
    }

    private func language(of review: AppStoreReviewValue) -> AssumedReviewLanguage? {
        var hasher = Hasher()
        hasher.combine(review.title)
        hasher.combine(review.content)
        let key = hasher.finalize()
        if let language = known.withLock({ $0[key] }) { return language }

        let language = AppStorefrontReview.assumedLanguage(title: review.title, content: review.content)
        if let language { known.withLock { $0[key] = language } }
        return language
    }
}

/// The language that reviews are translated into: the first one of the Mac.
struct TranslationLanguage: Equatable, Sendable {
    /// Its English name, such as "German". The language model and the stored translations use it.
    let name: String
    private let code: String

    init(preferredLanguages: [String] = Locale.preferredLanguages) {
        let identifier = Locale.Language(identifier: preferredLanguages.first ?? "en").maximalIdentifier
        let language = Locale.Language(identifier: identifier)
        code = Self.comparableCode(language)
        name = switch code {
        // Chinese has two scripts, and Portuguese differs a lot between its countries.
        case "zh": language.script == .hanTraditional ? "Traditional Chinese" : "Simplified Chinese"
        case "pt": language.region == .brazil ? "Brazilian Portuguese" : "European Portuguese"
        default: Self.englishName(of: code)
        }
    }

    /// Whether a review is written in another language. Nil when that is unclear.
    func isForeign(_ review: AppStoreReviewValue) -> Bool? {
        review.languageCode.map { Self.comparableCode(Locale.Language(identifier: $0)) != code }
    }

    static func englishName(of code: String) -> String {
        Locale(identifier: "en_US").localizedString(forIdentifier: code) ?? code
    }

    /// The code without script and country. Norwegian has three codes, but the
    /// recognizer only knows Bokmål.
    private static func comparableCode(_ language: Locale.Language) -> String {
        let code = language.languageCode?.identifier ?? "en"
        return ["no", "nn"].contains(code) ? "nb" : code
    }
}
