import SwiftUI

/// The pages of the app that is selected in the sidebar. One instance shows
/// every app, so that the choices at the top stay.
struct AppDetailView: View {
    @Environment(AppServices.self) private var services

    let trackedApp: TrackedApp

    @State private var options = AppDetailOptions()
    @State private var transfer = AppDetailTransfer()
    @State private var hasRoomForChart = false

    /// Narrower, the filter tags would take so many lines that the window grows, and
    /// macOS 26 would hide the button for new keywords.
    static let minWidth: CGFloat = 648
    /// Below this height of the window, the chart would leave only a few keywords visible.
    private nonisolated static let minHeightForChart: CGFloat = 850

    var body: some View {
        let refresh = services.appRefresh
        let app = AppDetailRefreshAppSnapshot(trackedApp)
        let workspace = services.keywordWorkspaces.workspace(for: app.appStoreID)

        VStack(spacing: 0) {
            AppDetailProblemRow(app: app, workspace: workspace, options: options, refresh: refresh)
            AppDetailPages(
                app: app,
                workspace: workspace,
                ratings: services.ratings.ratings(for: app.appStoreID),
                options: options,
                refresh: refresh,
                hasRoomForChart: hasRoomForChart
            )
        }
        .frame(minWidth: Self.minWidth, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onGeometryChange(for: Bool.self) { page in
            page.size.height + page.safeAreaInsets.top >= Self.minHeightForChart
        } action: {
            hasRoomForChart = $0
        }
        .navigationTitle(app.name)
        .navigationSubtitle(subtitle(for: app))
        .toolbar {
            AppDetailToolbar(app: app, options: options, refresh: refresh, transfer: transfer)
        }
        .addKeywordsSheet(to: app, workspace: workspace, options: options, refresh: refresh)
        .appDetailTransfer(transfer, app: app, refresh: refresh)
        .openAppCommands(OpenAppContext(app: app, options: options, transfer: transfer))
        .environment(options)
        .onChange(of: app.appStoreID) { options.clearForNextApp() }
        .onChange(of: options.workspaceView, initial: true) { _, workspaceView in
            services.analyticsService.capture(.workspaceViewed(workspaceView))
        }
    }

    /// Empty until the keywords were counted.
    private func subtitle(for app: AppDetailRefreshAppSnapshot) -> String {
        switch services.keywordWorkspaces.keywordCounts[app.appStoreID] {
        case nil: ""
        case 0: "No keywords yet"
        case let count?: DisplayText.count(count, "keyword")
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

/// Both pages stay once they were open, because building one anew takes much
/// longer than updating it. The one on screen covers the other.
private struct AppDetailPages: View {
    let app: AppDetailRefreshAppSnapshot
    let workspace: KeywordWorkspaceModel
    let ratings: AppRatingsModel
    let options: AppDetailOptions
    let refresh: AppDetailRefreshModel
    let hasRoomForChart: Bool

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
                state: options.keywordState,
                hasRoomForChart: hasRoomForChart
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
        .background(PageWindowReader(options: options))
        .onChange(of: showsRatings) {
            hasShownRatings = true
        }
        .task(id: app.appStoreID) {
            // Its page then opens with numbers.
            if ratings.ratings == nil { await ratings.reload() }
        }
    }
}

/// Track this window only, even when a different window is in front.
private struct PageWindowReader: NSViewRepresentable {
    let options: AppDetailOptions

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        options.pageAnchor = view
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
            // Otherwise the Tab key goes to its fields, which nobody sees.
            .disabled(!isActive)
            .hiddenFromVoiceOver(!isActive)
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
