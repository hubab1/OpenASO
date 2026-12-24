import Testing
@testable import OpenASO

struct KeywordResearchKeywordsPlanTests {
    private let project = makeProject()

    private func plan(
        _ text: String,
        countries: Set<String> = ["us"],
        platform: AppPlatform = .iphone,
        notes: String = "",
        existing: [KeywordResearchKeywordSnapshot] = [],
        limit: Int = 500
    ) -> KeywordResearchKeywordsPlan {
        KeywordResearchKeywordsPlan(
            text: text, countries: countries, platform: platform, notes: notes, projectKeywords: existing, limit: limit
        )
    }

    @Test
    func everyKeywordIsAddedInEveryCountry() {
        let existing = [
            makeKeyword(project: project, term: "Meeting Notes"),
            makeKeyword(project: project, term: "meeting notes", storefront: "de", platform: .ipad)
        ]
        let plan = plan("meeting notes\nai notetaker, meeting notes", countries: ["us", "de"], notes: " Core ", existing: existing)

        #expect(plan.newKeywords.map(\.term) == ["meeting notes", "ai notetaker", "ai notetaker"])
        #expect(plan.newKeywords.map(\.storefront) == ["de", "de", "us"])
        #expect(plan.newKeywords.allSatisfy { $0.notes == "Core" && $0.platform == .iphone })
        #expect(plan.existingKeywords == [existing[0]])
        #expect(plan.addTitle == "Add 3 Keywords")
        #expect(plan.summary == "2 keywords × 2 countries = 4, 1 already in this project")
        #expect(plan.canAdd)
        #expect(plan.problem == nil)
    }

    @Test
    func theTextsFitTheNumbers() {
        let nothing = plan(" \n ")
        #expect(nothing.addTitle == "Add Keywords")
        #expect(nothing.summary == nil)
        #expect(nothing.problem == nil)
        #expect(!nothing.canAdd)

        let one = plan("meeting notes")
        #expect(one.addTitle == "Add 1 Keyword")
        #expect(one.summary == "1 keyword")

        let existing = [makeKeyword(project: project, term: "one"), makeKeyword(project: project, term: "two")]
        let known = plan("one, two", existing: existing)
        #expect(known.summary == "2 keywords, all already in this project")
        #expect(known.addTitle == "Add Keywords")
        #expect(!known.canAdd)
        #expect(known.onlyExistingKeyword == nil)
    }

    @Test
    func aCountryIsNeeded() {
        let plan = plan("meeting notes", countries: [])

        #expect(plan.problem == "Select at least one country.")
        #expect(!plan.canAdd)
    }

    @Test
    func longKeywordsCannotBeAdded() {
        let plan = plan("meeting notes\n" + String(repeating: "x", count: 201))

        #expect(plan.problem?.hasSuffix("is too long for a keyword. Put each keyword on its own line.") == true)
        #expect(!plan.canAdd)
    }

    @Test
    func theProjectCannotGetTooManyKeywords() {
        let existing = [makeKeyword(project: project, term: "one"), makeKeyword(project: project, term: "two")]

        // Known keywords need no room.
        #expect(plan("one, two, three", existing: existing, limit: 3).canAdd)
        #expect(
            plan("three, four", existing: existing, limit: 3).problem
                == "Only 1 more keyword will fit. A project can have up to 3."
        )
        #expect(plan("three, four, five, six, seven", existing: existing, limit: 3).problem?.hasPrefix("Only 1 more") == true)
    }

    @Test
    func aFullProjectSaysSoBeforeAnythingIsTyped() {
        let existing = [makeKeyword(project: project, term: "one"), makeKeyword(project: project, term: "two")]
        let full = "This project has 2 keywords, which is the maximum. Remove some, or start another project."

        #expect(plan("", existing: existing, limit: 2).problem == full)
        #expect(plan("three", existing: existing, limit: 2).problem == full)
        #expect(plan("one, two, three", existing: existing, limit: 2).problem == full)

        // The note of a keyword that is there can still change.
        let known = plan("one", notes: "Core", existing: existing, limit: 2)
        #expect(known.problem == nil)
        #expect(known.canReplaceNote)
    }

    @Test
    func aNewNoteCanReplaceTheOneOfAnExistingKeyword() throws {
        let keyword = makeKeyword(project: project, term: "ai notetaker", notes: "Already tracked")

        let plan = plan("AI Notetaker", notes: "Try again in spring", existing: [keyword])
        #expect(plan.onlyExistingKeyword == keyword)
        #expect(plan.summary == nil)
        #expect(!plan.canAdd)
        let replacement = try #require(plan.noteReplacement)
        #expect(replacement.queryKey == keyword.queryKey)
        #expect(replacement.term == "ai notetaker")
        #expect(replacement.notes == "Try again in spring")

        #expect(self.plan("ai notetaker", existing: [keyword]).noteReplacement == nil)
        #expect(self.plan("ai notetaker", notes: " Already tracked", existing: [keyword]).noteReplacement == nil)
        #expect(self.plan("ai notetaker, one", notes: "New", existing: [keyword]).noteReplacement == nil)
    }
}
