import Foundation
import Observation

/// What a main window shows: an app, or one of the pages at the bottom of the sidebar.
@MainActor
@Observable
final class MainNavigation {
    enum Page: Hashable {
        case app
        case keywordResearch
        case appleAds
    }

    /// Keywords that another page wants to track. The app opens "Add Keywords" with them.
    struct KeywordDraft: Equatable {
        let keywords: [String]
        let storefrontCode: String?
        let origin: Page
    }

    private(set) var page = Page.app
    /// How many apps there are. Nil until they were read for the first time.
    private(set) var appCount: Int?
    /// The open app. It stays the same while another page is open.
    private(set) var selectedApp: TrackedApp?
    /// An app that opens as soon as it is in the sidebar.
    private(set) var requestedAppStoreID: Int64?
    /// Grows whenever an app opens, also when it was open already. The sidebar then scrolls to it.
    private(set) var openCount = 0
    private(set) var keywordDraft: KeywordDraft?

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
        selectedApp = app
        openCount += 1
        if let app {
            defaults.set(app.appStoreID, forKey: Self.lastAppKey)
        }
    }
}
