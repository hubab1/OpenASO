import Foundation
import Observation

/// The keywords of one app, as the keyword page works with them. All windows
/// share it.
@Observable
@MainActor
final class KeywordWorkspaceModel {
    /// Reads the keywords and takes over what did not change since `previous`.
    typealias Load = @Sendable (_ previous: KeywordWorkspaceContent?) async throws -> KeywordWorkspaceContent

    /// A change that shows at once, while it is still being saved.
    enum Edit {
        case notes(String, keywordID: String)
        case deletion(Set<String>)
    }

    let appStoreID: Int64
    /// All keywords, best rank first. Nil until they were read.
    private(set) var rows: [KeywordWorkspaceRow]?
    /// How many keywords each country has.
    private(set) var countryCounts: [String: Int] = [:]
    /// The keywords that could not be checked again.
    private(set) var failedChecks: [KeywordFailedCheck] = []
    private(set) var hasPopularity = false
    private(set) var loadError: ErrorText?

    @ObservationIgnored private let load: Load
    @ObservationIgnored private var content: KeywordWorkspaceContent?
    private var edits: [(id: Int, edit: Edit, isSaved: Bool)] = []
    @ObservationIgnored private var lastEditID = 0
    @ObservationIgnored private var lastLoad = 0
    @ObservationIgnored private var shownLoad = 0
    @ObservationIgnored private var failedLoad = 0
    @ObservationIgnored private var rowsVersion = 0
    @ObservationIgnored private var ranged: (input: RangedInput, keywords: RangedKeywords)?
    @ObservationIgnored private var page: (input: PageInput, page: KeywordWorkspacePage)?

    init(appStoreID: Int64, load: @escaping Load) {
        self.appStoreID = appStoreID
        self.load = load
    }

    /// Keywords that do not show any more, but come back when their deletion fails.
    var pendingDeletions: Set<String> {
        edits.reduce(into: []) { keywordIDs, edit in
            if !edit.isSaved, case .deletion(let deletedIDs) = edit.edit { keywordIDs.formUnion(deletedIDs) }
        }
    }

    /// How many searches the keywords hold in memory.
    var searchCount: Int {
        content?.rows.reduce(0) { $0 + $1.trendSnapshots.count } ?? 0
    }

    // MARK: - Reading

    /// Several loads can run at the same time. The one that started last
    /// decides what is shown and whether there is an error.
    @discardableResult
    func reload() async -> Bool {
        lastLoad += 1
        let number = lastLoad
        let savedEdits = Set(edits.filter(\.isSaved).map(\.id))
        do {
            let content = try await load(content)
            guard number > shownLoad else { return true }
            shownLoad = number
            self.content = content
            edits.removeAll { savedEdits.contains($0.id) }
            if number > failedLoad { loadError = nil }
            updateRows()
            return true
        } catch {
            if number > max(shownLoad, failedLoad), !(error is CancellationError) {
                failedLoad = number
                loadError = ErrorText(
                    "Your keywords could not be read.", details: OpenASOError.map(error).localizedDescription
                )
            }
            return false
        }
    }

    /// Frees the memory of an app that was not open for a while.
    func unload() {
        shownLoad = lastLoad
        content = nil
        show(nil)
        ranged = nil
        page = nil
    }

    private func updateRows() {
        guard let content else { return }
        show(edits.reduce(content.rows) { $1.edit.applied(to: $0) })
    }

    private func show(_ newRows: [KeywordWorkspaceRow]?) {
        guard newRows != rows else { return }
        rowsVersion += 1
        rows = newRows

        let keywords = newRows ?? []
        countryCounts = keywords.reduce(into: [:]) { $0[$1.track.storefront, default: 0] += 1 }
        failedChecks = keywords.compactMap(KeywordFailedCheck.init)
        hasPopularity = keywords.contains { $0.displayedPopularityScore != nil }
    }

    // MARK: - Editing

    func save(_ edit: Edit, using write: () async throws -> Void) async throws {
        lastEditID += 1
        let id = lastEditID
        edits.append((id, edit, isSaved: false))
        updateRows()
        do {
            try await write()
        } catch {
            edits.removeAll { $0.id == id }
            updateRows()
            throw error
        }
        if let index = edits.firstIndex(where: { $0.id == id }) {
            edits[index].isSaved = true
        }
        await reload()
    }

    // MARK: - Page

    private struct RangedInput: Equatable {
        let rowsVersion: Int
        let period: Period
        let sortOrder: [KeyPathComparator<KeywordTablePresentationRow>]
    }

    private struct PageInput: Equatable {
        let options: KeywordWorkspaceOptions
        /// The chart ends today.
        let today: Date
    }

    /// What the page shows for these options. Views call this whenever they
    /// update, so it remembers its result.
    func page(for options: KeywordWorkspaceOptions, now: Date = .now) -> KeywordWorkspacePage {
        let calendar = Calendar.current
        let keywords = keywords(for: options, now: now, calendar: calendar)
        let input = PageInput(options: options, today: calendar.startOfDay(for: now))
        if let page, page.input == input { return page.page }
        let page = KeywordWorkspacePage(keywords, options: options, now: now, calendar: calendar)
        self.page = (input, page)
        return page
    }

    /// The keywords with their checks in the chosen period. Stay the same until
    /// the oldest of these checks gets too old for it.
    private func keywords(for options: KeywordWorkspaceOptions, now: Date, calendar: Calendar) -> RangedKeywords {
        let period = options.state.period
        let cutoff = period.start(endingAt: now, calendar: calendar)
        let input = RangedInput(rowsVersion: rowsVersion, period: period, sortOrder: options.sortOrder)
        if let ranged, ranged.input == input, ranged.keywords.holds(since: cutoff) { return ranged.keywords }
        let keywords = RangedKeywords(rows ?? [], since: cutoff, sortOrder: options.sortOrder)
        ranged = (input, keywords)
        page = nil
        return keywords
    }
}

private extension KeywordWorkspaceModel.Edit {
    func applied(to rows: [KeywordWorkspaceRow]) -> [KeywordWorkspaceRow] {
        switch self {
        case .notes(let notes, let keywordID):
            rows.map { $0.id == keywordID ? $0.replacingNotes(with: notes) : $0 }
        case .deletion(let keywordIDs):
            rows.filter { !keywordIDs.contains($0.id) }
        }
    }
}
