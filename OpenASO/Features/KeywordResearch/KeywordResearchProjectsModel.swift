import Foundation
import Observation

/// All research projects and the open one. It stays while another page is open.
@MainActor
@Observable
final class KeywordResearchProjectsModel {
    /// From A to Z.
    private(set) var projects: [KeywordResearchProjectSnapshot] = []
    private(set) var openProject: KeywordResearchProjectDetailModel?
    private(set) var hasLoaded = false
    private(set) var loadFailure: ErrorText?
    /// Why a project could not be deleted or brought back.
    private(set) var changeFailure: ErrorText?

    @ObservationIgnored private let store: KeywordResearchProjectStore
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let makeDetailModel: (KeywordResearchProjectSnapshot) -> KeywordResearchProjectDetailModel
    /// Keeps the refresh, the search, and the ticks of projects that are not open.
    @ObservationIgnored private var detailModels: [KeywordResearchProjectGeneration: KeywordResearchProjectDetailModel] = [:]
    @ObservationIgnored private var changeCount = 0

    private static let lastProjectKey = "keywordResearch.lastProjectID"

    init(
        store: KeywordResearchProjectStore,
        defaults: UserDefaults = .openASOShared,
        makeDetailModel: @escaping (KeywordResearchProjectSnapshot) -> KeywordResearchProjectDetailModel
    ) {
        self.store = store
        self.defaults = defaults
        self.makeDetailModel = makeDetailModel
    }

    /// Loads the projects, and loads them again after changes elsewhere.
    func load() async {
        let changeCount = changeCount
        do {
            let projects = try await store.listProjects(limit: KeywordResearchProjectStore.maximumPageLimit)
            // A project may have come or gone since then.
            guard changeCount == self.changeCount else { return await load() }
            hasLoaded = true
            loadFailure = nil
            show(projects)
        } catch {
            if !Task.isCancelled { loadFailure = .research(error) }
        }
    }

    func open(_ project: KeywordResearchProjectSnapshot) {
        let model = detailModels[project.generation] ?? makeDetailModel(project)
        detailModels[project.generation] = model
        if let openProject, openProject !== model {
            model.sortOrder = openProject.sortOrder
        }
        openProject = model
        defaults.set(project.id.uuidString, forKey: Self.lastProjectKey)
    }

    // MARK: Changes

    func create(_ draft: KeywordResearchProjectDraft) async throws -> KeywordResearchProjectSnapshot {
        let project = try await store.createProject(
            id: draft.id,
            name: draft.name,
            bundleID: draft.bundleID,
            defaultStorefront: draft.defaultStorefront,
            defaultPlatform: draft.defaultPlatform,
            notes: draft.notes
        )
        add(project)
        return project
    }

    func update(
        _ project: KeywordResearchProjectSnapshot,
        with draft: KeywordResearchProjectDraft
    ) async throws -> KeywordResearchProjectSnapshot {
        // Its keywords may have changed since the form was opened.
        let current = try await store.loadProject(generation: project.generation)
        let updated = try await store.updateProject(
            revision: current.revision,
            name: draft.name,
            bundleID: draft.bundleID,
            defaultStorefront: draft.defaultStorefront,
            defaultPlatform: draft.defaultPlatform,
            notes: draft.notes
        )
        changeCount += 1
        show(projects.filter { $0.id != updated.id } + [updated])
        return updated
    }

    /// Deletes a project and returns it for `restore`. Nil after a failure.
    func delete(_ project: KeywordResearchProjectSnapshot) async -> KeywordResearchDeletedProject? {
        do {
            let current = try await store.loadProject(generation: project.generation)
            let deleted = try await store.deleteProject(revision: current.revision)
            changeCount += 1
            changeFailure = nil
            show(projects.filter { $0.id != project.id })
            return deleted
        } catch {
            changeFailure = .research(error)
            return nil
        }
    }

    func restore(_ deleted: KeywordResearchDeletedProject) async {
        do {
            add(try await store.restoreProject(deleted))
            changeFailure = nil
        } catch {
            changeFailure = .research(error)
        }
    }

    func closeChangeFailure() {
        changeFailure = nil
    }

    // MARK: List

    private func add(_ project: KeywordResearchProjectSnapshot) {
        changeCount += 1
        show(projects.filter { $0.id != project.id } + [project])
        open(project)
    }

    private func show(_ projects: [KeywordResearchProjectSnapshot]) {
        let oldIndex = openProject.flatMap { model in
            self.projects.firstIndex { $0.generation == model.project.generation }
        }
        self.projects = projects.sorted { first, second in
            switch first.name.localizedStandardCompare(second.name) {
            case .orderedAscending: true
            case .orderedDescending: false
            case .orderedSame: first.createdAt < second.createdAt
            }
        }

        let generations = Set(projects.map(\.generation))
        for (generation, model) in detailModels where !generations.contains(generation) {
            model.refresher.stop()
            detailModels[generation] = nil
        }
        for project in projects {
            detailModels[project.generation]?.update(project)
        }

        if let openProject, generations.contains(openProject.project.generation) { return }
        openProject = nil
        let lastID = defaults.string(forKey: Self.lastProjectKey)
        if let next = self.projects.first(where: { $0.id.uuidString == lastID })
            ?? oldIndex.flatMap(neighbour(at:))
            ?? self.projects.max(by: { $0.updatedAt < $1.updatedAt }) {
            open(next)
        }
    }

    /// The project that takes the place of a deleted one.
    private func neighbour(at index: Int) -> KeywordResearchProjectSnapshot? {
        projects.isEmpty ? nil : projects[min(index, projects.count - 1)]
    }
}
