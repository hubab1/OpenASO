import Foundation
import SwiftData

/// Writes the reviews that the list shows, also those it has not read yet.
enum ReviewsCSVExporter {
    private static let headers = [
        "App Name", "App Id", "Country", "Country Code", "Date", "Stars", "Title", "Text", "App Version", "Reviewer",
        "Language", "Translated Title", "Translated Text", "Translation Language", "Reply", "Reply Date"
    ]

    static func csv(_ filter: ReviewFilter, appName: String, in modelContext: ModelContext) throws -> CSVExport {
        let page = try ReviewPage.load(filter, count: nil, in: modelContext)
        return CSVExport(
            csv: CSVTable.encode(headers: headers, rows: page.reviews.map { cells(for: $0, appName: appName) }),
            contents: page.summary.countText,
            isEmpty: page.reviews.isEmpty
        )
    }

    private static func cells(for review: AppStoreReviewValue, appName: String) -> [String] {
        [
            CSVTable.text(appName),
            String(review.appStoreID),
            review.country?.name ?? "",
            review.country?.code ?? "",
            CSVTable.string(from: review.reviewedAt),
            String(review.rating),
            CSVTable.text(review.title),
            CSVTable.text(review.content),
            CSVTable.text(review.version),
            CSVTable.text(review.reviewerName),
            review.languageName ?? "",
            CSVTable.text(review.translatedTitle),
            CSVTable.text(review.translatedContent),
            review.translationLanguage ?? "",
            CSVTable.text(review.reply),
            review.reply == nil ? "" : CSVTable.string(from: review.developerResponseModifiedAt)
        ]
    }
}
