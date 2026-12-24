import Foundation

/// The chosen period, and everything besides the country and the search that
/// limits the list of keywords.
struct KeywordWorkspaceState: Equatable {
    var period = Period.last7Days
    var selectedPlatformFilter = PlatformFilter.all
    var popularity = NumberRange()
    var rank = RankFilter.any
    var change: KeywordChangeFilter?
    /// Lists only the keywords whose last check failed.
    var showsOnlyFailedChecks = false

    var hasActiveFilters: Bool { self != KeywordWorkspaceState(period: period) }

    /// The period stays, because its menu shows it.
    mutating func resetFilters() { self = KeywordWorkspaceState(period: period) }

    /// The choices of the menu "Show". One of them replaces the other.
    enum Show: Hashable {
        case all
        case change(KeywordChangeFilter)
        case notRanked
        case notChecked
        case failedChecks
    }

    var show: Show {
        get {
            if showsOnlyFailedChecks { return .failedChecks }
            if let change { return .change(change) }
            return switch rank {
            case .notRanked: .notRanked
            case .notChecked: .notChecked
            case .any, .range: .all
            }
        }
        set {
            showsOnlyFailedChecks = newValue == .failedChecks
            change = if case .change(let filter) = newValue { filter } else { nil }
            switch newValue {
            case .notRanked: rank = .notRanked
            case .notChecked: rank = .notChecked
            // Limits that a person typed stay.
            case .all, .change, .failedChecks: rank.numbers = rank.numbers
            }
        }
    }
}

/// Two numbers that limit a value, as a person typed them. A missing one means
/// that there is no limit on this side.
struct NumberRange: Hashable, Sendable {
    var from: Int?
    var to: Int?

    init(from: Int? = nil, to: Int? = nil) {
        self.from = from
        self.to = to
    }

    init(_ range: ClosedRange<Int>) {
        self.init(from: range.lowerBound, to: range.upperBound)
    }

    var isEmpty: Bool { from == nil && to == nil }

    /// The same limits, the smaller number first.
    var inOrder: NumberRange {
        guard let from, let to, from > to else { return self }
        return NumberRange(from: to, to: from)
    }

    /// A missing value only passes when there is no limit.
    func contains(_ value: Int?) -> Bool {
        guard !isEmpty else { return true }
        guard let value else { return false }
        let limits = inOrder
        return value >= limits.from ?? .min && value <= limits.to ?? .max
    }

    /// The limits as numbers, with the ends of `bounds` where there is none.
    func limits(in bounds: ClosedRange<Int>) -> ClosedRange<Int> {
        let limits = inOrder
        let from = min(max(limits.from ?? bounds.lowerBound, bounds.lowerBound), bounds.upperBound)
        return from...max(from, min(limits.to ?? bounds.upperBound, bounds.upperBound))
    }

    /// "60–100", "from 60" or "up to 40".
    var text: String {
        let limits = inOrder
        return switch (limits.from, limits.to) {
        case (let from?, let to?): from == to ? "\(from)" : "\(from)–\(to)"
        case (let from?, nil): "from \(from)"
        case (nil, let to?): "up to \(to)"
        case (nil, nil): ""
        }
    }
}

/// Which ranks are listed.
enum RankFilter: Hashable, Sendable {
    case any
    case range(NumberRange)
    /// Checked, but not among the results.
    case notRanked
    case notChecked

    static let bounds = 1...SearchRankingCrawl.fullKeywordRankingLimit
    /// The groups that ranks are counted in.
    static let groups = [1...5, 6...25, 26...100, 101...bounds.upperBound]
    static let allRanks = RankFilter.range(NumberRange(bounds))

    /// What the two fields show. Empty fields mean that there is no limit.
    var numbers: NumberRange {
        get { if case .range(let range) = self { range } else { NumberRange() } }
        set { self = newValue.isEmpty ? .any : .range(newValue) }
    }

    func matches(_ row: KeywordWorkspaceRow) -> Bool {
        matches(rank: row.currentRank, isChecked: row.latestSnapshot != nil)
    }

    func matches(rank: Int?, isChecked: Bool) -> Bool {
        switch self {
        case .any: true
        case .range(let range): range.contains(rank)
        case .notRanked: isChecked && rank == nil
        case .notChecked: !isChecked
        }
    }

    // MARK: - Numbers above the table

    /// False for limits such as 2 to 40, which none of the numbers stands for.
    var isGroup: Bool {
        guard case .range(let range) = self else { return true }
        let limits = range.limits(in: Self.bounds)
        return limits == Self.bounds || Self.groups.contains(limits)
    }

    /// Whether the list has only keywords of this number, so that a click on it
    /// takes the filter away.
    func isWithin(_ group: RankFilter) -> Bool {
        guard case .range(let range) = self, case .range(let groupRange) = group else { return self == group }
        let (limits, groupLimits) = (range.limits(in: Self.bounds), groupRange.limits(in: Self.bounds))
        return isGroup ? limits == groupLimits : limits.clamped(to: groupLimits) == limits
    }

    /// Lists the keywords that a number stands for, or all when it already did.
    /// Typed limits stay, because they are part of the number.
    mutating func toggle(_ group: RankFilter) {
        if isWithin(group) {
            self = .any
        } else if !isGroup, case .range(let range) = self, case .range(let groupRange) = group {
            let limits = range.limits(in: Self.bounds).clamped(to: groupRange.limits(in: Self.bounds))
            self = .range(NumberRange(limits))
        } else {
            self = group
        }
    }
}
