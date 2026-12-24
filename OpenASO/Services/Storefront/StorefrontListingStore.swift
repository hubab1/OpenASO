import Foundation
import SwiftData

/// One screenshot as a storefront listed it.
struct ListingScreenshot: Equatable, Sendable {
    let platformRaw: String
    let displayTypeRaw: String
    let sortOrder: Int
    let urlString: String
    let width: Int?
    let height: Int?
    var sourceRaw: String
    var lastFetchedAt: Date
    /// Only set when the stored key does not follow from the other fields.
    var identityKeyOverride: String?

    var source: AppStorefrontMetadataSource {
        AppStorefrontMetadataSource(rawValue: sourceRaw) ?? .iTunesSearch
    }

    func identityKey(appStoreID: Int64, storefront: String) -> String {
        identityKeyOverride ?? AppStoreScreenshot.makeIdentityKey(
            appStoreID: appStoreID, storefront: storefront, platformRaw: platformRaw,
            displayTypeRaw: displayTypeRaw, sortOrder: sortOrder, urlString: urlString
        )
    }
}

/// The large parts of one app's page in one storefront. They are only read
/// for a single page or an export, so they stay out of the metadata rows.
struct StorefrontListing: ExactlyPacked, Sendable {
    /// Sorted by platform, display type, order and address.
    private(set) var screenshots: [ListingScreenshot] = []
    var descriptionText: String?
    var releaseNotes: String?

    init(screenshots: [ListingScreenshot] = [], descriptionText: String? = nil, releaseNotes: String? = nil) {
        self.descriptionText = descriptionText
        self.releaseNotes = releaseNotes
        setScreenshots(screenshots)
    }

    mutating func setScreenshots(_ values: [ListingScreenshot]) {
        screenshots = values.sorted {
            ($0.platformRaw, $0.displayTypeRaw, $0.sortOrder, $0.urlString)
                < ($1.platformRaw, $1.displayTypeRaw, $1.sortOrder, $1.urlString)
        }
    }

    var texts: [String?] {
        screenshots.flatMap { [$0.platformRaw, $0.displayTypeRaw, $0.urlString, $0.sourceRaw, $0.identityKeyOverride] }
            + [descriptionText, releaseNotes]
    }
}

/// Everything one `StorefrontListingArchive` row holds, independent of its model.
struct PackedStorefrontListing: Equatable, Sendable {
    let identityKey: String
    let appStoreID: Int64
    let storefront: String
    let formatVersion: Int
    let screenshotCount: Int
    let screenshots: PackedPayload
    let texts: PackedPayload
}

extension PackedStorefrontListing {
    /// `pageDate` is the page's `AppStorefrontMetadata.lastFetchedAt`.
    init(
        identityKey: String, appStoreID: Int64, storefront: String, listing: StorefrontListing, pageDate: Date
    ) throws {
        self.identityKey = identityKey
        self.appStoreID = appStoreID
        self.storefront = storefront
        formatVersion = StorefrontListingStore.formatVersion
        screenshotCount = listing.screenshots.count
        screenshots = try PackedPayload(packing: Self.encode(listing.screenshots, pageDate: pageDate))
        texts = try PackedPayload(packing: Self.encode(description: listing.descriptionText, notes: listing.releaseNotes))
        guard try self.listing(pageDate: pageDate).isIdentical(to: listing) else { throw PackedPayloadError.damaged }
    }

    /// Whether packing this listing would give the same row.
    func holds(_ listing: StorefrontListing, pageDate: Date) -> Bool {
        formatVersion == StorefrontListingStore.formatVersion
            && screenshots.holds(Self.encode(listing.screenshots, pageDate: pageDate))
            && texts.holds(Self.encode(description: listing.descriptionText, notes: listing.releaseNotes))
    }

    init(_ archive: StorefrontListingArchive) {
        identityKey = archive.identityKey
        appStoreID = archive.appStoreID
        storefront = archive.storefront
        formatVersion = archive.formatVersion
        screenshotCount = archive.screenshotCount
        screenshots = PackedPayload(
            data: archive.screenshots, byteCount: archive.screenshotsByteCount, checksum: archive.screenshotsChecksum
        )
        texts = PackedPayload(data: archive.texts, byteCount: archive.textsByteCount, checksum: archive.textsChecksum)
    }

    func listing(pageDate: Date) throws -> StorefrontListing {
        guard formatVersion == StorefrontListingStore.formatVersion else {
            throw PackedPayloadError.unsupportedVersion(formatVersion)
        }
        let screenshots = try Self.decodeScreenshots(screenshots.unpacked(), pageDate: pageDate)
        guard screenshots.count == screenshotCount else { throw PackedPayloadError.damaged }
        var reader = PackedReader(try texts.unpacked())
        let listing = StorefrontListing(
            screenshots: screenshots, descriptionText: try reader.readOptionalString(),
            releaseNotes: try reader.readOptionalString()
        )
        guard reader.isAtEnd else { throw PackedPayloadError.damaged }
        return listing
    }

    func apply(to archive: StorefrontListingArchive) {
        archive.formatVersion = formatVersion
        archive.screenshotCount = screenshotCount
        archive.screenshots = screenshots.data
        archive.screenshotsByteCount = screenshots.byteCount
        archive.screenshotsChecksum = screenshots.checksum
        archive.texts = texts.data
        archive.textsByteCount = texts.byteCount
        archive.textsChecksum = texts.checksum
    }

    private static func encode(description: String?, notes: String?) -> [UInt8] {
        var writer = PackedWriter()
        writer.append(optionalString: description)
        writer.append(optionalString: notes)
        return writer.bytes
    }

    // Screenshots of one platform come from one request, so they share their
    // platform, display type, source and date. Each run of equal values is
    // written once, followed by its screenshots.
    //
    // Nearly all runs were fetched together with their page. They have no date
    // of their own, so finding an unchanged page again only moves the date of
    // the page and leaves its listing alone.
    private static let hasExplicitOrder: UInt8 = 1
    private static let hasSizes: UInt8 = 2
    private static let hasExplicitKeys: UInt8 = 4
    private static let hasOwnDate: UInt8 = 8

    private static func encode(_ screenshots: [ListingScreenshot], pageDate: Date) -> [UInt8] {
        let runs = screenshots.runs
        var writer = PackedWriter()
        writer.append(count: runs.count)
        for run in runs {
            let first = run[run.startIndex]
            writer.append(string: first.platformRaw)
            writer.append(string: first.displayTypeRaw)
            writer.append(string: first.sourceRaw)
            var flags: UInt8 = first.lastFetchedAt == pageDate ? 0 : hasOwnDate
            if run.enumerated().contains(where: { $1.sortOrder != $0 }) { flags |= hasExplicitOrder }
            if run.contains(where: { $0.width != nil || $0.height != nil }) { flags |= hasSizes }
            if run.contains(where: { $0.identityKeyOverride != nil }) { flags |= hasExplicitKeys }
            writer.append(byte: flags)
            if flags & hasOwnDate != 0 { writer.append(date: first.lastFetchedAt) }
            writer.append(count: run.count)
            for screenshot in run {
                writer.append(string: screenshot.urlString)
                if flags & hasExplicitOrder != 0 { writer.append(number: Int64(screenshot.sortOrder)) }
                if flags & hasSizes != 0 {
                    writer.append(optionalNumber: screenshot.width.map(Int64.init))
                    writer.append(optionalNumber: screenshot.height.map(Int64.init))
                }
                if flags & hasExplicitKeys != 0 { writer.append(optionalString: screenshot.identityKeyOverride) }
            }
        }
        return writer.bytes
    }

    private static func decodeScreenshots(_ bytes: [UInt8], pageDate: Date) throws -> [ListingScreenshot] {
        var reader = PackedReader(bytes)
        var result: [ListingScreenshot] = []
        for _ in 0..<(try reader.readElementCount()) {
            let platform = try reader.readString()
            let displayType = try reader.readString()
            let source = try reader.readString()
            let flags = try reader.readByte()
            let date = flags & hasOwnDate == 0 ? pageDate : try reader.readDate()
            for index in 0..<(try reader.readElementCount()) {
                let address = try reader.readString()
                let order = flags & hasExplicitOrder == 0 ? index : Int(try reader.readNumber())
                let width = flags & hasSizes == 0 ? nil : try reader.readOptionalNumber().map(Int.init)
                let height = flags & hasSizes == 0 ? nil : try reader.readOptionalNumber().map(Int.init)
                result.append(ListingScreenshot(
                    platformRaw: platform, displayTypeRaw: displayType, sortOrder: order, urlString: address,
                    width: width, height: height, sourceRaw: source, lastFetchedAt: date,
                    identityKeyOverride: flags & hasExplicitKeys == 0 ? nil : try reader.readOptionalString()
                ))
            }
        }
        guard reader.isAtEnd else { throw PackedPayloadError.damaged }
        return result
    }
}

private extension Array where Element == ListingScreenshot {
    /// Consecutive screenshots that share the values of one group header.
    var runs: [ArraySlice<ListingScreenshot>] {
        var result: [ArraySlice<ListingScreenshot>] = []
        var start = startIndex
        for index in indices where index + 1 == endIndex || !self[index].sharesHeader(with: self[index + 1]) {
            result.append(self[start...index])
            start = index + 1
        }
        return result
    }
}

private extension ListingScreenshot {
    func sharesHeader(with other: ListingScreenshot) -> Bool {
        ExactText(platformRaw) == ExactText(other.platformRaw)
            && ExactText(displayTypeRaw) == ExactText(other.displayTypeRaw)
            && ExactText(sourceRaw) == ExactText(other.sourceRaw) && lastFetchedAt == other.lastFetchedAt
    }
}

/// Reads and writes the packed listings of `StorefrontListingArchive`.
///
/// Most screenshots have the date of their page, `AppStorefrontMetadata.lastFetchedAt`.
/// Whoever moves that date has to save the listing again, so that screenshots
/// which were not found again keep the date they had.
///
/// `AppStorefrontMetadata` still has columns for this data. They have been
/// empty since schema V8, so nothing may read or write them any more.
enum StorefrontListingStore {
    static let formatVersion = 1
    private static let fetchBatchSize = 500

    // MARK: - Reading

    /// Listings of these pages by `AppStorefrontMetadata.identityKey`.
    static func listings(
        of pages: [AppStorefrontMetadata], in context: ModelContext
    ) throws -> [String: StorefrontListing] {
        try listings(in: archives(of: pages, in: reader(for: context)).values, of: pages)
    }

    /// Every listing of one app by storefront.
    static func listings(appStoreID: Int64, in context: ModelContext) throws -> [String: StorefrontListing] {
        let context = reader(for: context)
        // The pages come first. If they change in between, a screenshot can get
        // an older date than it has, but never a newer one.
        var pageDescriptor = FetchDescriptor<AppStorefrontMetadata>(
            predicate: #Predicate { $0.appStoreID == appStoreID }
        )
        pageDescriptor.propertiesToFetch = [\.identityKey, \.storefront, \.lastFetchedAt]
        let pages = try context.fetch(pageDescriptor)
        let listings = try listings(in: context.fetch(FetchDescriptor<StorefrontListingArchive>(
            predicate: #Predicate { $0.appStoreID == appStoreID }
        )), of: pages)
        return Dictionary(pages.compactMap { page in
            listings[page.identityKey].map { (page.storefront, $0) }
        }, uniquingKeysWith: { first, _ in first })
    }

    /// Expands the archives of these pages.
    static func listings(
        in archives: some Collection<StorefrontListingArchive>, of pages: [AppStorefrontMetadata]
    ) throws -> [String: StorefrontListing] {
        let dates = Dictionary(pages.map { ($0.identityKey, $0.lastFetchedAt) }, uniquingKeysWith: { first, _ in first })
        let packed = archives.compactMap { archive in
            dates[archive.identityKey].map { (listing: PackedStorefrontListing(archive), pageDate: $0) }
        }
        return try Dictionary(packed.concurrentMap {
            ($0.listing.identityKey, try $0.listing.listing(pageDate: $0.pageDate))
        }, uniquingKeysWith: { first, _ in first })
    }

    /// Screenshot totals by app, without expanding anything.
    static func screenshotCounts(appStoreIDs: [Int64], in context: ModelContext) throws -> [Int64: Int] {
        var descriptor = FetchDescriptor<StorefrontListingArchive>(
            predicate: #Predicate { appStoreIDs.contains($0.appStoreID) }
        )
        descriptor.propertiesToFetch = [\.appStoreID, \.screenshotCount]
        return try reader(for: context).fetch(descriptor).reduce(into: [:]) {
            $0[$1.appStoreID, default: 0] += $1.screenshotCount
        }
    }

    /// Archives are rewritten in place, also by other processes, and a context
    /// keeps the values it read first. Read from a new context unless the
    /// caller's own transaction has changes that are not saved yet.
    private static func reader(for context: ModelContext) -> ModelContext {
        context.hasChanges ? context : ModelContext(context.container)
    }

    // MARK: - Writing

    /// Rows to change in the caller's own transaction.
    static func archives(
        of pages: [AppStorefrontMetadata], in context: ModelContext
    ) throws -> [String: StorefrontListingArchive] {
        let identityKeys = Array(Set(pages.map(\.identityKey)))
        return try Dictionary(uniqueKeysWithValues: identityKeys.batches(of: fetchBatchSize).flatMap { keys in
            try context.fetch(FetchDescriptor<StorefrontListingArchive>(
                predicate: #Predicate { keys.contains($0.identityKey) }
            )).map { ($0.identityKey, $0) }
        })
    }

    /// Stores a page's complete listing, unless the archive already holds
    /// exactly that. The caller owns the transaction.
    @discardableResult
    static func save(
        _ listing: StorefrontListing, for metadata: AppStorefrontMetadata,
        to archive: StorefrontListingArchive?, in context: ModelContext
    ) throws -> StorefrontListingArchive {
        let pageDate = metadata.lastFetchedAt
        if let archive, PackedStorefrontListing(archive).holds(listing, pageDate: pageDate) { return archive }
        let packed = try PackedStorefrontListing(
            identityKey: metadata.identityKey, appStoreID: metadata.appStoreID,
            storefront: metadata.storefront, listing: listing, pageDate: pageDate
        )
        let target = archive ?? StorefrontListingArchive(
            identityKey: metadata.identityKey, appStoreID: metadata.appStoreID, storefront: metadata.storefront
        )
        packed.apply(to: target)
        if archive == nil { context.insert(target) }
        return target
    }
}
