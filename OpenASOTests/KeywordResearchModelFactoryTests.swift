import Foundation
import SwiftData
import Testing
@testable import OpenASO

@MainActor
struct KeywordResearchModelFactoryTests {
    private func makeServices() throws -> AppServices {
        AppServices.mocked(
            httpClient: PreviewHTTPClient(),
            modelContainer: try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true)
        )
    }

    private func makeProjectsModel(_ factory: KeywordResearchModelFactory) throws -> KeywordResearchProjectsModel {
        let name = "KeywordResearchModelFactoryTests.\(UUID().uuidString)"
        return factory.makeProjectsModel(defaults: try #require(UserDefaults(suiteName: name)))
    }

    /// The pages of all apps load again after such a mark, so small changes must not set it.
    @Test
    func changesInTheResearchPageDoNotReloadTheOtherPages() async throws {
        let services = try makeServices()
        let factory = try #require(KeywordResearchModelFactory(services: services))
        let projectsModel = try makeProjectsModel(factory)
        await projectsModel.load()
        let revision = services.backgroundModelStoreRevision

        let project = try await projectsModel.create(KeywordResearchProjectDraft(name: "Next release"))
        _ = try await projectsModel.update(project, with: KeywordResearchProjectDraft(id: project.id, name: "Spring"))
        let model = try #require(projectsModel.openProject)
        await model.load()
        try await model.add([
            KeywordResearchKeywordDraft(term: "meeting notes", storefront: "us", platform: .iphone)
        ])
        model.refresher.stop()
        let keyword = try #require(model.keywords.first)
        try await model.update(keyword, to: KeywordResearchKeywordDraft(
            term: "meeting notes", storefront: "us", platform: .iphone, notes: "Core"
        ))
        let removed = await model.remove([keyword.id])
        #expect(removed.map(\.notes) == ["Core"])
        await model.restore(removed)
        #expect(await projectsModel.delete(model.project) != nil)

        #expect(services.backgroundModelStoreRevision == revision)
    }

    @Test
    func projectCopyAdapterPersistsTrackAndMarksBackgroundStoreChanged() async throws {
        let services = try makeServices()
        let backgroundModelStore = try #require(services.backgroundModelStore)
        let factory = try #require(KeywordResearchModelFactory(services: services))
        let store = try #require(services.keywordResearchProjectStore)
        let project = try await store.createProject(name: "Copy Source", bundleID: "com.example.copy-target")
        let addition = try await store.addKeyword(
            to: project.revision, term: "focus timer", storefront: "us", platform: .iphone, notes: "Research note"
        )
        let keyword = addition.keyword

        let targetAppStoreID: Int64 = 8_765_432
        let targetCreatedAt = Date(timeIntervalSince1970: 1_700_000_000)
        try await backgroundModelStore.write { modelContext in
            let storeApp = StoreApp(
                appStoreID: targetAppStoreID,
                bundleID: "com.example.copy-target",
                name: "Copy Target",
                subtitle: "Target subtitle",
                sellerName: "Example Seller",
                iconURLString: nil,
                defaultPlatform: .iphone,
                lastMetadataRefreshAt: targetCreatedAt
            )
            let trackedApp = TrackedApp(
                appStoreID: targetAppStoreID,
                storeApp: storeApp,
                createdAt: targetCreatedAt
            )
            modelContext.insert(storeApp)
            modelContext.insert(trackedApp)
        }

        let revisionBeforeCopy = services.backgroundModelStoreRevision
        let copyModel = factory.makeProjectCopyModel(project: addition.project)
        await copyModel.load()
        #expect(copyModel.selectedAppStoreID == targetAppStoreID)
        await copyModel.load()

        let preview = try #require(copyModel.preview)
        let expectedIdentityKey = TrackedAppKeyword.makeIdentityKey(
            appStoreID: targetAppStoreID,
            term: keyword.term,
            storefront: keyword.storefront,
            platform: keyword.platform
        )
        #expect(preview.project == addition.project)
        #expect(preview.trackIdentityKeys == [expectedIdentityKey])
        #expect(preview.additions.count == 1)
        #expect(services.backgroundModelStoreRevision == revisionBeforeCopy)

        await copyModel.copy()

        let result = try #require(copyModel.result)
        #expect(result.insertedTrackIdentityKeys == [expectedIdentityKey])
        #expect(services.backgroundModelStoreRevision > revisionBeforeCopy)

        let persistedIdentityKeys = try await backgroundModelStore.read { modelContext in
            try modelContext.fetch(FetchDescriptor<TrackedAppKeyword>())
                .map(\.identityKey)
                .sorted()
        }
        #expect(persistedIdentityKeys == [expectedIdentityKey])

        // The check of the new keywords starts by itself.
        while copyModel.rankCheck == .running {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(services.backgroundModelStoreRevision > revisionBeforeCopy + 1)
    }
}
