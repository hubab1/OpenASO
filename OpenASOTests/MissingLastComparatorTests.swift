import Foundation
import Testing
@testable import OpenASO

struct MissingLastComparatorTests {
    @Test(arguments: [(SortOrder.forward, [1, 2, 3, nil, nil]), (.reverse, [3, 2, 1, nil, nil])])
    func missingValuesAreLastInBothDirections(order: SortOrder, expected: [Int?]) {
        let values: [Int?] = [nil, 2, nil, 3, 1]
        #expect(values.sorted(using: MissingLastComparator<Int>(order: order)) == expected)
    }
}
