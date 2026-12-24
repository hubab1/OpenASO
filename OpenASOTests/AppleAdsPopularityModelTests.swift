import Foundation
import Testing
@testable import OpenASO

@MainActor
struct AppleAdsPopularityModelTests {
    private let api = FakeAppleAdsPageAPI()
    private let model: AppleAdsPopularityModel

    init() throws {
        let store = try makeAppleAdsCredentialStore()
        try store.saveAPICredentials(.sample)
        // Thursday, 24 December 2026
        model = AppleAdsPopularityModel(api: api, credentialStore: store) { Date(timeIntervalSince1970: 1_798_113_600) }
    }

    private func selection(_ keywords: [String], _ country: String = "de") -> MainNavigation.KeywordSelection? {
        MainNavigation.KeywordSelection(keywords.map { ($0, country) })
    }

    @Test
    func aSearchAsksForTheWeeksThatApplePublished() async throws {
        model.text = "Meeting notes, standup notes"
        model.countryCode = "de"
        model.search()
        try await eventually { model.report != nil }

        #expect(api.requests == ["popularity meeting notes, standup notes in DE from 2026-11-22 to 2026-12-19"])
        #expect(model.rows.map(\.term) == ["meeting notes"])
        #expect(model.report?.missingTerms == ["standup notes"])
        #expect(model.request == .idle)
    }

    @Test
    func anEmptyFieldAsksForNothing() {
        #expect(!model.canSearch)
        model.search()
        model.repeatSearch()

        #expect(model.request == .idle)
        #expect(model.query == nil)
    }

    @Test
    func aVeryLongListIsNotSent() {
        model.text = (0...AppleAdsPopularityModel.maximumTermCount).map { "notes \($0)" }.joined(separator: "\n")

        #expect(model.hasTooManyTerms)
        #expect(!model.canSearch)
        model.search()
        #expect(model.request == .idle)
    }

    @Test
    func theSameSearchIsNotSentTwice() async throws {
        api.hold("popularity")
        model.text = "meeting notes"
        model.search()
        model.search()
        model.repeatSearch()
        api.release("popularity")
        try await eventually { model.report != nil }

        #expect(api.requests.count == 1)
    }

    @Test
    func aNewSearchReplacesTheRunningOne() async throws {
        api.hold("popularity")
        model.text = "meeting notes"
        model.search()
        model.text = "voice memo"
        model.search()
        api.release("popularity")
        try await eventually { model.request == .idle }

        #expect(model.rows.map(\.term) == ["voice memo"])
        #expect(api.requests.count == 2)
    }

    @Test
    func refreshRepeatsTheLastSearchAndNotTheField() async throws {
        model.text = "meeting notes"
        model.search()
        try await eventually { model.report != nil }

        model.text = "voice memo"
        model.countryCode = "fr"
        model.repeatSearch()
        try await eventually { model.request == .idle && api.requests.count == 2 }

        #expect(api.requests[0] == api.requests[1])
        #expect(model.showsOtherChoice)
        #expect(model.report?.query.choiceText == "United States, last 4 weeks")
    }

    @Test
    func oldRowsStayAfterAFailure() async throws {
        model.text = "meeting notes"
        model.search()
        try await eventually { model.report != nil }

        api.fail("popularity", with: OpenASOError.rateLimited)
        model.search()
        try await eventually { model.request.failure != nil }

        #expect(model.rows.map(\.term) == ["meeting notes"])

        api.succeed("popularity")
        model.repeatSearch()
        try await eventually { model.request == .idle }
    }

    @Test
    func rowsAreSortedAndKeepTheirSelection() async throws {
        model.text = "voice memo, meeting notes, ai notetaker"
        model.search()
        try await eventually { model.report != nil }
        #expect(model.rows.map(\.popularity) == [13, 12, 10])

        model.selection = ["voice memo", "ai notetaker"]
        model.sortOrder = [KeyPathComparator(\.term)]
        #expect(model.rows.map(\.term) == ["ai notetaker", "meeting notes", "voice memo"])
        #expect(model.selectedRows.map(\.term) == ["ai notetaker", "voice memo"])

        model.text = "voice memo"
        model.search()
        try await eventually { model.rows.count == 1 }
        #expect(model.selection == ["voice memo"])
    }

    @Test
    func theFieldStartsWithTheSelectedKeywords() {
        model.suggest(nil)
        #expect(model.text.isEmpty)
        #expect(model.countryCode == "us")

        model.suggest(selection(["meeting notes", "ai notetaker"]))
        #expect(model.text == "meeting notes, ai notetaker")
        #expect(model.countryCode == "de")

        // Another selection replaces the first one as long as nobody changed the text.
        model.suggest(selection(["voice memo"], "fr"))
        #expect(model.text == "voice memo")
        #expect(model.countryCode == "fr")
        #expect(model.offeredSelection == nil)
    }

    @Test
    func aTypedTextStaysAndTheSelectionIsOffered() {
        model.text = "standup notes"
        model.suggest(selection(["meeting notes"]))
        #expect(model.text == "standup notes")
        #expect(model.offeredSelection?.keywords == ["meeting notes"])

        model.closeOffer()
        model.suggest(selection(["meeting notes"]))
        #expect(model.offeredSelection == nil)

        model.suggest(selection(["voice memo"]))
        model.useOfferedSelection()
        #expect(model.text == "voice memo")
        #expect(model.countryCode == "de")
        #expect(model.offeredSelection == nil)
    }

    @Test
    func aChangedCountryStaysWithTheSameSelection() {
        model.suggest(selection(["meeting notes"]))
        model.countryCode = "fr"

        model.suggest(selection(["meeting notes"]))

        #expect(model.countryCode == "fr")
        #expect(model.offeredSelection == nil)
    }
}
