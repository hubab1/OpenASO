import SwiftUI

/// What the menu bar needs from the main window in front.
@MainActor
struct MainWindowContext {
    let navigation: MainNavigation
    let services: AppServices

    /// All windows show the same refreshes.
    var refresh: AppDetailRefreshModel { services.appRefresh }
}

/// The app whose pages are on screen.
struct OpenAppContext {
    let app: AppDetailRefreshAppSnapshot
    let options: AppDetailOptions
    let transfer: AppDetailTransfer
}

/// Puts the cursor into the search field of the page on screen.
struct FindAction {
    let perform: @MainActor () -> Void

    init(_ perform: @escaping @MainActor () -> Void) {
        self.perform = perform
    }
}

/// Loads what the page on screen shows again, on pages that don't show an app.
struct PageRefreshAction {
    let isRunning: Bool
    let start: @MainActor () -> Void
    /// Nil when it takes only a moment.
    var stop: (@MainActor () -> Void)?
}

/// With several windows, each command acts on the one in front. Without `mainWindow` none can act.
extension FocusedValues {
    @Entry var mainWindow: MainWindowContext?
    @Entry var openApp: OpenAppContext?
    @Entry var findAction: FindAction?
    @Entry var pageRefresh: PageRefreshAction?
}

extension View {
    /// Lets the menu bar act on this window, except while a sheet covers it.
    func mainWindowCommands(_ window: MainWindowContext) -> some View {
        modifier(MainWindowCommands(window: window))
    }

    /// Tells the menu bar which app is open, and does what other pages asked this app for.
    func openAppCommands(_ openApp: OpenAppContext) -> some View {
        modifier(OpenAppCommands(openApp: openApp))
    }

    /// Selects the keyword that another page asked for, as soon as its app is open.
    func showsRequestedKeyword(in workspace: KeywordWorkspaceModel, scrollTarget: Binding<String?>) -> some View {
        modifier(RequestedKeywordSelection(workspace: workspace, scrollTarget: scrollTarget))
    }
}

private struct MainWindowCommands: ViewModifier {
    let window: MainWindowContext

    @State private var hasSheet = false

    func body(content: Content) -> some View {
        content
            .focusedSceneValue(\.mainWindow, hasSheet ? nil : window)
            .readsWindowSheet(into: $hasSheet)
            .onAppear { MenuBarShortcuts.keepUpToDate() }
    }
}

private struct OpenAppCommands: ViewModifier {
    @Environment(MainNavigation.self) private var navigation

    let openApp: OpenAppContext

    func body(content: Content) -> some View {
        content
            .focusedSceneValue(\.openApp, openApp)
            .focusedSceneValue(\.findAction, FindAction { openApp.options.search() })
            .onChange(of: navigation.workspaceRequest, initial: true) { _, workspaceView in
                guard let workspaceView else { return }
                openApp.options.workspaceView = workspaceView
                navigation.closeWorkspaceRequest()
            }
    }
}

private struct RequestedKeywordSelection: ViewModifier {
    @Environment(MainNavigation.self) private var navigation
    @Environment(AppDetailOptions.self) private var options

    let workspace: KeywordWorkspaceModel
    @Binding var scrollTarget: String?

    private struct RequestID: Equatable {
        let request: MainNavigation.KeywordRequest?
        let appStoreID: Int64
    }

    func body(content: Content) -> some View {
        content.onChange(
            of: RequestID(request: navigation.keywordRequest, appStoreID: workspace.appStoreID), initial: true
        ) {
            guard let request = navigation.keywordRequest, request.appStoreID == workspace.appStoreID else { return }
            options.workspaceView = .keywords
            // Nothing may hide the keyword.
            options.searchText = ""
            options.keywordState.resetFilters()
            if options.storefrontCode != request.storefrontCode { options.storefrontCode = nil }
            options.keywordTable(for: workspace.appStoreID).selection = [request.keywordID]
            scrollTarget = request.keywordID
            navigation.closeKeywordRequest()
        }
    }
}
