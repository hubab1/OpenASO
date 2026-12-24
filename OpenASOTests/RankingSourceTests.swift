import Foundation
import Testing
@testable import OpenASO

struct RankingSourceTests {
    @Test(arguments: [
        (RankingSource.appStoreWeb, "appStoreWeb"),
        (.appStoreWebFirst(0), "appStoreWebFirst0"),
        (.appStoreWebFirst(11), "appStoreWebFirst11"),
        (.iTunesFallback, "iTunesFallback"),
        (.importedFile, "importedFile"),
    ])
    func savedTextCanBeReadAgain(source: RankingSource, text: String) {
        #expect(source.rawValue == text)
        #expect(RankingSource(rawValue: text) == source)
    }

    @Test(arguments: ["", "appStoreWebFirst", "appStoreWebFirst-1", "appStoreWebFirstMany", "googlePlay"])
    func unknownTextIsNotASource(text: String) {
        #expect(RankingSource(rawValue: text) == nil)
    }

    @Test
    func everyRankKnowsWhereItComesFrom() {
        let joined = RankingSource.appStoreWebFirst(11)
        #expect(joined.isFromAppStorePage(rank: 1))
        #expect(joined.isFromAppStorePage(rank: 11))
        #expect(!joined.isFromAppStorePage(rank: 12))
        #expect(!joined.isFromAppStorePage(rank: nil))
        #expect(joined.origin(ofRank: 11) == .appStoreWeb)
        #expect(joined.origin(ofRank: 12) == .iTunesFallback)

        #expect(RankingSource.appStoreWeb.isFromAppStorePage(rank: 180))
        #expect(!RankingSource.iTunesFallback.isFromAppStorePage(rank: 1))
    }

    /// The number of apps on the page can be 11 in the morning and 12 in the
    /// evening. That must not make a second check for the same day.
    @Test
    func dayKeepsOneCheckWhenThePageGetsLonger() {
        let morning = Date(timeIntervalSince1970: 1_800_000_000)
        let evening = morning.addingTimeInterval(6 * 60 * 60)

        #expect(
            RankingCrawlRecord.makeObservationKey(
                queryKey: "query", observedAt: morning, source: .appStoreWebFirst(11)
            ) == RankingCrawlRecord.makeObservationKey(
                queryKey: "query", observedAt: evening, source: .appStoreWebFirst(12)
            )
        )
        let keys = [RankingSource.appStoreWeb, .appStoreWebFirst(11), .iTunesFallback].map {
            TrackedKeywordDailyRanking.makeSnapshotKey(trackIdentityKey: "app", searchedAt: morning, source: $0)
        }
        #expect(Set(keys).count == RankingSource.checksPerDay)
    }
}
