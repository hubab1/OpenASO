import Foundation

/// A stored review, as the list, the cards and the exported file show it.
struct AppStoreReviewValue: Identifiable, Hashable, Sendable {
    let reviewKey: String
    let appStoreID: Int64
    let storefront: String
    let reviewID: String
    let reviewerName: String
    let title: String
    let content: String
    let rating: Int
    let reviewedAt: Date
    let version: String?
    let sourceRaw: String
    let ascReviewID: String?
    let developerResponseID: String?
    let developerResponseBody: String?
    let developerResponseState: String?
    let developerResponseModifiedAt: Date?
    let translatedTitle: String?
    let translatedContent: String?
    let translationLanguage: String?
    let translatedAt: Date?
    let translationProviderRaw: String?
    let translationModelID: String?
    var assumedLanguageCode: String?
    var assumedLanguageConfidence: Double?

    var id: String { reviewKey }

    init(_ review: AppStorefrontReview) {
        self.reviewKey = review.reviewKey
        self.appStoreID = review.appStoreID
        self.storefront = StorefrontCatalog.normalizedStorefrontCode(review.storefront)
        self.reviewID = review.reviewID
        self.reviewerName = review.reviewerName
        self.title = review.title
        self.content = review.content
        self.rating = review.rating
        self.reviewedAt = review.reviewedAt
        self.version = review.version
        self.sourceRaw = review.sourceRaw
        self.ascReviewID = review.ascReviewID
        self.developerResponseID = review.developerResponseID
        self.developerResponseBody = review.developerResponseBody
        self.developerResponseState = review.developerResponseState
        self.developerResponseModifiedAt = review.developerResponseModifiedAt
        self.translatedTitle = review.translatedTitle
        self.translatedContent = review.translatedContent
        self.translationLanguage = review.translationLanguage
        self.translatedAt = review.translatedAt
        self.translationProviderRaw = review.translationProviderRaw
        self.translationModelID = review.translationModelID
        self.assumedLanguageCode = review.assumedLanguageCode
        self.assumedLanguageConfidence = review.assumedLanguageConfidence
    }

    var source: AppStorefrontReviewSource {
        AppStorefrontReviewSource(rawValue: sourceRaw) ?? .iTunesCustomerReviewsRSS
    }

    /// Nil when Apple did not say where the review was written.
    var country: StorefrontDefinition? {
        storefront == StorefrontCatalog.normalizedStorefrontCode(nil) ? nil : StorefrontCatalog.country(storefront)
    }

    /// "2 out of 5 stars"
    var starsText: String { "\(rating) out of 5 stars" }

    /// Nil when it is unclear. Few words are often taken for the wrong language.
    var languageCode: String? {
        (assumedLanguageConfidence ?? 1) >= 0.5 ? assumedLanguageCode : nil
    }

    var languageName: String? {
        languageCode.map(TranslationLanguage.englishName)
    }

    // MARK: - Translation

    /// Whether it was translated into this language before.
    func hasTranslation(into language: TranslationLanguage) -> Bool {
        translationLanguage == language.name && translatedContent?.isEmpty == false
    }

    // MARK: - Developer's answer

    var reply: String? {
        developerResponseBody.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Whether everybody can read the answer already. Apple sends a code for it,
    /// and any other than this one means that the answer is on its way.
    var replyStateText: String? {
        developerResponseState.map { state in
            state.uppercased() == "PUBLISHED" ? "Live on the App Store" : "Sent. Can take up to 24 hours to appear."
        }
    }

    // MARK: - Copying

    /// The title in the language that the card shows.
    func title(showsTranslation: Bool) -> String {
        guard showsTranslation, let translatedTitle, !translatedTitle.isEmpty else { return title }
        return translatedTitle
    }

    /// Everything the card shows, for the clipboard.
    /// - Parameter showsTranslation: Whether the card shows the translation instead of the review.
    func copyText(showsTranslation: Bool) -> String {
        let details = [
            starsText,
            DisplayText.day(reviewedAt),
            country?.name,
            reviewerName,
            version.map { "Version \($0)" }
        ]
        var parts = [
            title,
            details.compactMap { $0 }.joined(separator: " · "),
            content
        ]
        if showsTranslation, let translatedContent {
            parts.append("Translation:\n" + [translatedTitle, translatedContent].compactMap { $0 }.joined(separator: "\n"))
        }
        if let reply {
            parts.append("Developer Response:\n\(reply)")
        }
        return parts.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
}
