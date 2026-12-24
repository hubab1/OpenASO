import Foundation
import SwiftData

// V1–V7 stay frozen. V8 adds packed stores for the largest kinds of data. The
// upgrade empties the rows they replace: `RankingFact`, `RankingAppRevision`,
// `AppStoreScreenshot` and the texts of `AppStorefrontMetadata`. Those stay in
// the schema, but nothing reads or writes them any more.
//
// Keep new entity names alphabetically after "RankingFact". Core Data numbers
// entities by name, and renumbering a table rewrites every one of its rows.
enum OpenASOSchemaV8: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(8, 0, 0) }

    static var models: [any PersistentModel.Type] {
        OpenASOSchemaV7.models + [RankingResultChunk.self, StorefrontListingArchive.self]
    }

    /// Every stored result list of one query within one 32-day period.
    /// `RankingResultStore` owns the format and is the only reader and writer.
    @Model
    final class RankingResultChunk {
        #Index<RankingResultChunk>([\.queryKey, \.period])
        @Attribute(.unique) var identityKey: String
        var queryKey: String
        var period: Int
        var firstObservedAt: Date
        var lastObservedAt: Date
        var crawlCount: Int
        var rankedAppCount: Int
        var formatVersion: Int
        /// Crawl headers, app identifiers and positions. Enough for any rank.
        var lists: Data
        var listsByteCount: Int
        var listsChecksum: Int64
        /// Names, subtitles, sellers and bundle identifiers for those lists.
        var texts: Data
        var textsByteCount: Int
        var textsChecksum: Int64

        init(queryKey: String, period: Int) {
            self.identityKey = Self.key(queryKey: queryKey, period: period)
            self.queryKey = queryKey
            self.period = period
            self.firstObservedAt = .distantFuture
            self.lastObservedAt = .distantPast
            self.crawlCount = 0
            self.rankedAppCount = 0
            self.formatVersion = 0
            self.lists = Data()
            self.listsByteCount = 0
            self.listsChecksum = 0
            self.texts = Data()
            self.textsByteCount = 0
            self.textsChecksum = 0
        }

        static func key(queryKey: String, period: Int) -> String {
            "\(queryKey)::\(period)"
        }
    }

    /// Screenshots, description and release notes of one app in one storefront.
    /// `StorefrontListingStore` owns the format and is the only reader and writer.
    @Model
    final class StorefrontListingArchive {
        #Index<StorefrontListingArchive>([\.appStoreID])
        /// Same value as `AppStorefrontMetadata.identityKey`.
        @Attribute(.unique) var identityKey: String
        var appStoreID: Int64
        var storefront: String
        var formatVersion: Int
        var screenshotCount: Int
        var screenshots: Data
        var screenshotsByteCount: Int
        var screenshotsChecksum: Int64
        var texts: Data
        var textsByteCount: Int
        var textsChecksum: Int64

        init(identityKey: String, appStoreID: Int64, storefront: String) {
            self.identityKey = identityKey
            self.appStoreID = appStoreID
            self.storefront = storefront
            self.formatVersion = 0
            self.screenshotCount = 0
            self.screenshots = Data()
            self.screenshotsByteCount = 0
            self.screenshotsChecksum = 0
            self.texts = Data()
            self.textsByteCount = 0
            self.textsChecksum = 0
        }
    }
}

typealias RankingResultChunk = OpenASOSchemaV8.RankingResultChunk
typealias StorefrontListingArchive = OpenASOSchemaV8.StorefrontListingArchive
