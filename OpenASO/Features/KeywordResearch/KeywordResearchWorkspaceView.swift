import SwiftUI

/// The page "Keyword Research". It needs services that are missing when the
/// app could not open its data.
struct KeywordResearchWorkspaceLauncher: View {
    @Environment(AppServices.self) private var services

    let detailModelCache: KeywordResearchProjectDetailModelCache

    var body: some View {
        Group {
            if let projectsModel = detailModelCache.projectsModel(services: services) {
                KeywordResearchWorkspaceView(projectsModel: projectsModel)
            } else {
                ContentUnavailableView(
                    "Keyword Research Is Not Available",
                    systemImage: "exclamationmark.triangle",
                    description: Text("OpenASO could not open its data. Quit the app and open it again.")
                )
            }
        }
        .navigationTitle("Keyword Research")
        .navigationSubtitle("Try keywords before you track them")
    }
}

/// Shows the open project and owns the sheets and questions of the page.
struct KeywordResearchWorkspaceView: View {
    private enum Sheet {
        case project(ProjectEditorContext)
        case addKeywords(KeywordResearchProjectDetailModel)
        case editKeyword(KeywordResearchKeywordSnapshot, KeywordResearchProjectDetailModel)
        case rankingApps(KeywordResearchKeywordSnapshot, KeywordResearchProjectDetailModel)
        case copyKeywords(Set<UUID>, appStoreID: Int64, KeywordResearchProjectDetailModel)
    }

    @Environment(AppServices.self) private var services
    @Environment(MainNavigation.self) private var navigation
    @Environment(UndoOffer.self) private var undoOffer
    @Environment(\.undoManager) private var undoManager
    @Environment(\.openSettings) private var openSettings
    @Environment(\.appearsActive) private var isWindowActive

    let projectsModel: KeywordResearchProjectsModel

    @State private var sheet: Sheet?
    @State private var deletion: KeywordResearchDeletion?
    @State private var apps: [KeywordResearchCopyApp] = []

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .toolbar {
                if let model = projectsModel.openProject {
                    KeywordResearchToolbar(model: model, perform: perform)
                }
            }
            .focusedSceneValue(\.pageRefresh, pageRefresh)
            .task(id: services.backgroundModelStoreRevision) { await load() }
            .onChange(of: isWindowActive) {
                // Another window can have changed the projects.
                if isWindowActive { Task { await load() } }
            }
            .onChange(of: services.hasAppleAdsPopularityConnection) {
                // Someone has just connected Apple Ads to see popularity.
                if services.hasAppleAdsPopularityConnection { projectsModel.openProject?.getMissingPopularity() }
            }
            .sheet(isPresented: $sheet.isPresent()) { sheetContent }
            .confirmationDialog(
                deletion?.title ?? "",
                isPresented: $deletion.isPresent(),
                titleVisibility: .visible,
                presenting: deletion
            ) { deletion in
                Button(deletion.buttonTitle, role: .destructive) { delete(deletion) }
                Button("Cancel", role: .cancel) {}
            } message: { deletion in
                Text(deletion.message)
            }
    }

    @ViewBuilder
    private var content: some View {
        if let model = projectsModel.openProject {
            KeywordResearchProjectView(
                projectsModel: projectsModel,
                model: model,
                apps: orderedApps,
                perform: perform
            )
        } else if projectsModel.hasLoaded {
            VStack(spacing: 0) {
                // The last project could not be brought back.
                if let failure = projectsModel.changeFailure {
                    MessageRow(error: failure, close: projectsModel.closeChangeFailure)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                    Divider()
                }
                ContentUnavailableView {
                    Label("No Projects Yet", systemImage: "lightbulb")
                } description: {
                    Text("Collect keyword ideas, see how popular they are and which apps already rank for them.")
                } actions: {
                    Button("New Project…") { perform(.newProject) }
                        .buttonStyle(.borderedProminent)
                }
                .frame(maxHeight: .infinity)
            }
        } else if let failure = projectsModel.loadFailure {
            KeywordResearchLoadFailureView("Projects Could Not Be Opened", error: failure, tryAgain: load)
        } else {
            DelayedProgressView(title: "Loading projects…")
        }
    }

    /// For the menu bar. Nil when there is nothing to check.
    private var pageRefresh: PageRefreshAction? {
        guard let model = projectsModel.openProject, !model.keywords.isEmpty else { return nil }
        return PageRefreshAction(isRunning: model.refresher.isRunning) {
            perform(.refreshAll)
        } stop: {
            model.refresher.stop()
        }
    }

    private func load() async {
        await projectsModel.load()
        // A project that has just opened loads by itself.
        if let model = projectsModel.openProject, model.hasLoaded { await model.load() }
        if let store = services.backgroundModelStore, let apps = try? await store.read(KeywordResearchCopyApp.load) {
            self.apps = apps
        }
    }

    /// The app that was open last comes first.
    private var orderedApps: [KeywordResearchCopyApp] {
        let lastID = navigation.selectedApp?.appStoreID
        return apps.filter { $0.appStoreID == lastID } + apps.filter { $0.appStoreID != lastID }
    }

    // MARK: Commands

    private func perform(_ command: KeywordResearchCommand) {
        let model = projectsModel.openProject
        switch command {
        case .newProject:
            sheet = .project(.create())
        case .openProject(let project):
            projectsModel.open(project)
        case .editProject:
            if let model { sheet = .project(.edit(model.project)) }
        case .deleteProject:
            if let model { deletion = .project(model.project, keywords: model.hasLoaded ? model.keywords : nil) }
        case .addKeywords:
            if let model { sheet = .addKeywords(model) }
        case .editKeyword(let keyword):
            if let model { sheet = .editKeyword(keyword, model) }
        case .removeKeywords(let ids):
            guard let model else { return }
            let keywords = model.sortedKeywords(ids)
            if !keywords.isEmpty { deletion = .keywords(keywords, project: model.project) }
        case .toggleTicks(let ids):
            model?.toggleTicks(of: ids)
        case .refreshAll:
            model?.refresh()
        case .refresh(let ids):
            model?.refresh(ids)
        case .refreshFailedKeywords:
            model?.refreshFailedKeywords()
        case .showRankingApps(let keyword):
            if let model { sheet = .rankingApps(keyword, model) }
        case .copyKeywords(let ids, let appStoreID):
            if let model { sheet = .copyKeywords(ids, appStoreID: appStoreID, model) }
        case .connectAppleAds:
            services.settingsStore.requestSettingsFocus(
                services.appleAdsWebSessionStore.requiresReconnect ? .webSession : .appleAds
            )
            openSettings()
        }
    }

    private func delete(_ deletion: KeywordResearchDeletion) {
        let model = projectsModel.openProject
        Task {
            switch deletion {
            case .project(let project, _):
                guard let deleted = await projectsModel.delete(project) else { return }
                undoOffer.show(deletion.doneMessage, undoManager: undoManager) {
                    Task { await projectsModel.restore(deleted) }
                }
            case .keywords(let keywords, _):
                guard let model else { return }
                let removed = await model.remove(Set(keywords.map(\.id)))
                guard !removed.isEmpty else { return }
                undoOffer.show(deletion.doneMessage, undoManager: undoManager) {
                    projectsModel.open(model.project)
                    Task { await projectsModel.openProject?.restore(removed) }
                }
            }
        }
    }

    // MARK: Sheets

    @ViewBuilder
    private var sheetContent: some View {
        switch sheet {
        case .project(let context):
            KeywordResearchProjectEditorSheet(
                context: context,
                storefronts: (try? services.storefrontCatalog.bundledStorefronts()) ?? [],
                save: save
            )
        case .addKeywords(let model):
            KeywordResearchAddKeywordsSheet(model: model)
        case .editKeyword(let keyword, let model):
            KeywordResearchEditKeywordSheet(keyword: keyword, model: model)
        case .rankingApps(let keyword, let model):
            KeywordRankingListSheet(
                keyword: keyword.term, storefrontCode: keyword.storefront, platform: keyword.platform
            )
            // The sheet can check the keyword.
            .onDisappear { Task { await model.loadResults(of: [keyword]) } }
        case .copyKeywords(let ids, let appStoreID, let model):
            if let factory = KeywordResearchModelFactory(services: services) {
                KeywordResearchProjectCopySheet(
                    model: factory.makeProjectCopyModel(
                        project: model.project, keywordIDs: ids, preferredAppStoreID: appStoreID
                    ),
                    reconcileProject: { project in
                        model.update(project)
                        return true
                    }
                )
            }
        case nil:
            EmptyView()
        }
    }

    private func save(
        _ context: ProjectEditorContext,
        _ draft: KeywordResearchProjectDraft
    ) async -> ProjectEditorOutcome {
        do {
            let project = if let project = context.project {
                try await projectsModel.update(project, with: draft)
            } else {
                try await projectsModel.create(draft)
            }
            return ProjectEditorOutcome(project: project, error: nil)
        } catch {
            return ProjectEditorOutcome(project: nil, error: .presenting(error))
        }
    }
}

/// The page when nothing could be loaded.
struct KeywordResearchLoadFailureView: View {
    private let title: String
    private let error: ErrorText
    private let tryAgain: @MainActor () async -> Void

    init(_ title: String, error: ErrorText, tryAgain: @escaping @MainActor () async -> Void) {
        self.title = title
        self.error = error
        self.tryAgain = tryAgain
    }

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: "exclamationmark.triangle")
        } description: {
            Text(error.message)
            if let details = error.details { Text(details).captionText() }
        } actions: {
            Button("Try Again") { Task { await tryAgain() } }
        }
    }
}

extension Binding {
    /// Whether there is a value. Setting it to false removes the value.
    func isPresent<Wrapped: Sendable>() -> Binding<Bool> where Value == Wrapped? {
        Binding<Bool> {
            wrappedValue != nil
        } set: { isPresent in
            if !isPresent { wrappedValue = nil }
        }
    }
}

struct KeywordResearchStatusRow: View {
    let title: String
    let message: String
    let systemImage: String
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: systemImage)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button(actionTitle, action: action)
                .controlSize(.small)
        }
        .padding(10)
    }
}
