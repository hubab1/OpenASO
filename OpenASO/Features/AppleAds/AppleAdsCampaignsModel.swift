import Foundation
import Observation

/// The Campaigns tab.
@MainActor
@Observable
final class AppleAdsCampaignsModel {
    /// How many campaigns come at first and with "Load More".
    static let pageSize = 100
    /// Apple sends no more campaigns than this at once.
    private static let maximumPageSize = 1_000
    /// Those that changed last first, the order in which Apple sends them.
    private static let loadedOrder = [KeyPathComparator(
        \AppleAdsPlatformCampaignSummary.modifiedAt, comparator: MissingLastComparator<Date>(), order: .reverse
    )]

    /// Nil before the first answer. It stays when Apple doesn't answer the next time.
    private(set) var list: AppleAdsCampaignList?
    private(set) var request = AppleAdsRequest.idle
    private(set) var loadedAt: Date?
    /// The campaigns that match the search, in the order of the table.
    private(set) var rows: [AppleAdsPlatformCampaignSummary] = []

    var selection: Set<AppleAdsPlatformCampaignSummary.ID> = []
    var searchText = "" {
        didSet { if searchText != oldValue { choiceDidChange() } }
    }
    /// Nil for campaigns with any status.
    var status: AppleAdsCampaignStatus? {
        didSet { if status != oldValue { choiceDidChange() } }
    }
    var sortOrder = loadedOrder {
        didSet { choiceDidChange() }
    }

    private struct Load {
        let list: AppleAdsCampaignList
        let count: Int
        let isFresh: Bool
    }

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var lastLoad: Load?
    private let api: any AppleAdsPlatformAPI
    private let credentialStore: AppleAdsCredentialStore
    private let now: () -> Date

    init(api: any AppleAdsPlatformAPI, credentialStore: AppleAdsCredentialStore, now: @escaping () -> Date = { .now }) {
        self.api = api
        self.credentialStore = credentialStore
        self.now = now
    }

    var isFiltered: Bool {
        status != nil || !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Nothing matches so far, but one of the missing campaigns could.
    var isSearchUnfinished: Bool {
        rows.isEmpty && list?.isComplete == false
    }

    /// Searching and sorting only tell the truth when all campaigns are here.
    private var needsAllCampaigns: Bool {
        isFiltered || sortOrder != Self.loadedOrder
    }

    func showAll() {
        searchText = ""
        status = nil
    }

    // MARK: - Loading

    func loadIfNeeded() {
        if list == nil, request == .idle { load() }
    }

    /// Loads as many campaigns as there are now, from the start.
    func load() {
        let count = max(Self.pageSize, list?.nextOffset ?? 0)
        start(Load(list: AppleAdsCampaignList(), count: needsAllCampaigns ? .max : count, isFresh: true))
    }

    func loadMore() {
        guard let list, !list.isComplete, request != .running else { return }
        start(Load(list: list, count: list.nextOffset + Self.pageSize, isFresh: false))
    }

    func tryAgain() {
        if let lastLoad { start(lastLoad) }
    }

    /// Forgets everything that belongs to one ad account.
    func reset() {
        task?.cancel()
        list = nil
        lastLoad = nil
        loadedAt = nil
        request = .idle
        selection = []
        showAll()
        rows = []
    }

    private func start(_ load: Load) {
        lastLoad = load
        request = .running
        task?.cancel()
        task = Task {
            do {
                var list = load.list
                repeat {
                    let limit = min(load.count - list.nextOffset, Self.maximumPageSize)
                    let page = try await api.campaignPage(
                        using: credentialStore.apiCredentials, offset: list.nextOffset, limit: limit
                    )
                    guard !Task.isCancelled else { return }
                    list.append(page, limit: limit)
                } while !list.isComplete && list.nextOffset < load.count
                self.list = list
                if load.isFresh { loadedAt = now() }
                request = .idle
                choiceDidChange()
                selection.formIntersection(list.campaigns.map(\.id))
            } catch {
                guard !Task.isCancelled else { return }
                request = .failed(AppleAdsFailure(error))
            }
        }
    }

    private func choiceDidChange() {
        updateRows()
        guard needsAllCampaigns, let list, !list.isComplete, request == .idle else { return }
        start(Load(list: list, count: .max, isFresh: false))
    }

    private func updateRows() {
        rows = list?.campaigns(matching: searchText, status: status).sorted(using: sortOrder) ?? []
    }
}
