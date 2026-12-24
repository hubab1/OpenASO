import Foundation
import Testing
@testable import OpenASO

struct AddKeywordsPlanTests {
    @Test
    func theLineSaysWhatIsAdded() {
        let tracked = index(["meeting notes us", "meeting notes de", "voice memo us", "voice memo gb"])
        let plan = plan("standup notes\nsales call notes\nMeeting Notes", ["de", "us", "gb"], tracked)

        #expect(plan.summary == "3 keywords × 3 countries (US, DE, GB) = 9, 2 already tracked")
        #expect(plan.newCount == 7)
        #expect(plan.addTitle == "Add 7 Keywords")
        #expect(plan.canAdd)
    }

    @Test
    func theLineAsksForWhatIsMissing() {
        #expect(plan("", ["us"]).summary == "Type or paste keywords.")
        #expect(plan(" ,\n\t", []).summary == "Type or paste keywords.")
        #expect(plan("notes", []).summary == "Choose at least one country.")
        for plan in [plan("", ["us"]), plan("notes", [])] {
            #expect(!plan.canAdd)
            #expect(plan.addTitle == "Add Keywords")
        }
    }

    @Test
    func trackedKeywordsAreNotAddedAgain() {
        let tracked = index(["notes us", "memo us"])

        #expect(plan("NOTES", ["us"], tracked).summary == "1 keyword × 1 country (US) = 1, already tracked")
        #expect(plan("notes, memo", ["us"], tracked).summary == "2 keywords × 1 country (US) = 2, all already tracked")
        #expect(!plan("notes, memo", ["us"], tracked).canAdd)
        #expect(plan("notes, budget", ["us"], tracked).addTitle == "Add 1 Keyword")
        // The same keyword on another device is new.
        let onMac = AddKeywordsPlan(text: "notes", countries: ["us"], platform: .mac, tracked: tracked)
        #expect(onMac.newCount == 1)
    }

    @Test
    func fourCountriesHaveTheirCodeInTheLine() {
        let countries: Set<String> = ["us", "de", "gb", "ca", "fr", "it", "es", "jp", "br"]
        let tracked = index(["a us", "b us", "a de"])

        #expect(plan("notes", countries, tracked).summary == "1 keyword × 9 countries (US, DE, BR, CA and 5 more) = 9")
    }

    @Test
    func aKeywordThatIsTooLongStopsEverything() {
        let plan = plan("notes\n" + String(repeating: "long ", count: 50), ["us"])

        #expect(plan.lengthProblem?.contains("too long") == true)
        #expect(!plan.canAdd)
    }

    @Test
    func manyKeywordsAreCountedWhileTyping() {
        let countries = StorefrontCatalog.definitions.map(\.code)
        let tracked = index((0..<5_000).map { "keyword \($0) \(countries[$0 % countries.count])" })
        let text = (0..<300).map { "keyword \($0)" }.joined(separator: "\n")

        let clock = ContinuousClock()
        var plan = plan("", [])
        let duration = clock.measure {
            for _ in 0..<10 { plan = self.plan(text, Set(countries), tracked) }
        }

        #expect(plan.trackedCount == 300)
        #expect(plan.newCount == 300 * countries.count - 300)
        #expect(duration / 10 < .milliseconds(50))
    }

    @Test
    func theFirstCountryIsTheOneOfThePage() {
        let counts = ["de": 6, "gb": 9]

        #expect(AddKeywordsPlan.firstCountry(requested: "JP", counts: counts, region: "FR") == "jp")
        #expect(AddKeywordsPlan.firstCountry(requested: nil, counts: counts, region: "FR") == "gb")
        #expect(AddKeywordsPlan.firstCountry(requested: nil, counts: [:], region: "FR") == "fr")
        #expect(AddKeywordsPlan.firstCountry(requested: nil, counts: [:], region: "AQ") == "us")
        #expect(AddKeywordsPlan.firstCountry(requested: nil, counts: [:], region: nil) == "us")
    }

    // MARK: - Helpers

    private func plan(
        _ text: String, _ countries: Set<String>, _ tracked: TrackedKeywordIndex = TrackedKeywordIndex()
    ) -> AddKeywordsPlan {
        AddKeywordsPlan(text: text, countries: countries, platform: .iphone, tracked: tracked)
    }

    /// Each entry is a keyword and a country, such as "meeting notes us".
    private func index(_ entries: [String]) -> TrackedKeywordIndex {
        TrackedKeywordIndex(entries.map { entry in
            let term = String(entry.dropLast(3))
            let country = String(entry.suffix(2))
            return KeywordTrackSnapshot(
                identityKey: entry, appStoreID: 1, queryKey: entry, term: term, storefront: country, platform: .iphone,
                rankingAppCount: nil, lastRefreshAt: nil, notes: "", statusMessage: nil, createdAt: .now
            )
        })
    }
}
