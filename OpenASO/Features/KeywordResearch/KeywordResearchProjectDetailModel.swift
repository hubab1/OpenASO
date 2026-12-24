import Foundation
import Observation

/// The open project: its keywords with what is known about them, what the
/// person searches, sorts, and ticks, and the refresh.
@MainActor
@Observable
final class KeywordResearchProjectDetailModel {
    private(set) var project: KeywordResearchProjectSnapshot
    private(set) var keywords: [KeywordResearchKeywordSnapshot] = []
    /// What the table shows after search, country, and sort order.
    private(set) var rows: [KeywordResearchKeywordRow] = []
    private(set) var hasLoaded = false
    private(set) var loadFailure: ErrorText?
    /// Why keywords could not be removed or brought back.
    private(set) var changeFailure: ErrorText?

    var searchText = "" {
        didSet { if searchText != oldValue { filterRows() } }
    }
    /// Nil for all countries.
    var country: String? {
        didSet { if country != oldValue { filterRows() } }
    }
    var sortOrder = KeywordResearchKeywordRow.defaultSortOrder {
        didSet { if sortOrder != oldValue { filterRows() } }
    }
    /// The highlighted rows, for the keyboard and the right-click menu.
    var selectedIDs: Set<UUID> = []
    /// The keywords with a tick, for the buttons below the table.
    var tickedIDs: Set<UUID> = []

    let refresher: KeywordResearchRefresher

    private var results: [String: KeywordResearchResults] = [:]
    private var allRows: [KeywordResearchKeywordRow] = []

    @ObservationIgnored private let store: KeywordResearchProjectStore
    @ObservationIgnored private let isPopularityConnected: () -> Bool
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var changeCount = 0

    /// New keywords that some app has checked in this time need no other check.
    private static let recentCheckInterval: TimeInterval = 24 * 60 * 60

    init(
        project: KeywordResearchProjectSnapshot,
        store: KeywordResearchProjectStore,
        refresher: KeywordResearchRefresher,
        isPopularityConnected: @escaping () -> Bool,
        now: @escaping () -> Date = { .now }
    ) {
        self.project = project
        self.store = store
        self.refresher = refresher
        self.isPopularityConnected = isPopularityConnected
        self.now = now
        refresher.onSave = { [weak self] keywords in
            await self?.loadResults(of: keywords)
        }
        refresher.onStateChange = { [weak self] in
            self?.updateRows()
        }
    }

    /// Loads the keywords, and loads them again after changes elsewhere.
    func load() async {
        let changeCount = changeCount
        do {
            let contents = try await store.loadContents(of: project.generation)
            // A keyword may have come or gone since then.
            guard changeCount == self.changeCount else { return await load() }
            hasLoaded = true
            loadFailure = nil
            update(contents.project)
            results = contents.results
            keywords = contents.keywords
            updateRows()
        } catch {
            if !Task.isCancelled { loadFailure = .research(error) }
        }
    }

    /// Takes over a newer version of the project.
    func update(_ project: KeywordResearchProjectSnapshot) {
        guard project.generation == self.project.generation,
              project.updatedAt > self.project.updatedAt
        else { return }
        self.project = project
    }

    // MARK: Changes

    /// Adds keywords and gets their first results.
    @discardableResult
    func add(_ drafts: [KeywordResearchKeywordDraft]) async throws -> KeywordResearchKeywordsAddition {
        let addition = try await store.addKeywords(drafts, to: project.generation)
        await show(addition.added, in: addition.project)
        getFirstResults(of: addition.added)
        return addition
    }

    /// Changes a keyword. For another keyword, country, or device it also gets the results.
    func update(
        _ keyword: KeywordResearchKeywordSnapshot,
        to draft: KeywordResearchKeywordDraft
    ) async throws {
        let change = try await store.updateKeyword(keyword.generation, in: project.generation, to: draft)
        let isSameQuery = change.keyword.queryKey == keyword.queryKey
        if !isSameQuery {
            refresher.forget([keyword.id])
            if tickedIDs.contains(keyword.id) { tickedIDs.insert(change.keyword.id) }
            if selectedIDs.contains(keyword.id) { selectedIDs.insert(change.keyword.id) }
        }
        keywords.removeAll { $0.id == keyword.id }
        await show([change.keyword], in: change.project)
        if !isSameQuery { getFirstResults(of: [change.keyword]) }
    }

    /// Removes keywords and returns them for `restore`. Empty after a failure.
    func remove(_ ids: Set<UUID>) async -> [KeywordResearchKeywordSnapshot] {
        let generations = Set(keywords.filter { ids.contains($0.id) }.map(\.generation))
        do {
            let removal = try await store.removeKeywords(generations, from: project.generation)
            changeCount += 1
            changeFailure = nil
            update(removal.project)
            refresher.forget(ids)
            keywords.removeAll { ids.contains($0.id) }
            updateRows()
            return removal.removed
        } catch {
            changeFailure = .research(error)
            return []
        }
    }

    func restore(_ removed: [KeywordResearchKeywordSnapshot]) async {
        do {
            let addition = try await store.restoreKeywords(removed, to: project.generation)
            changeFailure = nil
            await show(addition.added, in: addition.project)
        } catch {
            changeFailure = .research(error)
        }
    }

    func closeChangeFailure() {
        changeFailure = nil
    }

    // MARK: Refresh

    /// Gets new results for these keywords, or for all of them.
    func refresh(_ ids: Set<UUID>? = nil) {
        // The rows at the top of the table come first.
        let keywords = sortedKeywords(ids)
        startRefresh(checks: keywords, popularity: keywords, policy: .requireNetwork)
    }

    /// Does everything again that failed.
    func refreshFailedKeywords() {
        let failure = refresher.failure
        startRefresh(checks: failure.checks, popularity: failure.popularity, policy: .requireNetwork)
    }

    /// For keywords from the time before Apple Ads was connected.
    func getMissingPopularity() {
        startRefresh(
            checks: [],
            popularity: sortedKeywords().filter { results[$0.queryKey]?.popularity == nil },
            policy: .useFreshCache
        )
    }

    private func getFirstResults(of keywords: [KeywordResearchKeywordSnapshot]) {
        let oldestCheck = now().addingTimeInterval(-Self.recentCheckInterval)
        startRefresh(
            checks: keywords.filter { (results[$0.queryKey]?.checkedAt ?? .distantPast) < oldestCheck },
            popularity: keywords,
            policy: .useFreshCache
        )
    }

    private func startRefresh(
        checks: [KeywordResearchKeywordSnapshot],
        popularity: [KeywordResearchKeywordSnapshot],
        policy: KeywordResearchMetricsRefreshPolicy
    ) {
        refresher.start(checks: checks, popularity: isPopularityConnected() ? popularity : [], policy: policy)
    }

    // MARK: Rows

    /// Shows new or changed keywords together with what is saved about them.
    private func show(
        _ newKeywords: [KeywordResearchKeywordSnapshot],
        in project: KeywordResearchProjectSnapshot
    ) async {
        changeCount += 1
        update(project)
        // A reload can have shown them already.
        let newIDs = Set(newKeywords.map(\.id))
        keywords.removeAll { newIDs.contains($0.id) }
        keywords += newKeywords
        await readResults(of: newKeywords)
        updateRows()
    }

    /// Shows what is saved about these keywords, for example after a check or
    /// after their ranking apps were open.
    func loadResults(of keywords: [KeywordResearchKeywordSnapshot]) async {
        await readResults(of: keywords)
        updateRows()
    }

    private func readResults(of keywords: [KeywordResearchKeywordSnapshot]) async {
        let queryKeys = keywords.map(\.queryKey)
        // Without new values the old ones stay.
        guard let newResults = try? await store.loadResults(for: queryKeys) else { return }
        changeCount += 1
        for queryKey in queryKeys {
            results[queryKey] = newResults[queryKey]
        }
    }

    private func updateRows() {
        let ids = Set(keywords.map(\.id))
        if !selectedIDs.isSubset(of: ids) { selectedIDs.formIntersection(ids) }
        if !tickedIDs.isSubset(of: ids) { tickedIDs.formIntersection(ids) }
        if let country, !keywords.contains(where: { $0.storefront == country }) { self.country = nil }

        allRows = keywords.map { keyword in
            KeywordResearchKeywordRow(
                keyword: keyword,
                results: results[keyword.queryKey] ?? KeywordResearchResults(),
                checkState: refresher.checkStates[keyword.id],
                isLoadingPopularity: refresher.popularityIDs.contains(keyword.id),
                popularityNote: refresher.popularityNotes[keyword.id]
            )
        }
        filterRows()
    }

    private func filterRows() {
        let rows = KeywordResearchKeywordRow.sorted(
            allRows.filter { $0.matches(searchText: searchText, country: country) },
            by: sortOrder
        )
        if rows != self.rows { self.rows = rows }
    }
}

// MARK: - Counts and choices

extension KeywordResearchProjectDetailModel {
    /// These keywords, or all of them, in the order of the table. Also those that the search hides.
    func sortedKeywords(_ ids: Set<UUID>? = nil) -> [KeywordResearchKeywordSnapshot] {
        KeywordResearchKeywordRow.sorted(allRows.filter { ids?.contains($0.id) ?? true }, by: sortOrder)
            .map(\.keyword)
    }

    var isFiltered: Bool {
        country != nil || !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func showAllKeywords() {
        searchText = ""
        country = nil
    }

    var countryCounts: CountryCounts {
        CountryCounts(title: "Keywords", values: Dictionary(keywords.map { ($0.storefront, 1) }, uniquingKeysWith: +))
    }

    /// Whether all rows of the table have a tick. Nil when only some of them have one.
    var areAllRowsTicked: Bool? {
        let tickedCount = rows.count { tickedIDs.contains($0.id) }
        return tickedCount == 0 ? false : tickedCount == rows.count ? true : nil
    }

    func tickAllRows(_ isTicked: Bool) {
        let ids = rows.map(\.id)
        if isTicked {
            tickedIDs.formUnion(ids)
        } else {
            tickedIDs.subtract(ids)
        }
    }

    /// Ticks these rows, or takes the ticks away when all of them have one.
    func toggleTicks(of ids: Set<UUID>) {
        if ids.isSubset(of: tickedIDs) {
            tickedIDs.subtract(ids)
        } else {
            tickedIDs.formUnion(ids)
        }
    }
}
