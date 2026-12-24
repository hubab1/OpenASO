import Foundation
import Observation

/// The Search Popularity tab: what a person asks for and what Apple answered.
@MainActor
@Observable
final class AppleAdsPopularityModel {
    /// Apple keeps the last 65 weeks.
    static let weekCounts = [4, 12, 26, 52, 65]
    /// Longer lists would take minutes.
    static let maximumTermCount = 1_000

    var text = ""
    var countryCode = "us"
    var weekCount = weekCounts[0]

    /// Keywords selected in the open app while the field already had a text of its own.
    private(set) var offeredSelection: MainNavigation.KeywordSelection?
    @ObservationIgnored private var lastSelection: MainNavigation.KeywordSelection?

    private(set) var request = AppleAdsRequest.idle
    /// The last query that was sent.
    private(set) var query: AppleAdsPopularityQuery?
    /// The last answer. It stays while a new one is on its way or did not come.
    private(set) var report: AppleAdsPopularityReport?
    /// The rows of the report in the order of the table.
    private(set) var rows: [AppleAdsPopularityRow] = []
    var selection: Set<AppleAdsPopularityRow.ID> = []
    var sortOrder = [
        KeyPathComparator(\AppleAdsPopularityRow.popularity, comparator: MissingLastComparator<Int>(), order: .reverse)
    ] {
        didSet { sortRows() }
    }

    @ObservationIgnored private var task: Task<Void, Never>?
    private let api: any AppleAdsPlatformAPI
    private let credentialStore: AppleAdsCredentialStore
    private let now: () -> Date

    init(api: any AppleAdsPlatformAPI, credentialStore: AppleAdsCredentialStore, now: @escaping () -> Date = { .now }) {
        self.api = api
        self.credentialStore = credentialStore
        self.now = now
    }

    /// The search terms in the field.
    var terms: [String] { AppleAdsPopularityQuery.terms(in: text) }

    var hasTooManyTerms: Bool { terms.count > Self.maximumTermCount }

    var canSearch: Bool { !terms.isEmpty && !hasTooManyTerms }

    var selectedRows: [AppleAdsPopularityRow] {
        rows.filter { selection.contains($0.id) }
    }

    /// Whether country or weeks were changed after the last answer.
    var showsOtherChoice: Bool {
        guard let query = report?.query else { return false }
        return query.countryCode != countryCode || query.weekCount != weekCount
    }

    // MARK: - Keywords of the open app

    /// The field starts with the keywords that are selected in the open app. A text that a person typed stays.
    func suggest(_ selection: MainNavigation.KeywordSelection?) {
        guard let selection else { return }
        let isNew = selection != lastSelection
        let isUntouched = text == lastSelection?.text
        if terms.isEmpty || (isNew && isUntouched) {
            use(selection)
        } else if isNew, selection.text != text {
            offeredSelection = selection
        }
        lastSelection = selection
    }

    func useOfferedSelection() {
        if let offeredSelection { use(offeredSelection) }
    }

    func closeOffer() {
        offeredSelection = nil
    }

    private func use(_ selection: MainNavigation.KeywordSelection) {
        text = selection.text
        countryCode = selection.storefrontCode
        offeredSelection = nil
    }

    // MARK: - Search

    /// Gets the popularity of what is in the fields.
    func search() {
        guard canSearch else { return }
        let query = AppleAdsPopularityQuery(terms: terms, countryCode: countryCode, weekCount: weekCount)
        guard request != .running || query != self.query else { return }
        send(query)
    }

    /// Sends the last query again, whatever is in the fields now.
    func repeatSearch() {
        guard let query, request != .running else { return }
        send(query)
    }

    private func send(_ query: AppleAdsPopularityQuery) {
        self.query = query
        request = .running
        task?.cancel()
        task = Task {
            do {
                let report = try await Self.report(
                    for: query, asOf: now(), api: api, credentials: credentialStore.apiCredentials
                )
                guard !Task.isCancelled else { return }
                show(report)
                request = .idle
            } catch {
                guard !Task.isCancelled else { return }
                request = .failed(AppleAdsFailure(error))
            }
        }
    }

    /// Runs away from the main thread, because a year of many search terms has thousands of values.
    private nonisolated static func report(
        for query: AppleAdsPopularityQuery,
        asOf date: Date,
        api: any AppleAdsPlatformAPI,
        credentials: AppleAdsCredentials
    ) async throws -> AppleAdsPopularityReport {
        let window = AppleAdsSearchTermPopularityWindow.publishedWeeks(asOf: date, weekCount: query.weekCount)
        let values = try await api.searchTermPopularity(
            for: query.terms, countryOrRegion: query.countryCode.uppercased(), window: window, using: credentials
        )
        return AppleAdsPopularityReport(query, values: values, window: window)
    }

    private func show(_ report: AppleAdsPopularityReport) {
        self.report = report
        sortRows()
        selection.formIntersection(rows.map(\.id))
    }

    private func sortRows() {
        rows = report?.rows.sorted(using: sortOrder) ?? []
    }
}

private extension MainNavigation.KeywordSelection {
    var text: String { keywords.joined(separator: ", ") }
}
