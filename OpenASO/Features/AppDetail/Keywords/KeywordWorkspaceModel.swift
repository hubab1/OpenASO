import Foundation
import Observation

/// The keywords of one app, as the keyword page works with them. The sort
/// order and the selection stay while other apps are open.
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
    private(set) var loadError: String?
    var sortOrder = [KeyPathComparator(\KeywordTablePresentationRow.positionSortValue)]
    var selection: Set<String> = []

    @ObservationIgnored private let load: Load
    @ObservationIgnored private var content: KeywordWorkspaceContent?
    @ObservationIgnored private var edits: [(id: Int, edit: Edit, isSaved: Bool)] = []
    @ObservationIgnored private var lastEditID = 0
    @ObservationIgnored private var lastLoad = 0
    @ObservationIgnored private var shownLoad = 0
    @ObservationIgnored private var rowsVersion = 0
    @ObservationIgnored private var rangedKeywords = LastResult<RangedInput, RangedKeywords>()
    @ObservationIgnored private var page = LastResult<PageInput, KeywordWorkspacePage>()

    init(appStoreID: Int64, load: @escaping Load) {
        self.appStoreID = appStoreID
        self.load = load
    }

    /// How many searches the keywords hold in memory.
    var searchCount: Int {
        content?.rows.reduce(0) { $0 + $1.trendSnapshots.count } ?? 0
    }

    // MARK: - Reading

    /// Several loads can run at the same time. A load that started later wins.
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
            loadError = nil
            updateRows()
            return true
        } catch {
            if number > shownLoad, !(error is CancellationError) {
                loadError = OpenASOError.map(error).localizedDescription
            }
            return false
        }
    }

    /// Frees the memory of an app that was not open for a while.
    func unload() {
        shownLoad = lastLoad
        content = nil
        show(nil)
    }

    private func updateRows() {
        guard let content else { return }
        show(edits.reduce(content.rows) { $1.edit.applied(to: $0) })
    }

    private func show(_ newRows: [KeywordWorkspaceRow]?) {
        guard newRows != rows else { return }
        rowsVersion += 1
        rows = newRows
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
        let dateRange: TrendDateRange
        let today: Date
        let sortOrder: [KeyPathComparator<KeywordTablePresentationRow>]
    }

    private struct PageInput: Equatable {
        let ranged: RangedInput
        let options: KeywordWorkspaceOptions
    }

    /// What the page shows for these options. Views call this whenever they
    /// update, so it remembers its result.
    func page(for options: KeywordWorkspaceOptions) -> KeywordWorkspacePage {
        let rows = rows ?? []
        let input = RangedInput(
            rowsVersion: rowsVersion, dateRange: options.state.selectedDateRange,
            today: Calendar.current.startOfDay(for: .now), sortOrder: sortOrder
        )
        return page.value(for: PageInput(ranged: input, options: options)) {
            let keywords = rangedKeywords.value(for: input) {
                RangedKeywords(rows, dateRange: input.dateRange, sortOrder: input.sortOrder)
            }
            return KeywordWorkspacePage(keywords, options: options)
        }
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

/// Keeps the result for the last input.
private struct LastResult<Input: Equatable, Output> {
    private var last: (input: Input, output: Output)?

    mutating func value(for input: Input, make: () -> Output) -> Output {
        if let last, last.input == input { return last.output }
        let output = make()
        last = (input, output)
        return output
    }
}
