import Testing
@testable import OpenASO

struct KeywordResearchDeletionTests {
    private let project = makeProject(name: "Next release")

    private func keywords(_ terms: [String], notes: String = "") -> [KeywordResearchKeywordSnapshot] {
        terms.map { makeKeyword(project: project, term: $0, notes: notes) }
    }

    @Test
    func deletingAProjectNamesWhatGetsLost() {
        let deletion = KeywordResearchDeletion.project(project, keywords: keywords(["one", "two"], notes: "Core"))
        #expect(deletion.title == "Delete “Next release”?")
        #expect(deletion.message == "Its 2 keywords and your notes will be deleted.")
        #expect(deletion.buttonTitle == "Delete Project")
        #expect(deletion.doneMessage == "“Next release” deleted")

        #expect(KeywordResearchDeletion.project(project, keywords: keywords(["one"])).message == "Its keyword will be deleted.")
        #expect(KeywordResearchDeletion.project(project, keywords: []).message == "It has no keywords.")
        #expect(
            KeywordResearchDeletion.project(project, keywords: nil).message
                == "Its keywords and your notes will be deleted."
        )
        #expect(
            KeywordResearchDeletion.project(makeProject(notes: "Ideas"), keywords: []).message
                == "Your notes will be deleted."
        )
    }

    @Test
    func removingOneKeywordNamesItsCountryAndDevice() {
        let deletion = KeywordResearchDeletion.keywords(keywords(["ai notetaker"], notes: "Core"), project: project)
        #expect(deletion.title == "Remove “ai notetaker”?")
        #expect(
            deletion.message
                == "It will no longer be in “Next release” for the United States, iPhone. Your note will be deleted."
        )
        #expect(deletion.buttonTitle == "Remove Keyword")
        #expect(deletion.doneMessage == "“ai notetaker” removed")
    }

    @Test
    func removingManyKeywordsNamesTheFirstOnes() {
        let deletion = KeywordResearchDeletion.keywords(
            keywords(["one", "two", "three", "four", "One", "five"]) + keywords(["six"], notes: "Core"), project: project
        )
        #expect(deletion.title == "Remove 7 keywords?")
        #expect(
            deletion.message
                == "“one”, “two”, “three”, and 3 more will no longer be in “Next release”. Your note will be deleted."
        )
        #expect(deletion.buttonTitle == "Remove 7 Keywords")
        #expect(deletion.doneMessage == "7 keywords removed")

        #expect(
            KeywordResearchDeletion.keywords(keywords(["one", "two"]), project: project).message
                == "“one” and “two” will no longer be in “Next release”."
        )
    }
}
