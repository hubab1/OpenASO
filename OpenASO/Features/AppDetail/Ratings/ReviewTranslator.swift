import Foundation
import Observation

/// Translates reviews and knows which of them show their original text.
@Observable
@MainActor
final class ReviewTranslator {
    /// Translates a review into a language and stores the result.
    typealias Translate = @MainActor (AppStoreReviewValue, _ language: String) async throws -> AppStoreReviewValue

    enum State: Equatable {
        /// In another language than the Mac.
        case offered
        /// It is unclear in which language it is, so the card does not suggest it.
        case possible
        case running
        case failed(ErrorText)
        /// The card shows the translation.
        case translated
        /// There is a translation, but the card shows the review as it was written.
        case original
    }

    /// Several reviews that are translated one after the other.
    enum Batch: Equatable {
        case running(number: Int, count: Int)
        case failed(ErrorText)
    }

    private static let maximumFailuresInARow = 3

    let language: TranslationLanguage
    /// False where the Mac has no language model, or it is turned off.
    var isAvailable = false
    private(set) var batch: Batch?

    private var running: Set<AppStoreReviewValue.ID> = []
    private var failures: [AppStoreReviewValue.ID: ErrorText] = [:]
    private var originals: Set<AppStoreReviewValue.ID> = []
    /// Translated since the last batch began.
    @ObservationIgnored private var finished: Set<AppStoreReviewValue.ID> = []
    @ObservationIgnored private var batchTask: Task<Void, Never>?

    init(language: TranslationLanguage = TranslationLanguage()) {
        self.language = language
    }

    /// Nil when there is nothing to translate.
    func state(of review: AppStoreReviewValue) -> State? {
        let isForeign = language.isForeign(review)
        guard isForeign != false else { return nil }
        if running.contains(review.id) { return .running }
        if review.hasTranslation(into: language) { return originals.contains(review.id) ? .original : .translated }
        guard isAvailable, !review.content.isEmpty else { return nil }
        if let failure = failures[review.id] { return .failed(failure) }
        return isForeign == true ? .offered : .possible
    }

    /// Those of the reviews that are in another language and have no translation yet.
    func untranslated(_ reviews: [AppStoreReviewValue]) -> [AppStoreReviewValue] {
        reviews.filter { review in
            switch state(of: review) {
            case .offered, .failed: true
            case .possible, .running, .translated, .original, nil: false
            }
        }
    }

    func showOriginal(_ showsOriginal: Bool, of review: AppStoreReviewValue) {
        if showsOriginal {
            originals.insert(review.id)
        } else {
            originals.remove(review.id)
        }
    }

    // MARK: - Translating

    /// - Parameter update: Gets the review with its translation.
    func translate(
        _ review: AppStoreReviewValue, with translate: Translate, update: (AppStoreReviewValue) -> Void
    ) async {
        guard !running.contains(review.id) else { return }
        running.insert(review.id)
        failures[review.id] = nil
        defer { running.remove(review.id) }
        do {
            update(try await translate(review, language.name))
            originals.remove(review.id)
            finished.insert(review.id)
        } catch {
            guard !Task.isCancelled else { return }
            failures[review.id] = ErrorText("This review could not be translated.", details: ErrorText(error).message)
        }
    }

    /// Translates one review after the other, because the Mac has a single model for them.
    func translateAll(
        _ reviews: [AppStoreReviewValue], with translate: @escaping Translate,
        update: @escaping (AppStoreReviewValue) -> Void
    ) {
        let reviews = untranslated(reviews)
        guard batchTask == nil, !reviews.isEmpty else { return }
        finished = []
        batchTask = Task {
            var failed: [ErrorText] = []
            var failuresInARow = 0
            for (index, review) in reviews.enumerated() {
                batch = .running(number: index + 1, count: reviews.count)
                // A person can translate a review from its card in the meantime.
                if !finished.contains(review.id) {
                    await self.translate(review, with: translate, update: update)
                }
                guard !Task.isCancelled else { return }

                if let failure = failures[review.id] {
                    failed.append(failure)
                    failuresInARow += 1
                } else {
                    failuresInARow = 0
                }
                // The others would most likely fail as well.
                if failuresInARow == Self.maximumFailuresInARow { break }
            }
            batchTask = nil
            batch = failed.isEmpty ? nil : .failed(ErrorText(
                failuresInARow == Self.maximumFailuresInARow
                    ? "The translation stopped, because \(failuresInARow.formatted()) reviews in a row failed."
                    : "\(failed.count.formatted()) of \(DisplayText.count(reviews.count, "review")) could not be translated.",
                details: failed[0].details
            ))
        }
    }

    /// Ends the translation of several reviews, or hides what went wrong. Those that are done stay.
    func stop() {
        batchTask?.cancel()
        batchTask = nil
        batch = nil
    }
}
