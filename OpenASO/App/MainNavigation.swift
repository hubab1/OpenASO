import Foundation
import Observation

/// What a main window shows: an app, or one of the pages at the bottom of the sidebar.
@MainActor
@Observable
final class MainNavigation {
    enum Page: Hashable {
        case app
        case allApps
        case keywordResearch
        case appleAds
    }

    /// Keywords that another page wants to track. The app opens "Add Keywords" with them.
    struct KeywordDraft: Equatable {
        let keywords: [String]
        let storefrontCode: String?
        let origin: Page
    }

    /// Keywords that are selected in the table of the open app. Other pages can start with them.
    struct KeywordSelection: Equatable {
        let keywords: [String]
        /// The country that most of them have.
        let storefrontCode: String

        /// Nil when nothing is selected.
        init?(_ rows: [(keyword: String, storefrontCode: String)]) {
            let counts = Dictionary(grouping: rows) { $0.storefrontCode }.mapValues(\.count)
            let countryRow = rows.max { counts[$0.storefrontCode, default: 0] < counts[$1.storefrontCode, default: 0] }
            guard let countryRow else { return nil }
            storefrontCode = countryRow.storefrontCode
            var seen: Set<String> = []
            keywords = rows.map { $0.keyword }.filter { seen.insert($0.lowercased()).inserted }
        }
    }

    struct KeywordRequest: Equatable {
        let appStoreID: Int64
        let keywordID: String
        let storefrontCode: String
    }

    enum SheetRequest {
        case addApp
        case newFolder
        case mcpServer
    }

    private(set) var page = Page.app
    /// How many apps there are. Nil until they were read for the first time.
    private(set) var appCount: Int?
    /// The open app. It stays the same while another page is open.
    private(set) var selectedApp: TrackedApp?
    /// The table of the open app keeps this up to date.
    var keywordSelection: KeywordSelection?
    /// An app that opens as soon as it is in the sidebar.
    private(set) var requestedAppStoreID: Int64?
    /// Grows whenever an app opens, also when it was open already. The sidebar then scrolls to it.
    private(set) var openCount = 0
    private(set) var keywordDraft: KeywordDraft?
    /// A keyword that its app selects as soon as it is open.
    private(set) var keywordRequest: KeywordRequest?
    /// A page that the app shows as soon as it is open.
    private(set) var workspaceRequest: AppDetailWorkspaceView?
    /// Without the sidebar nobody sees its cards.
    var showsSidebar = true
    /// A sheet that the menu bar asks the sidebar for.
    var sheetRequest: SheetRequest?

    @ObservationIgnored private let defaults: UserDefaults

    private static let lastAppKey = "lastOpenAppStoreID"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The highlighted row in the list of apps.
    var listSelection: TrackedApp? {
        get { page == .app ? selectedApp : nil }
        set {
            if let newValue {
                open(newValue)
            } else if page == .app {
                selectedApp = nil
            }
        }
    }

    func open(_ page: Page) {
        self.page = page
    }

    func open(_ app: TrackedApp) {
        select(app)
        page = .app
    }

    /// Shows another app because the open one was deleted. An open page such as Keyword Research stays.
    func replaceOpenApp(with app: TrackedApp?) {
        select(app)
    }

    /// Opens an app that may have been added a moment ago.
    func openApp(withID appStoreID: Int64) {
        requestedAppStoreID = appStoreID
    }

    /// Opens an app with "Add Keywords" filled in.
    func addKeywords(_ keywords: [String], in storefrontCode: String?, to app: TrackedApp) {
        keywordDraft = KeywordDraft(keywords: keywords, storefrontCode: storefrontCode, origin: page)
        open(app)
    }

    /// Goes back to the page the keywords came from, unless they were added.
    func closeKeywordDraft(didAdd: Bool) {
        guard let keywordDraft else { return }
        self.keywordDraft = nil
        if !didAdd {
            open(keywordDraft.origin)
        }
    }

    /// Opens an app with one of its keywords visible and selected.
    func open(_ keyword: KeywordRequest) {
        keywordRequest = keyword
        openApp(withID: keyword.appStoreID)
    }

    func closeKeywordRequest() {
        keywordRequest = nil
    }

    /// Opens the last app on one of its pages.
    func open(_ workspaceView: AppDetailWorkspaceView) {
        workspaceRequest = workspaceView
        page = .app
    }

    func closeWorkspaceRequest() {
        workspaceRequest = nil
    }

    /// Keeps the open app in step with the apps in the sidebar.
    func update(apps: [TrackedApp]) {
        appCount = apps.count
        if let requestedApp = apps.first(where: { $0.appStoreID == requestedAppStoreID }) {
            requestedAppStoreID = nil
            requestedApp.folder?.isExpanded = true
            open(requestedApp)
        } else if let selectedApp, apps.contains(where: { $0.persistentModelID == selectedApp.persistentModelID }) {
            return
        } else {
            let lastAppStoreID = defaults.object(forKey: Self.lastAppKey) as? Int64
            select(apps.first { $0.appStoreID == lastAppStoreID } ?? apps.first)
        }
    }

    private func select(_ app: TrackedApp?) {
        if app?.appStoreID != selectedApp?.appStoreID { keywordSelection = nil }
        selectedApp = app
        openCount += 1
        if let app {
            defaults.set(app.appStoreID, forKey: Self.lastAppKey)
        }
    }
}
