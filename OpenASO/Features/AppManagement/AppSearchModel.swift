import Foundation
import Observation

/// One search in Add App. The apps it finds are saved with its country and its device.
struct AppSearch: Hashable, Sendable {
    let input: AppSearchInput
    let countryCode: String
    let device: AppPlatform

    /// For the statistics: a name was searched for, or one app was picked with its link or ID.
    var source: String {
        if case .name = input { "search" } else { "manual" }
    }

    /// An app that only exists for the Mac stays a Mac app, whatever device was chosen.
    func device(of app: ResolvedApp) -> AppPlatform {
        app.defaultPlatform == .mac ? .mac : device
    }
}

struct AppSearchResults: Equatable {
    /// Apple sends no more apps than this for one search.
    static let limit = 25

    let search: AppSearch
    let apps: [ResolvedApp]
    /// Those that are in the sidebar already.
    let trackedIDs: Set<Int64>

    /// "22 apps found · Germany"
    var summary: String {
        let count = apps.count == Self.limit ? "First \(Self.limit) apps" : "\(DisplayText.count(apps.count, "app")) found"
        return "\(count) · \(StorefrontCatalog.country(search.countryCode).name)"
    }
}

/// Finds apps in the App Store. It asks Apple only when somebody starts a search,
/// or picks another country or device while there is text.
@MainActor
@Observable
final class AppSearchModel {
    enum Status: Equatable {
        /// Nothing was searched for yet, or the field is empty again.
        case idle
        case searching
        case finished
        case failed(ErrorText)
        case unsupported(AppSearchInput.UnsupportedLink)
    }

    var text = "" {
        didSet {
            guard text != oldValue else { return }
            highlightedID = nil
            // Without text there are no results, and a message about a link ends with the link.
            if AppSearchInput(text) == nil || isUnsupported { reset() }
        }
    }

    var countryCode = "us" {
        didSet { if countryCode != oldValue { search() } }
    }

    var device = AppPlatform.iphone {
        didSet { if device != oldValue { search() } }
    }

    private(set) var status = Status.idle
    /// The newest results. While another search runs, and after it failed, they are out of date.
    private(set) var results: AppSearchResults?
    private(set) var highlightedID: Int64?

    @ObservationIgnored private let resolver: any AppResolver
    @ObservationIgnored private let trackedIDs: @Sendable () async -> Set<Int64>
    @ObservationIgnored private var runningSearch: AppSearch?
    @ObservationIgnored private var task: Task<Void, Never>?

    init(resolver: any AppResolver, trackedIDs: @escaping @Sendable () async -> Set<Int64>) {
        self.resolver = resolver
        self.trackedIDs = trackedIDs
    }

    var canSearch: Bool {
        AppSearchInput(text) != nil
    }

    /// The app that Return adds or shows.
    var highlightedApp: ResolvedApp? {
        highlightedIndex.flatMap { results?.apps[$0] }
    }

    func search() {
        guard let input = AppSearchInput(text) else { return }
        let search = AppSearch(input: input, countryCode: countryCode, device: device)
        // Pressing Return twice must not ask Apple twice.
        guard search != runningSearch else { return }
        cancel()
        highlightedID = nil

        if case .unsupported(let link) = input {
            results = nil
            status = .unsupported(link)
            return
        }

        status = .searching
        runningSearch = search
        task = Task {
            do {
                let apps = try await apps(for: search)
                let trackedIDs = await trackedIDs()
                guard !Task.isCancelled else { return }
                show(AppSearchResults(search: search, apps: apps, trackedIDs: trackedIDs))
            } catch {
                guard !Task.isCancelled else { return }
                status = .failed(ErrorText(appSearchError: error))
            }
            runningSearch = nil
        }
    }

    /// Stops the running search, because a newer one replaces it or the sheet is closed.
    func cancel() {
        task?.cancel()
        task = nil
        runningSearch = nil
    }

    /// Goes one result down, or into the list.
    func highlightNext() -> Bool {
        guard status == .finished, let apps = results?.apps, !apps.isEmpty else { return false }
        let next = highlightedIndex.map { $0 + 1 } ?? 0
        highlightedID = apps[min(next, apps.count - 1)].appStoreID
        return true
    }

    /// Goes one result up, or from the first one back to the search field.
    func highlightPrevious() -> Bool {
        guard let apps = results?.apps, let index = highlightedIndex else { return false }
        highlightedID = index == 0 ? nil : apps[index - 1].appStoreID
        return true
    }

    private var highlightedIndex: Int? {
        highlightedID.flatMap { id in results?.apps.firstIndex { $0.appStoreID == id } }
    }

    private var isUnsupported: Bool {
        if case .unsupported = status { true } else { false }
    }

    private func reset() {
        cancel()
        results = nil
        status = .idle
    }

    private func show(_ results: AppSearchResults) {
        self.results = results
        status = .finished
        // Somebody who pasted a link has chosen the app already.
        if case .app = results.search.input {
            highlightedID = results.apps.first?.appStoreID
        }
    }

    private func apps(for search: AppSearch) async throws -> [ResolvedApp] {
        switch search.input {
        case .name(let name):
            return try await resolver.searchApps(
                named: name, storefrontCode: search.countryCode, platform: search.device, limit: AppSearchResults.limit
            )
        case .app(let id, _):
            do {
                return [try await resolver.resolve(appStoreID: id, storefrontCode: search.countryCode)]
            } catch OpenASOError.appNotFound {
                return []
            }
        case .unsupported:
            return []
        }
    }
}

extension ErrorText {
    /// Says why Apple didn't answer a search, and what to do about it.
    init(appSearchError error: any Error) {
        switch error {
        case URLError.notConnectedToInternet, URLError.dataNotAllowed:
            self.init("Your Mac is offline. Connect to the internet and try again.")
        case OpenASOError.rateLimited:
            self.init("Apple is limiting requests at the moment. Wait a few minutes and try again.")
        case OpenASOError.decodingFailed, OpenASOError.unexpectedResponse:
            self.init("OpenASO couldn't read the App Store's answer. Check for an OpenASO update, or try again later.")
        case is URLError, OpenASOError.networkUnavailable:
            self.init(
                "The App Store didn't answer. Check your internet connection and try again.",
                details: error.localizedDescription
            )
        default:
            self.init(
                "The App Store didn't send results. Try again in a few minutes.", details: error.localizedDescription
            )
        }
    }
}
