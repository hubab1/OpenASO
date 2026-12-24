import Foundation

/// The numbers above the table. Each one is a button that lists exactly the
/// keywords it counts.
struct KeywordFigures: Equatable {
    /// What a number stands for.
    enum Subject: Hashable, Sendable {
        case change(KeywordChangeFilter)
        case rank(RankFilter)
    }

    struct Figure: Identifiable, Equatable {
        let subject: Subject
        let count: Int
        /// The number without any filter. It decides how much room there is, so
        /// that nothing moves while people filter.
        let total: Int
        /// The list shows only these keywords.
        let isActive: Bool

        var id: Subject { subject }
    }

    struct Median: Equatable {
        /// Nil when the app is not ranked for any keyword.
        let rank: Double?
        let rankedCount: Int
        let checkedCount: Int
        /// The number of checked keywords without any filter.
        let totalCount: Int
        let isActive: Bool
    }

    /// Empty until a keyword was checked twice.
    var sinceLastCheck: [Figure] = []
    var inPeriod: [Figure] = []
    var ranks: [Figure] = []
    var median: Median?
}

extension KeywordFigures {
    /// - Parameters:
    ///   - all: All keywords of the country. They decide which numbers there are.
    ///   - matching: Those that match everything besides `state.change` and `state.rank`.
    init(all: [RangedKeyword], matching: [RangedKeyword], state: KeywordWorkspaceState) {
        self.init()

        // A group leaves out the filter that a click on one of its numbers set.
        // So its other numbers stay, and one click changes to them.
        let changing = matching.filter { state.rank.matches($0.row) }
        let ranking = matching.filter { $0.matches(state.change) && (state.rank.isGroup || state.rank.matches($0.row)) }

        if all.contains(where: { $0.changes != nil }) {
            func changes(since start: KeywordChangeFilter.Start) -> [Figure] {
                let filters = KeywordChange.allCases.map { KeywordChangeFilter(change: $0, since: start) }
                return filters.compactMap { filter in
                    let total = all.count { $0.matches(filter) }
                    guard total > 0 || [.up, .down, .same].contains(filter.change) else { return nil }
                    return Figure(
                        subject: .change(filter), count: changing.count { $0.matches(filter) }, total: total,
                        isActive: state.change == filter
                    )
                }
            }
            sinceLastCheck = changes(since: .lastCheck)
            inPeriod = changes(since: .period)
        }

        let groups = RankFilter.groups.map { RankFilter.range(NumberRange($0)) }
        ranks = (groups + [.notRanked, .notChecked]).compactMap { group in
            let total = all.count { group.matches($0.row) }
            guard total > 0 || (group != groups.last && group != .notChecked) else { return nil }
            return Figure(
                subject: .rank(group), count: ranking.count { group.matches($0.row) }, total: total,
                isActive: state.rank.isWithin(group)
            )
        }

        let rankings = ranking.compactMap(\.row.currentRank)
        median = Median(
            rank: Self.median(rankings),
            rankedCount: rankings.count,
            checkedCount: ranking.count { $0.row.latestSnapshot != nil },
            totalCount: all.count { $0.row.latestSnapshot != nil },
            isActive: state.rank.isWithin(.allRanks)
        )
    }

    private static func median(_ values: [Int]) -> Double? {
        guard !values.isEmpty else { return nil }
        let values = values.sorted()
        let middle = values.count / 2
        return values.count.isMultiple(of: 2) ? Double(values[middle - 1] + values[middle]) / 2 : Double(values[middle])
    }

    // MARK: - Narrow windows

    /// What the row above the table has room for.
    struct Version: Equatable {
        var figures: KeywordFigures
        /// False when the button for the chart only has an icon.
        var showsChartTitle = true
    }

    /// All numbers, and then fewer and fewer of them. The less important ones
    /// go first.
    var versions: [Version] {
        var versions = [Version(figures: self)]
        func shorten(_ change: (inout Version) -> Void) {
            guard var version = versions.last else { return }
            change(&version)
            if version != versions.last { versions.append(version) }
        }
        shorten { $0.figures.remove(.unknown) }
        shorten { $0.figures.remove(.same) }
        shorten { $0.figures.remove(.notChecked) }
        shorten { $0.figures.median = nil }
        shorten { $0.showsChartTitle = false }
        shorten { $0.figures.remove(.new) }
        shorten { $0.figures.remove(.range(NumberRange(RankFilter.groups[3]))) }
        shorten { $0.figures.remove(.droppedOut) }
        return versions
    }

    private mutating func remove(_ group: RankFilter) {
        ranks.removeAll { $0.subject == .rank(group) }
    }

    private mutating func remove(_ change: KeywordChange) {
        sinceLastCheck.removeAll { $0.subject == .change(.init(change: change, since: .lastCheck)) }
        inPeriod.removeAll { $0.subject == .change(.init(change: change, since: .period)) }
    }
}

extension KeywordWorkspaceState {
    /// Lists the keywords that a number stands for. A second click lists all again.
    mutating func toggle(_ subject: KeywordFigures.Subject) {
        switch subject {
        case .change(let filter): change = change == filter ? nil : filter
        case .rank(let group): rank.toggle(group)
        }
    }
}
