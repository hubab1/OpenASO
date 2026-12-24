import Foundation
import Testing
@testable import OpenASO

struct NewRatingsTests {
    private let now = Date(timeIntervalSince1970: 1_798_000_000)

    /// - Parameter counts: The number of ratings by the age of the check in days.
    private func newRatings(_ counts: [Int: Int]) -> NewRatings {
        let checks = counts.map { age, count in
            let day = LatestAppRating.ratingDateString(for: now.addingTimeInterval(TimeInterval(-age) * 86_400))
            return NewRatings.Check(day: day, ratingCount: count)
        }
        return NewRatings(checks: checks, calendar: RatingCalendar(now: now))
    }

    @Test
    func thirtyDaysOfChecksGiveTheTotalAndABarForEveryTwoDays() {
        let result = newRatings(Dictionary(uniqueKeysWithValues: (0 ... 30).map { ($0, 1_000 - $0 * 10) }))

        #expect(result.total == 300)
        #expect(result.coveredDays == 30)
        #expect(result.bars == Array(repeating: 10, count: 15))
        #expect(result.explanation == "300 new ratings in the last 30 days")
    }

    @Test
    func checksFromBeforeThe30DaysDoNotCount() {
        let result = newRatings([90: 10, 45: 500, 20: 800, 10: 900, 0: 950])

        #expect(result.total == 150)
        #expect(result.coveredDays == 20)
        #expect(result.explanation == "150 new ratings so far. There are checks for 20 of 30 days.")
    }

    @Test
    func missingDaysShareTheirRatingsAndDaysBeforeTheFirstCheckStayEmpty() {
        let result = newRatings([8: 100, 2: 160, 0: 170])

        #expect(result.total == 70)
        #expect(result.bars.prefix(11).allSatisfy { $0 == nil })
        #expect(result.bars.suffix(4) == [10, 10, 10, 5])
    }

    @Test
    func ratingsThatAppleRemovedAreNoNewOnes() {
        let result = newRatings([4: 100, 2: 40, 0: 45])

        #expect(result.total == 5)
        #expect(result.bars.suffix(2) == [0, 2.5])
    }

    @Test
    func anAppWithoutNewRatingsHasBarsOfZeroAndNotNone() {
        let result = newRatings([4: 7, 0: 7])

        #expect(result.total == 0)
        #expect(result.bars.suffix(2) == [0, 0])
        #expect(result.explanation == "0 new ratings so far. There are checks for 4 of 30 days.")
    }

    @Test
    func beforeTodaysCheckThe30DaysEndYesterday() {
        let result = newRatings([31: 0, 1: 60])

        #expect(result.total == 60)
        #expect(result.coveredDays == 30)
        #expect(result.bars == Array(repeating: 2, count: 15))
    }

    @Test(arguments: [[:], [0: 500], [40: 100, 35: 200]])
    func lessThanTwoRecentChecksSayNothing(counts: [Int: Int]) {
        let result = newRatings(counts)

        #expect(result.total == nil)
        #expect(result.bars.allSatisfy { $0 == nil })
        #expect(result.explanation == "New ratings are not known yet. That takes checks on two different days.")
    }
}
