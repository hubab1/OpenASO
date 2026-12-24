import SwiftUI

/// The pages of the app that is selected in the sidebar. One instance shows
/// every app, so that the choices at the top stay.
struct AppDetailView: View {
    @Environment(AppServices.self) private var services

    let trackedApp: TrackedApp

    @State private var options = AppDetailOptions()
    @State private var refresh = AppDetailRefreshModel()
    @State private var transfer = AppDetailTransfer()

    var body: some View {
        let app = AppDetailRefreshAppSnapshot(trackedApp)
        let workspace = services.keywordWorkspaces.workspace(for: app.appStoreID)
        let keywordCount = services.keywordWorkspaces.keywordCounts[app.appStoreID] ?? 0

        VStack(spacing: 0) {
            AppDetailProblemRow(app: app, workspace: workspace, options: options, refresh: refresh)
            AppDetailPages(
                app: app,
                workspace: workspace,
                ratings: services.ratings.ratings(for: app.appStoreID),
                options: options,
                refresh: refresh
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .navigationTitle(app.name)
        .navigationSubtitle(keywordCount == 0 ? "No keywords yet" : DisplayText.count(keywordCount, "keyword"))
        .toolbar {
            AppDetailToolbar(app: app, options: options, refresh: refresh, transfer: transfer)
        }
        .addKeywordsSheet(to: app, workspace: workspace, options: options, refresh: refresh)
        .appDetailTransfer(transfer, app: app, refresh: refresh)
        .environment(options)
        .environment(refresh)
        .onChange(of: options.workspaceView, initial: true) { _, workspaceView in
            services.analyticsService.capture(.workspaceViewed(workspaceView))
        }
    }
}

private extension View {
    /// Shows "Add Keywords" when a button on the page or another page asks for it.
    func addKeywordsSheet(
        to app: AppDetailRefreshAppSnapshot, workspace: KeywordWorkspaceModel,
        options: AppDetailOptions, refresh: AppDetailRefreshModel
    ) -> some View {
        modifier(AddKeywordsPresentation(app: app, workspace: workspace, options: options, refresh: refresh))
    }
}

private struct AddKeywordsPresentation: ViewModifier {
    @Environment(MainNavigation.self) private var navigation

    let app: AppDetailRefreshAppSnapshot
    let workspace: KeywordWorkspaceModel
    @Bindable var options: AppDetailOptions
    let refresh: AppDetailRefreshModel

    @State private var didAdd = false

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $options.isAddingKeywords, onDismiss: {
                navigation.closeKeywordDraft(didAdd: didAdd)
                didAdd = false
            }) {
                AddKeywordsSheet(
                    app: app,
                    workspace: workspace,
                    refresh: refresh,
                    initialKeywords: navigation.keywordDraft?.keywords ?? [],
                    initialStorefrontCode: navigation.keywordDraft?.storefrontCode ?? options.storefrontCode
                ) {
                    didAdd = true
                }
            }
            .onChange(of: navigation.keywordDraft, initial: true) { _, draft in
                if draft != nil { options.isAddingKeywords = true }
            }
    }
}

/// What the last refresh of this app could not update, or why its keywords could not be read again.
private struct AppDetailProblemRow: View {
    @Environment(AppServices.self) private var services

    let app: AppDetailRefreshAppSnapshot
    let workspace: KeywordWorkspaceModel
    let options: AppDetailOptions
    let refresh: AppDetailRefreshModel

    var body: some View {
        Group {
            if let reason = refresh.problems[app.appStoreID]?.reason(on: options.workspaceView) {
                MessageRow(error: reason, action: .tryAgain(tryAgain)) {
                    refresh.closeProblem(ofApp: app.appStoreID)
                }
            } else if workspace.rows != nil, let loadError = workspace.loadError {
                MessageRow(.failed, loadError, action: .tryAgain { Task { await workspace.reload() } })
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

    private func tryAgain() {
        let failedKeywords = refresh.problems[app.appStoreID]?.keywords.keys
        let scope: AppDetailManualRefreshScope = if options.workspaceView == .keywords, let failedKeywords, !failedKeywords.isEmpty {
            .keywords(Set(failedKeywords))
        } else {
            .app
        }
        refresh.start(scope, appStoreID: app.appStoreID, workspace: options.workspaceView, services: services)
    }
}

/// Both pages stay once they were open, because building one anew takes much
/// longer than updating it. The one on screen covers the other.
private struct AppDetailPages: View {
    let app: AppDetailRefreshAppSnapshot
    let workspace: KeywordWorkspaceModel
    let ratings: AppRatingsModel
    let options: AppDetailOptions
    let refresh: AppDetailRefreshModel

    @Environment(AppServices.self) private var services
    @State private var hasShownRatings = false

    var body: some View {
        let showsRatings = options.workspaceView == .ratings

        ZStack {
            PausablePage(isActive: !showsRatings, content: AppKeywordsView(
                app: app,
                workspace: workspace,
                table: options.keywordTable(for: app.appStoreID),
                storefront: options.storefront,
                searchText: options.searchText,
                state: options.keywordState
            ))

            if showsRatings || hasShownRatings {
                PausablePage(isActive: showsRatings, content: AppRatingsView(
                    model: ratings,
                    bundleID: app.bundleID,
                    storefront: options.storefront,
                    finishedRefreshCount: refresh.finishedCount,
                    modelStore: services.backgroundModelStore
                ))
            }
        }
        .onChange(of: showsRatings) {
            hasShownRatings = true
        }
        .task(id: app.appStoreID) {
            // Its page then opens with numbers.
            if ratings.ratings == nil { await ratings.reload() }
        }
    }
}

/// A page that can be covered by another one. It ignores new content then.
private struct PausablePage<Content: View>: View {
    let isActive: Bool
    let content: Content

    var body: some View {
        PausableContent(isActive: isActive, content: content)
            .equatable()
            .background(.background)
            .environment(\.isCovered, !isActive)
            .allowsHitTesting(isActive)
            .accessibilityHidden(!isActive)
            .zIndex(isActive ? 1 : 0)
    }
}

private struct PausableContent<Content: View>: View, Equatable {
    let isActive: Bool
    let content: Content

    var body: some View { content }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        !lhs.isActive && !rhs.isActive
    }
}
