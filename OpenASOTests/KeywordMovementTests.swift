import Foundation
import Testing
@testable import OpenASO

struct KeywordMovementTests {
    @Test func countsThePlacesBetweenTheFirstAndTheLastCheck() {
        #expect(movement(12, 9, 7) == .up(5))
        #expect(movement(3, 8, 4) == .down(1))
        #expect(movement(4, 9, 4) == .same)
    }

    @Test func aKeywordThatLeftTheResultsDroppedOut() {
        #expect(movement(12, 9, nil) == .droppedOut(from: 9))
        // Also when it only appeared in between.
        #expect(movement(nil, 9, nil) == .droppedOut(from: 9))
    }

    @Test func aKeywordThatEnteredTheResultsIsNew() {
        #expect(movement(nil, 40, 38) == .new)
    }

    @Test func thereIsNoMovementWithoutTwoChecksOrARank() {
        #expect(movement() == nil)
        #expect(movement(4) == nil)
        #expect(movement(nil, nil) == nil)
    }

    @Test func ranksOfDifferentListsAreNotSubtracted() {
        let checks = [check(11, .appStoreWeb), check(18, .iTunesFallback)]
        #expect(KeywordMovement(checks) == nil)
        // The first check of the same kind counts.
        #expect(KeywordMovement([check(20, .iTunesFallback)] + checks) == .up(2))
    }

    @Test func theOrderPutsGainsBeforeLosses() {
        let movements: [KeywordMovement] = [.droppedOut(from: 3), .same, .down(2), .new, .up(nil), .up(9), .droppedOut(from: 80)]
        #expect(movements.sorted { $0.sortValue > $1.sortValue } == [
            .new, .up(9), .up(nil), .same, .down(2), .droppedOut(from: 80), .droppedOut(from: 3)
        ])
    }

    @Test func thePlacesAreOnlyKnownBetweenTwoRanks() {
        #expect(movement(12, 7)?.places == 5)
        #expect(movement(7, 12)?.places == -5)
        #expect(movement(7, 7)?.places == 0)
        #expect(movement(7, nil)?.places == nil)
        #expect(movement(nil, 7)?.places == nil)
        #expect(KeywordMovement.up(nil).places == nil)
    }

    private func movement(_ ranks: Int?...) -> KeywordMovement? {
        KeywordMovement(ranks.map { check($0, .appStoreWeb) })
    }

    private func check(_ rank: Int?, _ source: RankingSource) -> KeywordRankingCrawlSummary {
        KeywordRankingCrawlSummary(id: UUID().uuidString, rank: rank, searchedAt: .now, source: source, resultCount: 100)
    }
}
