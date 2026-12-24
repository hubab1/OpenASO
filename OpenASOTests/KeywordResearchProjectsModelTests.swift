import Foundation
import SwiftData
import Testing
@testable import OpenASO

@MainActor
struct KeywordResearchProjectsModelTests {
    private let container: ModelContainer
    private let store: KeywordResearchProjectStore
    private let defaults: UserDefaults
    private let requests = ControlledResearchRequests()

    init() throws {
        container = try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true)
        store = KeywordResearchProjectStore(
            backgroundModelStore: BackgroundModelStore(modelContainer: container), now: { testDate }
        )
        defaults = try #require(UserDefaults(suiteName: "KeywordResearchProjectsModelTests.\(UUID().uuidString)"))
    }

    private func makeModel() -> KeywordResearchProjectsModel {
        KeywordResearchProjectsModel(store: store, defaults: defaults) { [store, requests] project in
            KeywordResearchProjectDetailModel(
                project: project,
                store: store,
                refresher: KeywordResearchRefresher(dependencies: requests.dependencies),
                isPopularityConnected: { false },
                now: { testDate }
            )
        }
    }

    @Test
    func opensTheProjectThatChangedLastAndLaterTheLastOpenOne() async throws {
        let summer = try await store.createProject(name: "summer")
        for name in ["Next release", "Release 10", "Release 9"] { _ = try await store.createProject(name: name) }
        _ = try await store.addKeywords(
            [KeywordResearchKeywordDraft(term: "meeting notes", storefront: "us", platform: .iphone)],
            to: summer.generation
        )

        let model = makeModel()
        #expect(!model.hasLoaded)
        await model.load()
        #expect(model.hasLoaded)
        #expect(model.projects.map(\.name) == ["Next release", "Release 9", "Release 10", "summer"])
        #expect(model.openProject?.project.name == "summer")

        model.open(model.projects[1])
        let nextLaunch = makeModel()
        await nextLaunch.load()
        #expect(nextLaunch.openProject?.project.name == "Release 9")
    }

    @Test
    func aNewProjectOpensAndChangesShowEverywhere() async throws {
        let model = makeModel()
        await model.load()
        #expect(model.projects.isEmpty)
        #expect(model.openProject == nil)

        let draft = KeywordResearchProjectDraft(
            name: " Next release ", bundleID: " ", defaultStorefront: "GB", defaultPlatform: .ipad, notes: "Ideas"
        )
        let project = try await model.create(draft)
        #expect(project.id == draft.id)
        #expect(project.name == "Next release")
        #expect(project.bundleID == nil)
        #expect(project.defaultStorefront == "gb")
        #expect(model.projects == [project])
        #expect(model.openProject?.project == project)

        // Its keywords changed after the form was opened.
        _ = try await store.addKeywords(
            [KeywordResearchKeywordDraft(term: "meeting notes", storefront: "gb", platform: .ipad)],
            to: project.generation
        )
        var edit = KeywordResearchProjectDraft(project: project)
        edit.name = "Spring release"
        let updated = try await model.update(project, with: edit)
        #expect(updated.name == "Spring release")
        #expect(model.projects == [updated])
        #expect(model.openProject?.project == updated)
    }

    @Test
    func aProblemWithTheFormChangesNothing() async throws {
        let model = makeModel()
        await model.load()

        await #expect(throws: KeywordResearchProjectStoreError.invalidName) {
            try await model.create(KeywordResearchProjectDraft(name: " "))
        }
        #expect(model.projects.isEmpty)
        #expect(model.changeFailure == nil)
    }

    @Test
    func aDeletedProjectComesBackWithItsKeywords() async throws {
        for name in ["A", "B", "C"] { _ = try await store.createProject(name: name) }
        let model = makeModel()
        await model.load()
        let project = model.projects[1]
        _ = try await store.addKeywords(
            [KeywordResearchKeywordDraft(term: "meeting notes", storefront: "us", platform: .iphone, notes: "Core")],
            to: project.generation
        )
        model.open(project)

        let deleted = try #require(await model.delete(project))
        #expect(model.projects.map(\.name) == ["A", "C"])
        // The next one takes its place.
        #expect(model.openProject?.project.name == "C")

        await model.restore(deleted)
        #expect(model.projects.map(\.name) == ["A", "B", "C"])
        let openProject = try #require(model.openProject)
        #expect(openProject.project.id == project.id)
        await openProject.load()
        #expect(openProject.keywords.map(\.notes) == ["Core"])
        #expect(model.changeFailure == nil)
    }

    @Test
    func deletingTheOnlyProjectLeavesAnEmptyPage() async throws {
        let project = try await store.createProject(name: "A")
        let model = makeModel()
        await model.load()

        #expect(await model.delete(project) != nil)
        #expect(model.projects.isEmpty)
        #expect(model.openProject == nil)
        #expect(model.hasLoaded)

        // It is gone already.
        #expect(await model.delete(project) == nil)
        #expect(model.changeFailure == ErrorText("This project no longer exists."))
        model.closeChangeFailure()
        #expect(model.changeFailure == nil)
    }

    @Test
    func aRefreshGoesOnInAnotherProjectAndEndsWithADeletedOne() async throws {
        let first = try await store.createProject(name: "A")
        let second = try await store.createProject(name: "B")
        _ = try await store.addKeywords(
            [KeywordResearchKeywordDraft(term: "meeting notes", storefront: "us", platform: .iphone)],
            to: first.generation
        )
        let model = makeModel()
        await model.load()
        let firstModel = try #require(model.openProject)
        await firstModel.load()
        firstModel.refresh()
        firstModel.searchText = "notes"
        #expect(firstModel.refresher.isRunning)

        model.open(second)
        #expect(firstModel.refresher.isRunning)
        model.open(model.projects[0])
        #expect(model.openProject === firstModel)
        #expect(firstModel.searchText == "notes")

        // Deleted in another window.
        try await store.deleteProject(revision: firstModel.project.revision)
        await model.load()
        #expect(!firstModel.refresher.isRunning)
        #expect(model.openProject?.project.name == "B")
        try await eventually { requests.checks.count == 1 }
        requests.answerCheck("meeting notes", with: CancellationError())
    }

    @Test
    func theSortOrderIsTheSameInAllProjects() async throws {
        let first = try await store.createProject(name: "A")
        let second = try await store.createProject(name: "B")
        let model = makeModel()
        await model.load()

        model.openProject?.sortOrder = [KeywordResearchKeywordRow.byKeyword]
        model.open(second)
        #expect(model.openProject?.sortOrder == [KeywordResearchKeywordRow.byKeyword])
        model.openProject?.sortOrder = [KeywordResearchKeywordRow.byCheck]
        model.open(first)
        #expect(model.openProject?.sortOrder == [KeywordResearchKeywordRow.byCheck])
    }
}
