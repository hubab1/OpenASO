import Foundation

/// Sorts values that can be missing. Rows without a value come last in both directions.
struct MissingLastComparator<Value: Comparable & Sendable>: SortComparator, Sendable {
    var order = SortOrder.forward

    func compare(_ lhs: Value?, _ rhs: Value?) -> ComparisonResult {
        switch (lhs, rhs) {
        case (nil, nil): return .orderedSame
        case (nil, _): return .orderedDescending
        case (_, nil): return .orderedAscending
        case let (lhs?, rhs?):
            if lhs == rhs { return .orderedSame }
            return (lhs < rhs) == (order == .forward) ? .orderedAscending : .orderedDescending
        }
    }
}
