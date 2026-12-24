import Foundation
import Testing
@testable import OpenASO

@MainActor
struct KeywordResearchProjectFormTests {
    @Test
    func onlyTheNameIsNeeded() {
        #expect(KeywordResearchProjectFormProblems(KeywordResearchProjectDraft(name: "Next release")).isEmpty)

        let problems = KeywordResearchProjectFormProblems(KeywordResearchProjectDraft(name: "  "))
        #expect(problems.name == "Enter a name.")
        #expect(problems.bundleID == nil)
        #expect(problems.notes == nil)
    }

    @Test(arguments: ["", "com.example.app", " com.example.app ", "com.example.My-App_2"])
    func aBundleIDIsOptionalAndMayHaveSpacesAround(bundleID: String) {
        let draft = KeywordResearchProjectDraft(name: "Next release", bundleID: bundleID)

        #expect(KeywordResearchProjectFormProblems(draft).isEmpty)
    }

    @Test(arguments: [
        ("My App", "Use only letters, numbers, dots and hyphens."),
        ("com.example/app", "Use only letters, numbers, dots and hyphens."),
        ("com.beispiel.müsli", "Use only letters, numbers, dots and hyphens."),
        (String(repeating: "a", count: 256), "This bundle ID is too long."),
    ])
    func anImpossibleBundleIDIsExplained(bundleID: String, problem: String) {
        let draft = KeywordResearchProjectDraft(name: "Next release", bundleID: bundleID)

        #expect(KeywordResearchProjectFormProblems(draft).bundleID == problem)
        #expect(!KeywordResearchProjectFormProblems(draft).isEmpty)
    }

    @Test
    func whatPassesTheFormAlsoPassesTheStore() async throws {
        let container = try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true)
        let store = KeywordResearchProjectStore(backgroundModelStore: BackgroundModelStore(modelContainer: container))
        // An umlaut takes two bytes, and the store counts bytes.
        for (count, isValid) in [(100, true), (101, false)] {
            let draft = KeywordResearchProjectDraft(name: String(repeating: "ä", count: count))

            let project = try? await store.createProject(name: draft.name)
            #expect(KeywordResearchProjectFormProblems(draft).isEmpty == isValid)
            #expect((project != nil) == isValid)
        }
        for (count, isValid) in [(5_000, true), (5_001, false)] {
            let draft = KeywordResearchProjectDraft(name: "Next release", notes: String(repeating: "ä", count: count))

            let project = try? await store.createProject(name: draft.name, notes: draft.notes)
            #expect((KeywordResearchProjectFormProblems(draft).notes == nil) == isValid)
            #expect((project != nil) == isValid)
        }
    }
}
