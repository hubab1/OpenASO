import Foundation
import Testing
@testable import OpenASO

struct KeywordResearchKeywordRowTests {
    private typealias Row = KeywordResearchKeywordRow

    private let project = makeProject()

    private func row(
        _ term: String,
        _ country: String = "us",
        notes: String = "",
        popularity: Int? = nil,
        hoursSinceCheck: Double? = nil,
        apps: [String] = [],
        checkState: Row.CheckState? = nil
    ) -> Row {
        Row(
            keyword: makeKeyword(project: project, term: term, storefront: country, notes: notes),
            results: KeywordResearchResults(
                checkedAt: hoursSinceCheck.map { testDate.addingTimeInterval(-$0 * 3_600) },
                topApps: apps.enumerated().map { .init(appStoreID: Int64($0 + 1), name: $1, iconURLString: nil) },
                popularity: popularity
            ),
            checkState: checkState
        )
    }

    private func terms(_ rows: [Row], by comparator: Row.Comparator, _ order: SortOrder) -> [String] {
        var comparator = comparator
        comparator.order = order
        return Row.sorted(rows, by: [comparator]).map(\.keyword.term)
    }

    @Test
    func theMostPopularKeywordsComeFirst() {
        let rows = [row("b"), row("c", popularity: 20), row("a"), row("d", popularity: 78)]

        #expect(Row.sorted(rows, by: Row.defaultSortOrder).map(\.keyword.term) == ["d", "c", "a", "b"])
    }

    @Test
    func missingValuesAreAtTheEndInBothDirections() {
        let rows = [
            row("nothing"),
            row("old", popularity: 20, hoursSinceCheck: 30, apps: ["Zoom"]),
            row("new", popularity: 78, hoursSinceCheck: 1, apps: ["asana", "Zoom"])
        ]

        #expect(terms(rows, by: Row.byPopularity, .forward) == ["old", "new", "nothing"])
        #expect(terms(rows, by: Row.byPopularity, .reverse) == ["new", "old", "nothing"])
        #expect(terms(rows, by: Row.byCheck, .forward) == ["old", "new", "nothing"])
        #expect(terms(rows, by: Row.byCheck, .reverse) == ["new", "old", "nothing"])
        #expect(terms(rows, by: Row.byFirstApp, .forward) == ["new", "old", "nothing"])
        #expect(terms(rows, by: Row.byFirstApp, .reverse) == ["old", "new", "nothing"])
    }

    @Test
    func equalRowsKeepOneOrder() {
        let rows = [row("notes", "us"), row("notes", "de"), row("Meeting 10"), row("meeting 9")]

        for order in [rows, rows.reversed()] {
            #expect(Row.sorted(order, by: Row.defaultSortOrder).map(\.keyword.term) == ["meeting 9", "Meeting 10", "notes", "notes"])
            #expect(Row.sorted(order, by: Row.defaultSortOrder).map(\.countryName).suffix(2) == ["Germany", "United States"])
        }
    }

    @Test
    func theSearchLooksAtKeywordsAndNotes() {
        let keyword = row("ai notetaker", "de", notes: "Already tracked")

        #expect(keyword.matches(searchText: "", country: nil))
        #expect(keyword.matches(searchText: " NOTE ", country: nil))
        #expect(keyword.matches(searchText: "tracked", country: "de"))
        #expect(!keyword.matches(searchText: "tracked", country: "us"))
        #expect(!keyword.matches(searchText: "voice", country: nil))
    }

    // MARK: VoiceOver

    @Test
    func voiceOverSaysWhatIsKnown() {
        #expect(
            row("voice memos").accessibilityLabel(isTicked: false)
                == "voice memos, United States, iPhone, no popularity, not checked yet"
        )
        #expect(
            row("ai notetaker", "de", notes: "Core", popularity: 55, hoursSinceCheck: 0, apps: ["Otter", "Granola"])
                .accessibilityLabel(isTicked: true)
                == "ticked, ai notetaker, Germany, iPhone, popularity 55, first app Otter, "
                + "checked \(DisplayText.moment(testDate)), note Core"
        )
        #expect(row("notes", hoursSinceCheck: 0).accessibilityLabel(isTicked: false).contains(", no apps found, checked "))
    }

    @Test(arguments: [
        (KeywordResearchKeywordRow.CheckState.waiting, "waiting for its check"),
        (.checking, "checking"),
        (.failed("The App Store didn't send results."), "check failed, The App Store didn't send results.")
    ])
    func voiceOverSaysWhatHappensToACheck(state: KeywordResearchKeywordRow.CheckState, text: String) {
        let row = row("notes", popularity: 8, hoursSinceCheck: 2, apps: ["Zoom"], checkState: state)

        #expect(
            row.accessibilityLabel(isTicked: false)
                == "notes, United States, iPhone, popularity 8, first app Zoom, \(text)"
        )
    }
}
