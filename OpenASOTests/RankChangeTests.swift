import Testing
@testable import OpenASO

struct RankChangeTests {
    private static let joined = RankingSource.appStoreWebFirst(12)

    @Test
    func countsPlacesBetweenRanksOfTheSameList() {
        #expect(change(from: (9, Self.joined), to: (4, Self.joined)) == .places(5))
        #expect(change(from: (4, Self.joined), to: (4, .appStoreWeb)) == .places(0))
        #expect(change(from: (45, Self.joined), to: (47, .appStoreWebFirst(11))) == .places(-2))
        #expect(change(from: (3, .iTunesFallback), to: (1, .iTunesFallback)) == .places(2))
        #expect(change(from: (9, Self.joined), to: (4, Self.joined))?.places == 5)
    }

    @Test
    func doesNotCountTheStepFromOneListToTheOther() {
        // The app at 11 on the page is at 18 in the search service.
        #expect(change(from: (18, .iTunesFallback), to: (11, Self.joined)) == nil)
        #expect(change(from: (11, Self.joined), to: (18, .iTunesFallback)) == nil)
        #expect(change(from: (nil, .iTunesFallback), to: (3, Self.joined)) == nil)
        #expect(change(from: (3, Self.joined), to: (nil, .iTunesFallback)) == nil)
        // An app that the service has at 3 is at 14 when the page has 11
        // others that the service leaves out.
        #expect(change(from: (3, .iTunesFallback), to: (14, Self.joined)) == nil)
        #expect(change(from: (14, Self.joined), to: (3, .iTunesFallback)) == nil)
        #expect(change(from: (40, .appStoreWeb), to: (45, Self.joined)) == nil)
        // The page had one app less today, so the app can still be at 12.
        #expect(change(from: (12, Self.joined), to: (19, .appStoreWebFirst(11))) == nil)
        #expect(change(from: (19, .appStoreWebFirst(11)), to: (12, Self.joined)) == nil)
    }

    @Test
    func tellsTheDirectionWhenAnAppLeavesOrJoinsTheFirstApps() {
        #expect(change(from: (3, Self.joined), to: (30, Self.joined)) == .down)
        #expect(change(from: (3, Self.joined), to: (nil, Self.joined)) == .down)
        #expect(change(from: (30, Self.joined), to: (3, Self.joined)) == .up)
        #expect(change(from: (nil, Self.joined), to: (3, Self.joined)) == .up)
        #expect(change(from: (3, Self.joined), to: (30, Self.joined))?.places == nil)
    }

    @Test
    func tellsTheDirectionWhenAnAppLeavesOrJoinsTheResults() {
        #expect(change(from: (150, .iTunesFallback), to: (nil, Self.joined)) == .down)
        #expect(change(from: (nil, .iTunesFallback), to: (150, Self.joined)) == .up)
        #expect(change(from: (40, .appStoreWeb), to: (nil, .appStoreWeb)) == .down)
        #expect(change(from: (40, .iTunesFallback), to: (nil, .appStoreWeb)) == nil)
        #expect(change(from: (nil, Self.joined), to: (nil, Self.joined)) == nil)
    }

    @Test
    func periodStartsAtTheFirstCheckThatCanBeCompared() {
        let checks: [CheckedRank] = [
            .init(rank: 18, source: .iTunesFallback),
            .init(rank: 17, source: .iTunesFallback),
            .init(rank: 10, source: Self.joined),
            .init(rank: 9, source: Self.joined),
            .init(rank: 7, source: Self.joined),
        ]
        #expect(RankChange.over(checks) == .places(3))
        #expect(RankChange.over(checks.prefix(3)) == nil)
        #expect(RankChange.over(checks.prefix(1)) == nil)
        #expect(RankChange.over(checks.prefix(0)) == nil)
        #expect(RankChange.over([
            .init(rank: 45, source: .iTunesFallback),
            .init(rank: 48, source: Self.joined),
            .init(rank: 46, source: Self.joined),
        ]) == .places(2))
    }

    @Test
    func aRankFromAFileIsNotCompared() {
        #expect(change(from: (12, .importedFile), to: (10, .iTunesFallback)) == nil)
        #expect(change(from: (12, .importedFile), to: (nil, .appStoreWeb)) == nil)
        #expect(change(from: (nil, .appStoreWeb), to: (12, .importedFile)) == nil)
        #expect(RankChange.over([
            .init(rank: 18, source: .importedFile),
            .init(rank: 17, source: .iTunesFallback),
            .init(rank: 10, source: .iTunesFallback),
        ]) == .places(7))
    }

    @Test
    func periodWithoutARankAtBothEndsHasNoChange() {
        #expect(RankChange.over([
            .init(rank: nil, source: Self.joined),
            .init(rank: 40, source: Self.joined),
            .init(rank: nil, source: Self.joined),
        ]) == nil)
    }

    private func change(
        from earlier: (rank: Int?, source: RankingSource),
        to later: (rank: Int?, source: RankingSource)
    ) -> RankChange? {
        .between(
            CheckedRank(rank: earlier.rank, source: earlier.source),
            CheckedRank(rank: later.rank, source: later.source)
        )
    }
}
