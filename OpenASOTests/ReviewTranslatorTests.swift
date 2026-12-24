import Foundation
import Testing
@testable import OpenASO

struct TranslationLanguageTests {
    @Test(arguments: [
        ("de-DE", "German"), ("en-US", "English"), ("nb-NO", "Norwegian Bokmål"), ("zh-Hans-CN", "Simplified Chinese"),
        ("zh-TW", "Traditional Chinese"), ("pt-BR", "Brazilian Portuguese"), ("pt-PT", "European Portuguese")
    ])
    func hasAnEnglishName(identifier: String, name: String) {
        #expect(TranslationLanguage(preferredLanguages: [identifier, "fr-FR"]).name == name)
    }

    @Test
    func knowsWhichReviewsAreForeign() {
        let german = TranslationLanguage(preferredLanguages: ["de-AT"])
        #expect(german.isForeign(review(1, in: "en")) == true)
        #expect(german.isForeign(review(1, in: "de")) == false)
        #expect(german.isForeign(review(1, in: "en", confidence: 0.3)) == nil)

        #expect(TranslationLanguage(preferredLanguages: ["zh-Hant-TW"]).isForeign(review(1, in: "zh-Hans")) == false)
        #expect(TranslationLanguage(preferredLanguages: ["no"]).isForeign(review(1, in: "nb")) == false)
        #expect(TranslationLanguage(preferredLanguages: []).name == "English")
    }

    @Test
    func theLanguageOfNewReviewsIsFoundOut() throws {
        func detected(_ title: String, _ content: String, stored: String? = nil) throws -> String? {
            let review = makeStoredReview(1, title: title, content: content)
            review.assumedLanguageCode = stored
            return try ReviewLanguages().detect(in: [AppStoreReviewValue(review)])[0].languageCode
        }

        #expect(try detected("Hilfreich", "Die Zusammenfassungen sind gut, aber der Abgleich dauert lange.") == "de")
        #expect(try detected("Helpful", "The summaries are good, but syncing takes too long.") == "en")
        #expect(try detected("Helpful", "The summaries are good, but syncing takes too long.", stored: "fr") == "fr")
        #expect(try detected("", "") == nil)
    }
}

@MainActor
struct ReviewTranslatorTests {
    private let translator = ReviewTranslator(language: TranslationLanguage(preferredLanguages: ["en-US"]))

    init() {
        translator.isAvailable = true
    }

    private func translated(_ review: AppStoreReviewValue, language: String = "English") -> AppStoreReviewValue {
        OpenASOTests.review(Int(review.reviewID)!, in: review.assumedLanguageCode ?? "de", translation: language)
    }

    @Test
    func onlyForeignReviewsAreOffered() {
        #expect(translator.state(of: review(1, in: "de")) == .offered)
        #expect(translator.state(of: review(1, in: "en")) == nil)
        #expect(translator.state(of: review(1, in: "de", confidence: 0.2)) == .possible)

        // Older versions translated every review into English, also those that were in English.
        #expect(translator.state(of: review(1, in: "en", translation: "English")) == nil)
        #expect(translator.state(of: review(1, in: "de", translation: "English")) == .translated)
        // The Mac had another language when this one was translated.
        #expect(translator.state(of: review(1, in: "de", translation: "French")) == .offered)

        translator.isAvailable = false
        #expect(translator.state(of: review(1, in: "de")) == nil)
        #expect(translator.state(of: review(1, in: "de", translation: "English")) == .translated)
    }

    @Test
    func aTranslationShowsAtOnceAndTheOriginalOnDemand() async {
        let german = review(1, in: "de")
        var shown = german
        await translator.translate(german, with: { review, language in
            #expect(language == "English")
            #expect(self.translator.state(of: review) == .running)
            return self.translated(review)
        }, update: { shown = $0 })

        #expect(translator.state(of: shown) == .translated)
        translator.showOriginal(true, of: shown)
        #expect(translator.state(of: shown) == .original)
        translator.showOriginal(false, of: shown)
        #expect(translator.state(of: shown) == .translated)
    }

    @Test
    func aFailureStaysWithItsReviewUntilTheNextTry() async {
        let german = review(1, in: "de")
        await translator.translate(german, with: { _, _ in throw AIServiceError.emptyResponse }, update: { _ in })
        #expect(translator.state(of: german) == .failed(ErrorText(
            "This review could not be translated.", details: "The AI provider returned an empty response."
        )))
        #expect(translator.state(of: review(2, in: "de")) == .offered)

        var shown = german
        await translator.translate(german, with: { review, _ in self.translated(review) }, update: { shown = $0 })
        #expect(translator.state(of: shown) == .translated)
    }

    @Test
    func aBatchTranslatesEveryForeignReviewAndTellsHowFarItIs() async throws {
        let reviews = [review(1, in: "de"), review(2, in: "en"), review(3, in: "fr"), review(4, in: "de", translation: "English")]
        #expect(translator.untranslated(reviews).map(\.reviewID) == ["1", "3"])
        let loads = ManualLoads<Void>()
        var updated: [String] = []
        translator.translateAll(reviews, with: { review, _ in
            try await loads.load()
            return self.translated(review)
        }, update: { updated.append($0.reviewID) })

        try await eventually { loads.count == 1 }
        #expect(translator.batch == .running(number: 1, count: 2))
        loads.finish(0, with: .success(()))
        try await eventually { loads.count == 2 }
        #expect(translator.batch == .running(number: 2, count: 2))
        #expect(updated == ["1"])
        loads.finish(1, with: .success(()))
        try await eventually { translator.batch == nil }
        #expect(updated == ["1", "3"])
    }

    @Test
    func aBatchCanBeStopped() async throws {
        let loads = ManualLoads<Void>()
        let translate: ReviewTranslator.Translate = { review, _ in
            try await loads.load()
            return self.translated(review)
        }
        let reviews = [review(1, in: "de"), review(2, in: "de")]
        translator.translateAll(reviews, with: translate, update: { _ in })
        try await eventually { loads.count == 1 }
        translator.stop()
        #expect(translator.batch == nil)
        loads.finish(0, with: .failure(CancellationError()))
        try await eventually { translator.state(of: reviews[0]) == .offered }
        #expect(loads.count == 1)

        translator.translateAll(reviews, with: translate, update: { _ in })
        try await eventually { loads.count == 2 }
        #expect(translator.batch == .running(number: 1, count: 2))
        translator.stop()
        loads.finish(1, with: .failure(CancellationError()))
    }

    @Test
    func aBatchSaysWhichReviewsFailedAndGivesUpWhenAllDo() async throws {
        let reviews = (1...6).map { review($0, in: "de") }
        translator.translateAll(reviews, with: { review, _ in
            if ["2", "5"].contains(review.reviewID) { throw AIServiceError.emptyResponse }
            return self.translated(review)
        }, update: { _ in })
        let details = "The AI provider returned an empty response."
        try await eventually { translator.batch == .failed(ErrorText("2 of 6 reviews could not be translated.", details: details)) }

        var tries = 0
        translator.translateAll(reviews, with: { _, _ in
            tries += 1
            throw AIServiceError.emptyResponse
        }, update: { _ in })
        try await eventually {
            translator.batch == .failed(ErrorText("The translation stopped, because 3 reviews in a row failed.", details: details))
        }
        #expect(tries == 3)
    }
}

private func review(
    _ number: Int, in languageCode: String, confidence: Double = 0.9, translation: String? = nil
) -> AppStoreReviewValue {
    let review = makeStoredReview(number)
    review.assumedLanguageCode = languageCode
    review.assumedLanguageConfidence = confidence
    if let translation {
        review.translatedTitle = "Translated title"
        review.translatedContent = "Translated text"
        review.translationLanguage = translation
    }
    return AppStoreReviewValue(review)
}
