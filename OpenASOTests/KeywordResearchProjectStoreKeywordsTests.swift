import Foundation
import SwiftData
import Testing
@testable import OpenASO

@MainActor
struct KeywordResearchProjectStoreKeywordsTests {
    private let container: ModelContainer
    private let modelStore: BackgroundModelStore

    init() throws {
        container = try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true)
        modelStore = BackgroundModelStore(modelContainer: container)
    }

    private func makeStore(now: Date = testDate, limit: Int = 500) -> KeywordResearchProjectStore {
        KeywordResearchProjectStore(backgroundModelStore: modelStore, now: { now }, keywordLimitPerProject: limit)
    }

    private func draft(
        _ term: String, _ country: String = "us", _ platform: AppPlatform = .iphone, notes: String = ""
    ) -> KeywordResearchKeywordDraft {
        KeywordResearchKeywordDraft(term: term, storefront: country, platform: platform, notes: notes)
    }

    private func countOfKeywordsAndQueries() async throws -> [Int] {
        try await modelStore.read { modelContext in
            [
                try modelContext.fetchCount(FetchDescriptor<KeywordResearchKeyword>()),
                try modelContext.fetchCount(FetchDescriptor<KeywordQuery>()),
            ]
        }
    }

    // MARK: Add

    @Test
    func addsManyKeywordsAtOnceAndSkipsTheOnesThatAreThere() async throws {
        let store = makeStore()
        let project = try await store.createProject(name: "Next release")
        let first = try await store.addKeywords([draft("meeting notes", notes: "Core")], to: project.generation)

        let addition = try await store.addKeywords([
            draft("  ai notetaker  ", "US", notes: "New"),
            draft("Meeting Notes", notes: "Must not replace the old note"),
            draft("AI Notetaker", notes: "The same keyword again"),
            draft("meeting notes", "de"),
            draft("meeting notes", "us", .ipad),
        ], to: project.generation)

        #expect(addition.added.map(\.term) == ["ai notetaker", "meeting notes", "meeting notes"])
        #expect(addition.added.map(\.storefront) == ["us", "de", "us"])
        #expect(addition.added.map(\.platform) == [.iphone, .iphone, .ipad])
        #expect(addition.added.map(\.notes) == ["New", "", ""])
        #expect(addition.existing == first.added)
        #expect(addition.project.updatedAt > first.project.updatedAt)
        #expect(try await countOfKeywordsAndQueries() == [4, 4])
        #expect(try await store.loadContents(of: project.generation).project == addition.project)
    }

    @Test
    func addingOnlyKnownKeywordsDoesNotChangeTheProject() async throws {
        let store = makeStore()
        let project = try await store.createProject(name: "Next release")
        let first = try await store.addKeywords([draft("meeting notes")], to: project.generation)

        let second = try await store.addKeywords([draft("meeting notes")], to: project.generation)

        #expect(second.added.isEmpty)
        #expect(second.project == first.project)
    }

    @Test
    func addsNothingWhenOneKeywordIsNotPossible() async throws {
        let store = makeStore(limit: 2)
        let project = try await store.createProject(name: "Next release")

        await #expect(throws: KeywordResearchProjectStoreError.invalidTerm) {
            try await store.addKeywords([draft("meeting notes"), draft("  ")], to: project.generation)
        }
        await #expect(throws: KeywordResearchProjectStoreError.keywordLimitReached(projectID: project.id, maximum: 2)) {
            try await store.addKeywords([draft("one"), draft("two"), draft("three")], to: project.generation)
        }

        #expect(try await countOfKeywordsAndQueries() == [0, 0])
        #expect(try await store.loadProject(generation: project.generation) == project)
    }

    // MARK: Change

    @Test
    func aNewNoteKeepsTheKeywordAndItsDate() async throws {
        let project = try await makeStore().createProject(name: "Next release")
        let addition = try await makeStore().addKeywords([draft("ai notetaker", notes: "Core")], to: project.generation)
        let keyword = try #require(addition.added.first)

        let change = try await makeStore(now: testDate.addingTimeInterval(60)).updateKeyword(
            keyword.generation, in: project.generation, to: draft("ai notetaker", notes: "Already tracked")
        )

        #expect(change.keyword.generation == keyword.generation)
        #expect(change.keyword.notes == "Already tracked")
        #expect(change.keyword.createdAt == keyword.createdAt)
        #expect(change.keyword.updatedAt == testDate.addingTimeInterval(60))
        #expect(change.project.updatedAt == testDate.addingTimeInterval(60))
    }

    @Test
    func anotherCountryMakesItAnotherKeywordWithTheSameDate() async throws {
        let project = try await makeStore().createProject(name: "Next release")
        let addition = try await makeStore().addKeywords([draft("ai notetaker", notes: "Core")], to: project.generation)
        let keyword = try #require(addition.added.first)

        let store = makeStore(now: testDate.addingTimeInterval(60))
        let change = try await store.updateKeyword(
            keyword.generation, in: project.generation, to: draft("ai notetaker", "de", notes: "Core")
        )

        #expect(change.keyword.id != keyword.id)
        #expect(change.keyword.storefront == "de")
        #expect(change.keyword.createdAt == keyword.createdAt)
        #expect(try await store.loadContents(of: project.generation).keywords == [change.keyword])
        await #expect(throws: KeywordResearchProjectStoreError.keywordNotFound(keyword.id)) {
            try await store.updateKeyword(keyword.generation, in: project.generation, to: draft("ai notetaker"))
        }
    }

    @Test
    func aKeywordCannotBecomeOneThatIsThere() async throws {
        let store = makeStore()
        let project = try await store.createProject(name: "Next release")
        let addition = try await store.addKeywords([draft("one"), draft("two")], to: project.generation)

        await #expect(throws: KeywordResearchProjectStoreError.keywordExists(addition.added[1].id)) {
            try await store.updateKeyword(addition.added[0].generation, in: project.generation, to: draft("TWO"))
        }
        #expect(try await store.loadContents(of: project.generation).keywords.count == 2)
    }

    // MARK: Remove and restore

    @Test
    func removedKeywordsComeBackWithTheirNotesAndDates() async throws {
        let project = try await makeStore().createProject(name: "Next release")
        let addition = try await makeStore().addKeywords(
            [draft("one", notes: "Core"), draft("two"), draft("three")], to: project.generation
        )
        let store = makeStore(now: testDate.addingTimeInterval(60))
        let missing = KeywordResearchKeywordGeneration(id: UUID(), incarnationID: UUID())

        let removal = try await store.removeKeywords(
            [addition.added[0].generation, addition.added[1].generation, missing], from: project.generation
        )
        #expect(Set(removal.removed) == Set(addition.added[0...1]))
        #expect(removal.project.updatedAt == testDate.addingTimeInterval(60))
        #expect(try await store.loadContents(of: project.generation).keywords == [addition.added[2]])

        // One of them comes back in another way first.
        let again = try await store.addKeywords([draft("two", notes: "Typed again")], to: project.generation)
        let restoration = try await store.restoreKeywords(removal.removed, to: project.generation)

        let restored = try #require(restoration.added.first)
        #expect(restoration.added.count == 1)
        #expect(restored.id == addition.added[0].id)
        #expect(restored.notes == "Core")
        #expect(restored.createdAt == testDate)
        #expect(restored.updatedAt == testDate)
        #expect(restored.incarnationID != addition.added[0].incarnationID)
        #expect(restoration.existing == again.added)
        #expect(try await countOfKeywordsAndQueries() == [3, 3])
    }

    @Test
    func aDeletedProjectComesBackWithEverything() async throws {
        let store = makeStore()
        let created = try await store.createProject(
            name: "Next release", bundleID: "com.example.app", defaultStorefront: "gb", defaultPlatform: .mac,
            notes: "Ideas for spring"
        )
        let addition = try await store.addKeywords(
            [draft("one", notes: "Core"), draft("two", "de", .ipad)], to: created.generation
        )

        let deleted = try await store.deleteProject(revision: addition.project.revision)
        #expect(deleted.project == addition.project)
        #expect(Set(deleted.keywords) == Set(addition.added))
        #expect(try await store.listProjects().isEmpty)

        let restored = try await store.restoreProject(deleted)
        #expect(restored.id == created.id)
        #expect(restored.generation != created.generation)
        #expect(restored.name == "Next release")
        #expect(restored.bundleID == "com.example.app")
        #expect(restored.defaultStorefront == "gb")
        #expect(restored.defaultPlatform == .mac)
        #expect(restored.notes == "Ideas for spring")
        #expect(restored.createdAt == created.createdAt)
        #expect(restored.updatedAt == addition.project.updatedAt)

        let keywords = try await store.loadContents(of: restored.generation).keywords
        #expect(Set(keywords.map(\.id)) == Set(addition.added.map(\.id)))
        #expect(Set(keywords.map(\.notes)) == ["Core", ""])
        #expect(Set(keywords.map(\.queryKey)) == Set(addition.added.map(\.queryKey)))

        // A second undo changes nothing.
        #expect(try await store.restoreProject(deleted) == restored)
        #expect(try await countOfKeywordsAndQueries() == [2, 2])
    }

    // MARK: Results

    @Test
    func theContentsHaveTheResultsOfAllKeywords() async throws {
        let store = makeStore()
        let project = try await store.createProject(name: "Next release")
        let addition = try await store.addKeywords([draft("one"), draft("two")], to: project.generation)
        let queryKey = addition.added[0].queryKey
        try await modelStore.write { modelContext in
            modelContext.insert(KeywordDailyMetric(
                queryKey: queryKey, keyword: "one", storefront: "us", platform: .iphone,
                popularityScore: 55, difficultyScore: nil, source: .appleAdsPopularity, updatedAt: testDate
            ))
        }

        let contents = try await store.loadContents(of: project.generation)

        #expect(contents.project == addition.project)
        #expect(contents.results == [queryKey: KeywordResearchResults(popularity: 55, popularityUpdatedAt: testDate)])
        #expect(try await store.loadResults(for: addition.added.map(\.queryKey)) == contents.results)
    }
}
