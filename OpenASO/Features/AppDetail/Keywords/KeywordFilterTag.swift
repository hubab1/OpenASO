import Foundation

/// One thing that limits the list of keywords. It is shown above the table and
/// can be taken away there.
struct KeywordFilterTag: Identifiable, Equatable {
    enum Kind: Hashable {
        case search
        case device
        case popularity
        case rank
        case change
        case failedChecks
    }

    let kind: Kind
    let title: String

    var id: Kind { kind }

    /// The tags for everything that limits the list. Country and period have
    /// none, because their menus show them.
    static func all(searchText: String, state: KeywordWorkspaceState) -> [KeywordFilterTag] {
        let searchText = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        var tags: [KeywordFilterTag] = []
        if !searchText.isEmpty {
            tags.append(.init(kind: .search, title: "Search “\(searchText)”"))
        }
        if state.selectedPlatformFilter != .all {
            tags.append(.init(kind: .device, title: state.selectedPlatformFilter.title))
        }
        if let change = state.change {
            tags.append(.init(kind: .change, title: change.text(in: state.period)))
        }
        if state.rank != .any {
            tags.append(.init(kind: .rank, title: state.rank.text))
        }
        if state.showsOnlyFailedChecks {
            tags.append(.init(kind: .failedChecks, title: "Not updated"))
        }
        if !state.popularity.isEmpty {
            tags.append(.init(kind: .popularity, title: "Popularity \(state.popularity.text)"))
        }
        return tags
    }
}

extension KeywordWorkspaceState {
    /// Takes one filter away. The search is not a part of this state.
    mutating func remove(_ kind: KeywordFilterTag.Kind) {
        switch kind {
        case .search: break
        case .device: selectedPlatformFilter = .all
        case .popularity: popularity = NumberRange()
        case .rank: rank = .any
        case .change: change = nil
        case .failedChecks: showsOnlyFailedChecks = false
        }
    }
}

// MARK: - Words

extension KeywordChangeFilter.Start {
    /// "since the last check" or "in the last 7 days"
    func text(in period: Period) -> String {
        switch self {
        case .lastCheck: "since the last check"
        case .period: period == .allTime ? "since the first check" : "in the \(period.title.lowercased())"
        }
    }

    /// Title Case, for the numbers above the table and the filters.
    func title(in period: Period) -> String {
        self == .lastCheck ? "Since Last Check" : period.title
    }
}

extension KeywordChange {
    /// Below a number.
    var label: String {
        switch self {
        case .up: "Up"
        case .down: "Down"
        case .same: "Same"
        case .droppedOut: "Dropped out"
        case .new: "New"
        case .unknown: "Can't compare"
        }
    }

    /// In a menu.
    var title: String {
        switch self {
        case .up: "Went Up"
        case .down: "Went Down"
        case .same: "Same Rank"
        case .droppedOut: "Dropped Out"
        case .new: "New"
        case .unknown: "Can't Compare"
        }
    }
}

extension KeywordChangeFilter {
    /// "Went Up in the Last 7 Days", for a menu.
    func title(in period: Period) -> String {
        switch since {
        case .lastCheck: "\(change.title) Since the Last Check"
        case .period: "\(change.title) " + (period == .allTime ? "Since the First Check" : "in the \(period.title)")
        }
    }

    /// "Went up in the last 7 days"
    func text(in period: Period) -> String {
        let text = switch change {
        case .up: "Went up"
        case .down: "Went down"
        case .same: "Same rank"
        case .droppedOut: "Dropped out"
        case .new: "New"
        case .unknown: "Can't be compared"
        }
        return "\(text) \(since.text(in: period))"
    }

    /// "9 keywords went up in the last 7 days"
    func text(for count: Int, in period: Period) -> String {
        let text = switch change {
        case .up: "went up"
        case .down: "went down"
        case .same: "kept the same rank"
        case .droppedOut: "dropped out"
        case .new: count == 1 ? "is new" : "are new"
        case .unknown: "can't be compared"
        }
        return "\(DisplayText.count(count, "keyword")) \(text) \(since.text(in: period))"
    }
}

extension RankFilter {
    /// "Rank 1–10"
    var text: String {
        switch self {
        case .any: "Any rank"
        case .range(let range): "Rank \(range.text)"
        case .notRanked: "Not ranked"
        case .notChecked: "Not checked yet"
        }
    }

    /// Below a number.
    var label: String {
        if case .range(let range) = self { range.text } else { text }
    }

    /// "19 keywords rank 1 to 5"
    func text(for count: Int) -> String {
        let keywords = DisplayText.count(count, "keyword")
        switch self {
        case .any:
            return keywords
        case .range(let range):
            let limits = range.limits(in: Self.bounds)
            return "\(keywords) \(count == 1 ? "ranks" : "rank") \(limits.lowerBound) to \(limits.upperBound)"
        case .notRanked:
            return "\(keywords) \(count == 1 ? "is" : "are") not ranked"
        case .notChecked:
            return "\(keywords) \(count == 1 ? "is" : "are") not checked yet"
        }
    }
}

extension KeywordFigures.Subject {
    /// Below the number.
    var label: String {
        switch self {
        case .change(let filter): filter.change.label
        case .rank(let group): group.label
        }
    }

    /// The number and what it means as one sentence.
    func text(for count: Int, in period: Period) -> String {
        switch self {
        case .change(let filter): filter.text(for: count, in: period)
        case .rank(let group): group.text(for: count)
        }
    }
}

extension KeywordFigures.Median {
    /// "3" or "3.5"
    var rankText: String? {
        rank?.formatted(.number.precision(.fractionLength(0...1)))
    }

    /// "26 of 34 rank" or "0 checked"
    var label: String {
        guard checkedCount > 0 else { return "0 checked" }
        return "\(rankedCount.formatted()) of \(checkedCount.formatted()) \(checkedCount == 1 ? "ranks" : "rank")"
    }

    /// The numbers as one sentence.
    var text: String {
        guard checkedCount > 0 else { return "No median rank, 0 keywords checked" }
        let keywords = "\(rankedCount.formatted()) of \(DisplayText.count(checkedCount, "keyword")) \(checkedCount == 1 ? "ranks" : "rank")"
        return rankText.map { "Median rank \($0), \(keywords)" } ?? "No median rank, \(keywords)"
    }
}
