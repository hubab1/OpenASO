import Foundation
import SwiftData

/// When stored data was last found unchanged. Its stored dates only move every
/// `unchangedEvidenceDateInterval`, but a response from before that moment that
/// comes in late must still not replace the data.
///
/// Other processes only see the stored dates, so for them such a response can
/// still win when it is newer than those.
private final class ConfirmedEvidenceDates: @unchecked Sendable {
    /// `NSCache` can be used from any thread.
    private let dates = NSCache<NSString, NSDate>()

    init() { dates.countLimit = 20_000 }

    func latest(_ key: String, stored: Date) -> Date {
        max(stored, dates.object(forKey: Self.key(key, stored: stored)) as Date? ?? stored)
    }

    func confirm(_ key: String, stored: Date, at date: Date) {
        dates.setObject(max(latest(key, stored: stored), date) as NSDate, forKey: Self.key(key, stored: stored))
    }

    /// Other data in the same place has another stored date. So what a failed
    /// save confirmed does not count for the data that is still there.
    private static func key(_ key: String, stored: Date) -> NSString {
        "\(key)::\(stored.timeIntervalSinceReferenceDate)" as NSString
    }
}

struct RankingMetadataEnrichmentRequest: Hashable, Sendable {
    let appStoreID: Int64
    let storefront: String
    let platform: AppPlatform
}

final class AppCatalogService: Sendable {
    private let appResolver: any AppResolver
    /// The packed App Store pages must only change in its transactions. A
    /// context of a window can hold old rows and would save them over newer ones.
    private let modelStore: BackgroundModelStore?
    private let confirmedDates = ConfirmedEvidenceDates()

    init(appResolver: any AppResolver, modelStore: BackgroundModelStore? = nil) {
        self.appResolver = appResolver
        self.modelStore = modelStore
    }

    /// One refresh meets the same app in the results of many keywords. While
    /// its page is unchanged, only move a stored date that is at least this
    /// old. A page that changed always gets its exact date.
    static let unchangedEvidenceDateInterval: TimeInterval = 60 * 60

    struct SearchRankingPageCache {
        fileprivate var storeAppsByID: [Int64: StoreApp]
        fileprivate var storefrontMetadataByIdentityKey: [String: AppStorefrontMetadata]
        fileprivate var listingsByIdentityKey: [String: StoredListing]
    }

    fileprivate struct StoredListing {
        var listing = StorefrontListing()
        var archive: StorefrontListingArchive?
        /// The date of the page when this was read or stored.
        var pageDate: Date?
    }

    @discardableResult
    func upsertStoreApp(
        from resolvedApp: ResolvedApp,
        storefrontCode: String? = nil,
        canonicalStorefrontCode: String? = nil,
        in modelContext: ModelContext
    ) throws -> StoreApp {
        let normalizedStorefront = normalizedStorefrontCode(storefrontCode)
        let normalizedCanonicalStorefront = normalizedStorefrontCode(
            canonicalStorefrontCode ?? normalizedStorefront
        )
        let enforcesCanonicalStorefront = canonicalStorefrontCode != nil
        let payloadIsCanonical = normalizedStorefront == normalizedCanonicalStorefront
        let storeApp: StoreApp
        if let existing = try fetchStoreApp(appStoreID: resolvedApp.appStoreID, in: modelContext) {
            storeApp = existing
        } else if !enforcesCanonicalStorefront || payloadIsCanonical {
            storeApp = StoreApp(
                appStoreID: resolvedApp.appStoreID,
                bundleID: resolvedApp.bundleID,
                name: resolvedApp.name,
                subtitle: resolvedApp.subtitle,
                sellerName: resolvedApp.sellerName,
                iconURLString: resolvedApp.iconURLString,
                defaultStorefront: normalizedCanonicalStorefront,
                supportedLanguageCodes: normalizedLanguageCodes(resolvedApp.supportedLanguageCodes),
                supportedLanguageCodesSource: .iTunesLookup,
                supportedLanguageCodesFetchedAt: resolvedApp.supportedLanguageCodes.isEmpty ? nil : .now,
                releaseDate: resolvedApp.releaseDate,
                currentVersionReleaseDate: resolvedApp.currentVersionReleaseDate,
                version: resolvedApp.version,
                primaryGenreID: resolvedApp.primaryGenreID,
                primaryGenreName: resolvedApp.primaryGenreName,
                defaultPlatform: resolvedApp.defaultPlatform
            )
            modelContext.insert(storeApp)
        } else {
            storeApp = StoreApp(
                appStoreID: resolvedApp.appStoreID,
                bundleID: nil,
                name: "App \(resolvedApp.appStoreID)",
                sellerName: nil,
                iconURLString: nil,
                defaultStorefront: normalizedCanonicalStorefront,
                defaultPlatform: .iphone,
                lastMetadataRefreshAt: .distantPast
            )
            modelContext.insert(storeApp)
        }
        repairCanonicalStorefront(
            storeApp,
            canonicalStorefrontCode: canonicalStorefrontCode
        )

        update(
            storeApp,
            storefront: normalizedStorefront,
            bundleID: resolvedApp.bundleID,
            name: resolvedApp.name,
            subtitle: resolvedApp.subtitle,
            sellerName: resolvedApp.sellerName,
            iconURLString: resolvedApp.iconURLString,
            supportedLanguageCodes: resolvedApp.supportedLanguageCodes,
            supportedLanguageCodesSource: .iTunesLookup,
            releaseDate: resolvedApp.releaseDate,
            currentVersionReleaseDate: resolvedApp.currentVersionReleaseDate,
            version: resolvedApp.version,
            primaryGenreID: resolvedApp.primaryGenreID,
            primaryGenreName: resolvedApp.primaryGenreName,
            // Apple only says that an app is for the Mac. Any other device was chosen by a person and stays.
            defaultPlatform: resolvedApp.defaultPlatform == .mac ? .mac : nil,
            allowsNoncanonicalFallback: !enforcesCanonicalStorefront
        )
        try upsertStorefrontMetadata(
            from: resolvedApp,
            storefront: normalizedStorefront,
            storeApp: storeApp,
            in: modelContext
        )

        return storeApp
    }

    @discardableResult
    func upsertStoreApp(
        from item: SearchRankingItem,
        storefrontCode: String? = nil,
        rankingSource: RankingSource,
        fetchedAt: Date,
        requestedPlatform: AppPlatform,
        in modelContext: ModelContext
    ) throws -> StoreApp {
        var cache = try makeSearchRankingPageCache(
            items: [item],
            storefrontCode: storefrontCode,
            in: modelContext
        )
        return try upsertStoreApp(
            from: item,
            storefrontCode: storefrontCode,
            rankingSource: rankingSource,
            fetchedAt: fetchedAt,
            requestedPlatform: requestedPlatform,
            in: modelContext,
            cache: &cache
        )
    }

    func makeSearchRankingPageCache(
        items: [SearchRankingItem],
        storefrontCode: String?,
        in modelContext: ModelContext
    ) throws -> SearchRankingPageCache {
        let normalizedStorefront = normalizedStorefrontCode(storefrontCode)
        let appStoreIDs = Array(Set(items.map(\.appStoreID)))
        let metadataIdentityKeys = appStoreIDs.map {
            AppStorefrontMetadata.makeIdentityKey(appStoreID: $0, storefront: normalizedStorefront)
        }
        let pages = try fetchStorefrontMetadata(identityKeys: metadataIdentityKeys, in: modelContext)

        return SearchRankingPageCache(
            storeAppsByID: try fetchStoreApps(appStoreIDs: appStoreIDs, in: modelContext),
            storefrontMetadataByIdentityKey: pages,
            listingsByIdentityKey: try fetchListings(of: Array(pages.values), in: modelContext)
        )
    }

    @discardableResult
    func upsertStoreApp(
        from item: SearchRankingItem,
        storefrontCode: String? = nil,
        rankingSource: RankingSource,
        fetchedAt: Date,
        requestedPlatform: AppPlatform,
        in modelContext: ModelContext,
        cache: inout SearchRankingPageCache
    ) throws -> StoreApp {
        let normalizedStorefront = normalizedStorefrontCode(storefrontCode)
        let storefrontMetadataIdentityKey = AppStorefrontMetadata.makeIdentityKey(
            appStoreID: item.appStoreID,
            storefront: normalizedStorefront
        )
        let storefrontMetadataFetchedAt = cache.storefrontMetadataByIdentityKey[storefrontMetadataIdentityKey].map {
            confirmedDates.latest(storefrontMetadataIdentityKey, stored: $0.lastFetchedAt)
        }
        let metadataSource = metadataSource(for: item, from: rankingSource)
        let storeApp: StoreApp
        let isExisting: Bool
        if let existing = try cache.storeAppsByID[item.appStoreID] ?? fetchStoreApp(appStoreID: item.appStoreID, in: modelContext) {
            storeApp = existing
            cache.storeAppsByID[item.appStoreID] = existing
            isExisting = true
        } else {
            storeApp = StoreApp(
                appStoreID: item.appStoreID,
                bundleID: item.bundleID,
                name: item.name,
                subtitle: item.subtitle,
                sellerName: item.sellerName,
                iconURLString: item.iconURLString,
                defaultStorefront: normalizedStorefront,
                supportedLanguageCodes: normalizedLanguageCodes(item.supportedLanguageCodes),
                supportedLanguageCodesSource: metadataSource,
                supportedLanguageCodesFetchedAt: item.supportedLanguageCodes.isEmpty ? nil : fetchedAt,
                releaseDate: item.releaseDate,
                currentVersionReleaseDate: item.currentVersionReleaseDate,
                version: item.version,
                primaryGenreID: item.primaryGenreID,
                primaryGenreName: item.primaryGenreName,
                defaultPlatform: requestedPlatform,
                lastMetadataRefreshAt: fetchedAt
            )
            modelContext.insert(storeApp)
            cache.storeAppsByID[item.appStoreID] = storeApp
            isExisting = false
        }

        update(
            storeApp,
            storefront: normalizedStorefront,
            bundleID: item.bundleID,
            name: item.name,
            subtitle: item.subtitle,
            sellerName: item.sellerName,
            iconURLString: item.iconURLString,
            supportedLanguageCodes: item.supportedLanguageCodes,
            supportedLanguageCodesSource: metadataSource,
            supportedLanguageCodesFetchedAt: fetchedAt,
            releaseDate: item.releaseDate,
            currentVersionReleaseDate: item.currentVersionReleaseDate,
            version: item.version,
            primaryGenreID: item.primaryGenreID,
            primaryGenreName: item.primaryGenreName,
            defaultPlatform: isExisting ? nil : requestedPlatform,
            fetchedAt: fetchedAt,
            storefrontMetadataFetchedAt: storefrontMetadataFetchedAt,
            allowsNoncanonicalGlobalEvidence: true,
            dateInterval: Self.unchangedEvidenceDateInterval
        )
        try upsertStorefrontMetadata(
            from: item,
            storefront: normalizedStorefront,
            source: metadataSource,
            fetchedAt: fetchedAt,
            requestedPlatform: requestedPlatform,
            storeApp: storeApp,
            in: modelContext,
            cache: &cache
        )

        return storeApp
    }

    func upsertStoreApps(from resolvedApps: [ResolvedApp], in modelContext: ModelContext) throws {
        for resolvedApp in resolvedApps {
            _ = try upsertStoreApp(from: resolvedApp, in: modelContext)
        }
    }

    func upsertStoreApps(
        from items: [SearchRankingItem],
        rankingSource: RankingSource,
        fetchedAt: Date,
        requestedPlatform: AppPlatform,
        in modelContext: ModelContext
    ) throws {
        for item in items {
            _ = try upsertStoreApp(
                from: item,
                rankingSource: rankingSource,
                fetchedAt: fetchedAt,
                requestedPlatform: requestedPlatform,
                in: modelContext
            )
        }
    }

    @discardableResult
    func upsertStoreApp(
        from webMetadata: AppStoreWebMetadata,
        storefrontCode: String? = nil,
        canonicalStorefrontCode: String? = nil,
        in modelContext: ModelContext
    ) throws -> StoreApp {
        let normalizedStorefront = normalizedStorefrontCode(storefrontCode ?? webMetadata.storefront)
        let normalizedCanonicalStorefront = normalizedStorefrontCode(
            canonicalStorefrontCode ?? normalizedStorefront
        )
        let enforcesCanonicalStorefront = canonicalStorefrontCode != nil
        let payloadIsCanonical = normalizedStorefront == normalizedCanonicalStorefront
        let storeApp: StoreApp
        if let existing = try fetchStoreApp(appStoreID: webMetadata.appStoreID, in: modelContext) {
            storeApp = existing
        } else if !enforcesCanonicalStorefront || payloadIsCanonical {
            storeApp = StoreApp(
                appStoreID: webMetadata.appStoreID,
                bundleID: nil,
                name: nonEmpty(webMetadata.name) ?? "App \(webMetadata.appStoreID)",
                subtitle: webMetadata.subtitle,
                sellerName: webMetadata.sellerName,
                iconURLString: nil,
                defaultStorefront: normalizedCanonicalStorefront,
                defaultPlatform: .iphone
            )
            modelContext.insert(storeApp)
        } else {
            storeApp = StoreApp(
                appStoreID: webMetadata.appStoreID,
                bundleID: nil,
                name: "App \(webMetadata.appStoreID)",
                sellerName: nil,
                iconURLString: nil,
                defaultStorefront: normalizedCanonicalStorefront,
                defaultPlatform: .iphone,
                lastMetadataRefreshAt: .distantPast
            )
            modelContext.insert(storeApp)
        }
        repairCanonicalStorefront(
            storeApp,
            canonicalStorefrontCode: canonicalStorefrontCode
        )

        update(
            storeApp,
            storefront: normalizedStorefront,
            bundleID: nil,
            name: nonEmpty(webMetadata.name) ?? storeApp.name,
            subtitle: webMetadata.subtitle,
            sellerName: webMetadata.sellerName,
            iconURLString: nil,
            supportedLanguageCodes: [],
            supportedLanguageCodesSource: nil,
            releaseDate: nil,
            currentVersionReleaseDate: nil,
            version: nil,
            primaryGenreID: nil,
            primaryGenreName: nil,
            defaultPlatform: storeApp.defaultPlatform,
            allowsNoncanonicalFallback: !enforcesCanonicalStorefront
        )
        try upsertStorefrontMetadata(
            from: webMetadata,
            storefront: normalizedStorefront,
            storeApp: storeApp,
            in: modelContext
        )

        return storeApp
    }

    /// The stored icon address of an app, or else the one on its App Store page,
    /// which is saved for the next time.
    @MainActor
    func iconURLString(
        appStoreID: Int64, storefrontCode: String?, in modelContext: ModelContext
    ) async throws -> String? {
        if let iconURLString = try fetchStoreApp(appStoreID: appStoreID, in: modelContext)?.iconURLString {
            return iconURLString
        }

        let storefrontCode = normalizedStorefrontCode(storefrontCode)
        let resolvedApp = try await appResolver.resolve(appStoreID: appStoreID, storefrontCode: storefrontCode)
        return try await modelStore?.write {
            try upsertStoreApp(from: resolvedApp, storefrontCode: storefrontCode, in: $0).iconURLString
        } ?? resolvedApp.iconURLString
    }

    /// Tracks an app from the App Store, or updates it when it is tracked already.
    func addTrackedApp(
        _ resolvedApp: ResolvedApp, storefrontCode: String, in modelContext: ModelContext
    ) throws -> (app: AppDetailRefreshAppSnapshot, isNew: Bool) {
        let storeApp = try upsertStoreApp(from: resolvedApp, storefrontCode: storefrontCode, in: modelContext)
        let trackedApps = try modelContext.fetch(FetchDescriptor<TrackedApp>())
        if let existing = trackedApps.first(where: { $0.appStoreID == resolvedApp.appStoreID }) {
            existing.storeApp = storeApp
            existing.bundleID = resolvedApp.bundleID
            existing.name = resolvedApp.name
            existing.subtitle = resolvedApp.subtitle
            existing.sellerName = resolvedApp.sellerName
            return (AppDetailRefreshAppSnapshot(existing), isNew: false)
        }

        let lastPosition = trackedApps.filter { $0.folder == nil }.map(\.sidebarSortOrder).max()
        let trackedApp = TrackedApp(
            appStoreID: resolvedApp.appStoreID, storeApp: storeApp, sidebarSortOrder: lastPosition.map { $0 + 1 } ?? 0
        )
        modelContext.insert(trackedApp)
        return (AppDetailRefreshAppSnapshot(trackedApp), isNew: true)
    }

    func shouldEnrichStorefrontMetadata(
        appStoreID: Int64,
        storefrontCode: String,
        platform: AppPlatform,
        freshnessInterval: TimeInterval,
        in modelContext: ModelContext
    ) throws -> Bool {
        let request = RankingMetadataEnrichmentRequest(
            appStoreID: appStoreID, storefront: storefrontCode, platform: platform
        )
        return try !requestsNeedingEnrichment(
            [request], freshnessInterval: freshnessInterval, in: modelContext
        ).isEmpty
    }

    /// The requests whose stored page is missing, old or incomplete. Looks up
    /// all of them together, so a whole results list costs three queries.
    func requestsNeedingEnrichment(
        _ requests: [RankingMetadataEnrichmentRequest],
        freshnessInterval: TimeInterval,
        in modelContext: ModelContext
    ) throws -> [RankingMetadataEnrichmentRequest] {
        func identityKey(_ request: RankingMetadataEnrichmentRequest) -> String {
            AppStorefrontMetadata.makeIdentityKey(
                appStoreID: request.appStoreID,
                storefront: normalizedStorefrontCode(request.storefront)
            )
        }
        let freshnessCutoff = Date.now.addingTimeInterval(-freshnessInterval)
        let storeApps = try fetchStoreApps(appStoreIDs: requests.map(\.appStoreID), in: modelContext)
        let pages = try fetchStorefrontMetadata(identityKeys: requests.map(identityKey), in: modelContext)

        var needed = Set<RankingMetadataEnrichmentRequest>()
        var needingScreenshots: [(request: RankingMetadataEnrichmentRequest, metadata: AppStorefrontMetadata)] = []
        for request in requests {
            if let storeApp = storeApps[request.appStoreID], let metadata = pages[identityKey(request)],
               !needsEnrichment(metadata, of: storeApp, freshnessCutoff: freshnessCutoff) {
                if !hasFreshWebEnrichment(metadata, freshnessCutoff: freshnessCutoff) {
                    needingScreenshots.append((request, metadata))
                }
            } else {
                needed.insert(request)
            }
        }
        let listings = try StorefrontListingStore.listings(of: needingScreenshots.map(\.metadata), in: modelContext)
        for (request, metadata) in needingScreenshots {
            let screenshots = listings[metadata.identityKey]?.screenshots ?? []
            if !screenshots.contains(where: { $0.platformRaw == request.platform.rawValue }) {
                needed.insert(request)
            }
        }
        return requests.filter(needed.contains)
    }

    /// Whether the texts and dates alone show that a page must be loaded.
    private func needsEnrichment(
        _ metadata: AppStorefrontMetadata, of storeApp: StoreApp, freshnessCutoff: Date
    ) -> Bool {
        // A successful App Store page fetch is also the bounded attempt marker
        // for fields that the page does not expose, such as language codes. Keep
        // those fields visibly absent, but do not refetch both providers on every
        // ranking refresh until the detail-page freshness window expires.
        if hasFreshWebEnrichment(metadata, freshnessCutoff: freshnessCutoff) { return false }

        return storeApp.supportedLanguageCodes.isEmpty
            || (storeApp.supportedLanguageCodesFetchedAt ?? .distantPast) < freshnessCutoff
            || metadata.lastFetchedAt < freshnessCutoff
            || metadata.source == .appStoreWebSearch
            || nonEmpty(metadata.name) == nil
            || nonEmpty(metadata.subtitle) == nil
    }

    private func hasFreshWebEnrichment(_ metadata: AppStorefrontMetadata, freshnessCutoff: Date) -> Bool {
        metadata.source == .appStoreWeb && metadata.lastFetchedAt >= freshnessCutoff
    }

    private func fetchStoreApp(appStoreID: Int64, in modelContext: ModelContext) throws -> StoreApp? {
        let targetAppStoreID = appStoreID
        var descriptor = FetchDescriptor<StoreApp>(
            predicate: #Predicate { storeApp in
                storeApp.appStoreID == targetAppStoreID
            }
        )
        descriptor.fetchLimit = 1

        return try modelContext.fetch(descriptor).first
    }

    private func fetchStoreApps(appStoreIDs: [Int64], in modelContext: ModelContext) throws -> [Int64: StoreApp] {
        guard !appStoreIDs.isEmpty else { return [:] }

        let targetAppStoreIDs = appStoreIDs
        let descriptor = FetchDescriptor<StoreApp>(
            predicate: #Predicate { storeApp in
                targetAppStoreIDs.contains(storeApp.appStoreID)
            }
        )

        return Dictionary(uniqueKeysWithValues: try modelContext.fetch(descriptor).map { ($0.appStoreID, $0) })
    }

    private func normalizedStorefrontCode(_ storefrontCode: String?) -> String {
        let normalized = storefrontCode?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let normalized, !normalized.isEmpty {
            return normalized
        }
        return "us"
    }

    private func update(
        _ storeApp: StoreApp,
        storefront: String? = nil,
        bundleID: String?,
        name: String,
        subtitle: String?,
        sellerName: String?,
        iconURLString: String?,
        supportedLanguageCodes: [String] = [],
        supportedLanguageCodesSource: AppStorefrontMetadataSource? = nil,
        supportedLanguageCodesFetchedAt: Date? = nil,
        releaseDate: Date?,
        currentVersionReleaseDate: Date?,
        version: String?,
        primaryGenreID: Int?,
        primaryGenreName: String?,
        defaultPlatform: AppPlatform?,
        allowsNoncanonicalFallback: Bool = true,
        fetchedAt: Date = .now,
        storefrontMetadataFetchedAt: Date? = nil,
        allowsNoncanonicalGlobalEvidence: Bool = false,
        dateInterval: TimeInterval = 0
    ) {
        var changed = false
        let confirmationKey = String(storeApp.appStoreID)
        let refreshedAt = confirmedDates.latest(confirmationKey, stored: storeApp.lastMetadataRefreshAt)
        let acceptsGlobalEvidence = fetchedAt >= refreshedAt
        let acceptsStorefrontEvidence = fetchedAt >= (storefrontMetadataFetchedAt ?? .distantPast)
        let hasNewerCrossSourceGlobalEvidence = fetchedAt < refreshedAt
            && storeApp.supportedLanguageCodesSource != supportedLanguageCodesSource
        let acceptsCanonicalEvidence = acceptsStorefrontEvidence
            && !hasNewerCrossSourceGlobalEvidence
        let isCanonicalStorefront = isCanonicalStorefront(
            storeApp: storeApp,
            storefront: storefront
        )
        let acceptsGlobalFields = acceptsGlobalEvidence
            && (isCanonicalStorefront || allowsNoncanonicalGlobalEvidence)

        if acceptsGlobalFields, let bundleID, !bundleID.isEmpty {
            changed = assignIfChanged(storeApp, \.bundleID, bundleID) || changed
        }

        let canonicalNameIsMissing = nonEmpty(storeApp.name) == nil
        if (isCanonicalStorefront && acceptsCanonicalEvidence)
            || (allowsNoncanonicalFallback && canonicalNameIsMissing)
        {
            changed = assignIfChanged(storeApp, \.name, name) || changed
        }

        let canonicalSubtitleIsMissing = nonEmpty(storeApp.subtitle) == nil
        if ((isCanonicalStorefront && acceptsCanonicalEvidence)
            || (allowsNoncanonicalFallback && canonicalSubtitleIsMissing)),
           let subtitle,
           !subtitle.isEmpty {
            changed = assignIfChanged(storeApp, \.subtitle, subtitle) || changed
        }

        if acceptsGlobalFields, let sellerName, !sellerName.isEmpty {
            changed = assignIfChanged(storeApp, \.sellerName, sellerName) || changed
        }

        if isCanonicalStorefront,
           acceptsCanonicalEvidence,
           let iconURLString,
           !iconURLString.isEmpty {
            changed = assignIfChanged(storeApp, \.iconURLString, iconURLString) || changed
        }

        let normalizedLanguages = normalizedLanguageCodes(supportedLanguageCodes)
        let acceptsLanguages = acceptsGlobalFields && !normalizedLanguages.isEmpty
        if acceptsLanguages {
            changed = assignIfChanged(storeApp, \.supportedLanguageCodes, normalizedLanguages) || changed
            changed = assignIfChanged(
                storeApp, \.supportedLanguageCodesSourceRaw, supportedLanguageCodesSource?.rawValue
            ) || changed
        }

        if acceptsGlobalFields, let releaseDate {
            changed = assignIfChanged(storeApp, \.releaseDate, releaseDate) || changed
        }

        if acceptsGlobalFields, let currentVersionReleaseDate {
            changed = assignIfChanged(storeApp, \.currentVersionReleaseDate, currentVersionReleaseDate) || changed
        }

        if acceptsGlobalFields, let version, !version.isEmpty {
            changed = assignIfChanged(storeApp, \.version, version) || changed
        }

        if acceptsGlobalFields, let primaryGenreID {
            changed = assignIfChanged(storeApp, \.primaryGenreID, primaryGenreID) || changed
        }

        if acceptsGlobalFields, let primaryGenreName, !primaryGenreName.isEmpty {
            changed = assignIfChanged(storeApp, \.primaryGenreName, primaryGenreName) || changed
        }

        if acceptsGlobalFields, let defaultPlatform {
            changed = assignIfChanged(storeApp, \.defaultPlatformRaw, defaultPlatform.rawValue) || changed
        }

        guard acceptsGlobalFields else { return }
        // Both dates are part of the same row, so they move together.
        let languageEvidenceDate = supportedLanguageCodesFetchedAt ?? fetchedAt
        if changed
            || isDue(storeApp.lastMetadataRefreshAt, at: fetchedAt, after: dateInterval)
            || acceptsLanguages
            && isDue(storeApp.supportedLanguageCodesFetchedAt, at: languageEvidenceDate, after: dateInterval)
        {
            storeApp.lastMetadataRefreshAt = fetchedAt
            if acceptsLanguages { storeApp.supportedLanguageCodesFetchedAt = languageEvidenceDate }
        } else {
            confirmedDates.confirm(confirmationKey, stored: storeApp.lastMetadataRefreshAt, at: fetchedAt)
        }
    }

    private func isDue(_ stored: Date?, at date: Date, after interval: TimeInterval) -> Bool {
        guard let stored, stored != date else { return stored == nil }
        return abs(date.timeIntervalSince(stored)) >= interval
    }

    private func upsertStorefrontMetadata(
        from item: SearchRankingItem,
        storefront: String,
        source: AppStorefrontMetadataSource,
        fetchedAt: Date,
        requestedPlatform: AppPlatform,
        storeApp: StoreApp,
        in modelContext: ModelContext,
        cache: inout SearchRankingPageCache
    ) throws {
        let identityKey = AppStorefrontMetadata.makeIdentityKey(
            appStoreID: item.appStoreID,
            storefront: storefront
        )
        let metadata: AppStorefrontMetadata
        let isNewMetadata: Bool
        if let existing = try cache.storefrontMetadataByIdentityKey[identityKey]
            ?? fetchStorefrontMetadata(identityKey: identityKey, in: modelContext) {
            metadata = existing
            cache.storefrontMetadataByIdentityKey[identityKey] = existing
            isNewMetadata = false
        } else {
            metadata = AppStorefrontMetadata(
                appStoreID: item.appStoreID,
                storefront: storefront,
                defaultPlatform: requestedPlatform,
                name: item.name,
                subtitle: item.subtitle,
                sellerName: item.sellerName,
                iconURLString: item.iconURLString,
                version: item.version,
                releaseDate: item.releaseDate,
                currentVersionReleaseDate: item.currentVersionReleaseDate,
                primaryGenreID: item.primaryGenreID,
                primaryGenreName: item.primaryGenreName,
                isAvailable: true,
                source: source,
                lastFetchedAt: fetchedAt,
                storeApp: storeApp
            )
            modelContext.insert(metadata)
            storeApp.storefrontMetadata.append(metadata)
            cache.storefrontMetadataByIdentityKey[identityKey] = metadata
            isNewMetadata = true
        }
        guard fetchedAt >= confirmedDates.latest(identityKey, stored: metadata.lastFetchedAt) else { return }

        // App Store Web search rows are intentionally sparse. Once a detail
        // record exists, keep its aggregate fields and freshness independent of
        // ranking evidence. Search-only records can still evolve normally.
        let preservesExistingDetailMetadata = !isNewMetadata
            && source == .appStoreWebSearch
            && metadata.source != .appStoreWebSearch

        var changed = false
        if !preservesExistingDetailMetadata {
            changed = assignIfChanged(metadata, \.appStoreID, item.appStoreID) || changed
            changed = assignIfChanged(metadata, \.storefront, storefront) || changed
            changed = assignIfChanged(metadata, \.name, item.name) || changed
            if let subtitle = nonEmpty(item.subtitle) {
                changed = assignIfChanged(metadata, \.subtitle, subtitle) || changed
            }
            if let sellerName = nonEmpty(item.sellerName) {
                changed = assignIfChanged(metadata, \.sellerName, sellerName) || changed
            }
            if let iconURLString = nonEmpty(item.iconURLString) {
                changed = assignIfChanged(metadata, \.iconURLString, iconURLString) || changed
            }
            if let version = nonEmpty(item.version) {
                changed = assignIfChanged(metadata, \.version, version) || changed
            }
            if let releaseDate = item.releaseDate {
                changed = assignIfChanged(metadata, \.releaseDate, releaseDate) || changed
            }
            if let currentVersionReleaseDate = item.currentVersionReleaseDate {
                changed = assignIfChanged(metadata, \.currentVersionReleaseDate, currentVersionReleaseDate) || changed
            }
            if let primaryGenreID = item.primaryGenreID {
                changed = assignIfChanged(metadata, \.primaryGenreID, primaryGenreID) || changed
            }
            if let primaryGenreName = nonEmpty(item.primaryGenreName) {
                changed = assignIfChanged(metadata, \.primaryGenreName, primaryGenreName) || changed
            }
            changed = assignIfChanged(metadata, \.isAvailable, true) || changed
        }
        let updatesAggregateFreshness = !preservesExistingDetailMetadata
        if updatesAggregateFreshness {
            changed = assignIfChanged(metadata, \.sourceRaw, source.rawValue) || changed
        }
        if metadata.storeApp !== storeApp {
            metadata.storeApp = storeApp
            changed = true
        }

        var stored = cache.listingsByIdentityKey[identityKey] ?? StoredListing()
        var listing = stored.listing
        if !preservesExistingDetailMetadata {
            if let descriptionText = nonEmpty(item.descriptionText), listing.descriptionText != descriptionText {
                listing.descriptionText = descriptionText
                changed = true
            }
            if let releaseNotes = nonEmpty(item.releaseNotes), listing.releaseNotes != releaseNotes {
                listing.releaseNotes = releaseNotes
                changed = true
            }
        }
        // Screenshots move to the new date together with their page. A listing
        // without other changes then does not have to be stored again.
        let movesDate = updatesAggregateFreshness
            && (changed || isDue(metadata.lastFetchedAt, at: fetchedAt, after: Self.unchangedEvidenceDateInterval))
        let screenshotsChanged = replaceScreenshots(
            in: &listing,
            of: identityKey,
            with: screenshots(
                [
                    ("iphone", item.screenshotURLs),
                    ("ipad", item.ipadScreenshotURLs),
                    ("tv", item.appletvScreenshotURLs)
                ],
                source: source,
                fetchedAt: fetchedAt
            ),
            isRankingEvidence: true,
            dateInterval: movesDate ? 0 : Self.unchangedEvidenceDateInterval
        )
        if movesDate || (updatesAggregateFreshness && screenshotsChanged) {
            metadata.lastFetchedAt = fetchedAt
        } else if updatesAggregateFreshness {
            confirmedDates.confirm(identityKey, stored: metadata.lastFetchedAt, at: fetchedAt)
        }
        try store(listing, in: &stored, of: metadata, in: modelContext)
        cache.listingsByIdentityKey[identityKey] = stored
    }

    private func upsertStorefrontMetadata(
        from resolvedApp: ResolvedApp,
        storefront: String,
        storeApp: StoreApp,
        in modelContext: ModelContext
    ) throws {
        let identityKey = AppStorefrontMetadata.makeIdentityKey(
            appStoreID: resolvedApp.appStoreID,
            storefront: storefront
        )
        let metadata: AppStorefrontMetadata
        if let existing = try fetchStorefrontMetadata(identityKey: identityKey, in: modelContext) {
            metadata = existing
        } else {
            metadata = AppStorefrontMetadata(
                appStoreID: resolvedApp.appStoreID,
                storefront: storefront,
                defaultPlatform: resolvedApp.defaultPlatform,
                name: resolvedApp.name,
                subtitle: resolvedApp.subtitle,
                sellerName: resolvedApp.sellerName,
                iconURLString: resolvedApp.iconURLString,
                version: resolvedApp.version,
                releaseDate: resolvedApp.releaseDate,
                currentVersionReleaseDate: resolvedApp.currentVersionReleaseDate,
                primaryGenreID: resolvedApp.primaryGenreID,
                primaryGenreName: resolvedApp.primaryGenreName,
                isAvailable: true,
                source: .iTunesLookup,
                storeApp: storeApp
            )
            modelContext.insert(metadata)
            storeApp.storefrontMetadata.append(metadata)
        }

        metadata.appStoreID = resolvedApp.appStoreID
        metadata.storefront = storefront
        metadata.defaultPlatform = resolvedApp.defaultPlatform
        metadata.name = resolvedApp.name
        metadata.subtitle = nonEmpty(resolvedApp.subtitle) ?? metadata.subtitle
        metadata.sellerName = nonEmpty(resolvedApp.sellerName) ?? metadata.sellerName
        metadata.iconURLString = nonEmpty(resolvedApp.iconURLString) ?? metadata.iconURLString
        metadata.version = nonEmpty(resolvedApp.version) ?? metadata.version
        metadata.releaseDate = resolvedApp.releaseDate ?? metadata.releaseDate
        metadata.currentVersionReleaseDate = resolvedApp.currentVersionReleaseDate ?? metadata.currentVersionReleaseDate
        metadata.primaryGenreID = resolvedApp.primaryGenreID ?? metadata.primaryGenreID
        metadata.primaryGenreName = nonEmpty(resolvedApp.primaryGenreName) ?? metadata.primaryGenreName
        metadata.isAvailable = true
        metadata.source = .iTunesLookup
        metadata.storeApp = storeApp

        let fetchedAt = Date.now
        try movePage(
            metadata,
            to: fetchedAt,
            replacingScreenshotsWith: screenshots(
                [
                    ("iphone", resolvedApp.screenshotURLs),
                    ("ipad", resolvedApp.ipadScreenshotURLs),
                    ("tv", resolvedApp.appletvScreenshotURLs)
                ],
                source: metadata.source,
                fetchedAt: fetchedAt
            ),
            in: modelContext
        )
    }

    private func upsertStorefrontMetadata(
        from webMetadata: AppStoreWebMetadata,
        storefront: String,
        storeApp: StoreApp,
        in modelContext: ModelContext
    ) throws {
        let identityKey = AppStorefrontMetadata.makeIdentityKey(
            appStoreID: webMetadata.appStoreID,
            storefront: storefront
        )
        let metadata: AppStorefrontMetadata
        if let existing = try fetchStorefrontMetadata(identityKey: identityKey, in: modelContext) {
            metadata = existing
        } else {
            metadata = AppStorefrontMetadata(
                appStoreID: webMetadata.appStoreID,
                storefront: storefront,
                defaultPlatform: storeApp.defaultPlatform,
                name: nonEmpty(webMetadata.name) ?? storeApp.name,
                subtitle: webMetadata.subtitle,
                sellerName: webMetadata.sellerName,
                isAvailable: true,
                source: .appStoreWeb,
                storeApp: storeApp
            )
            modelContext.insert(metadata)
            storeApp.storefrontMetadata.append(metadata)
        }

        metadata.appStoreID = webMetadata.appStoreID
        metadata.storefront = storefront
        metadata.defaultPlatform = storeApp.defaultPlatform
        metadata.name = nonEmpty(webMetadata.name) ?? metadata.name
        metadata.subtitle = nonEmpty(webMetadata.subtitle) ?? metadata.subtitle
        metadata.sellerName = nonEmpty(webMetadata.sellerName) ?? metadata.sellerName
        metadata.isAvailable = true
        metadata.source = .appStoreWeb
        metadata.storeApp = storeApp

        let fetchedAt = Date.now
        try movePage(
            metadata,
            to: fetchedAt,
            replacingScreenshotsWith: webMetadata.screenshotGroups.flatMap { group in
                group.screenshots.enumerated().compactMap { index, screenshot in
                    guard let urlString = nonEmpty(screenshot.urlString) else { return nil }
                    return ListingScreenshot(
                        platformRaw: normalizedScreenshotPlatform(group.platformRaw),
                        displayTypeRaw: normalizedScreenshotDisplayType(group.displayTypeRaw),
                        sortOrder: index,
                        urlString: urlString,
                        width: screenshot.width,
                        height: screenshot.height,
                        sourceRaw: metadata.sourceRaw,
                        lastFetchedAt: fetchedAt
                    )
                }
            },
            in: modelContext
        )
    }

    private func screenshots(
        _ groups: [(platform: String, urls: [String])],
        source: AppStorefrontMetadataSource,
        fetchedAt: Date
    ) -> [ListingScreenshot] {
        groups.flatMap { group in
            group.urls.enumerated().compactMap { index, urlString in
                guard let urlString = nonEmpty(urlString) else { return nil }
                return ListingScreenshot(
                    platformRaw: group.platform,
                    displayTypeRaw: "default",
                    sortOrder: index,
                    urlString: urlString,
                    width: nil,
                    height: nil,
                    sourceRaw: source.rawValue,
                    lastFetchedAt: fetchedAt
                )
            }
        }
    }

    /// Stores a page's listing if it or the date of its page changed.
    private func store(
        _ listing: StorefrontListing,
        in stored: inout StoredListing,
        of metadata: AppStorefrontMetadata,
        in modelContext: ModelContext
    ) throws {
        let pageDate = metadata.lastFetchedAt
        guard listing != stored.listing || (stored.archive != nil && stored.pageDate != pageDate) else { return }
        stored = StoredListing(
            listing: listing,
            archive: try StorefrontListingStore.save(listing, for: metadata, to: stored.archive, in: modelContext),
            pageDate: pageDate
        )
    }

    /// Dates a detail page and replaces its screenshots, if it lists any.
    private func movePage(
        _ metadata: AppStorefrontMetadata,
        to fetchedAt: Date,
        replacingScreenshotsWith screenshots: [ListingScreenshot],
        in modelContext: ModelContext
    ) throws {
        // The stored screenshots still belong to the page's old date.
        var stored = try fetchListings(of: [metadata], in: modelContext)[metadata.identityKey] ?? StoredListing()
        metadata.lastFetchedAt = fetchedAt
        var listing = stored.listing
        // A page can list one screenshot in two groups of the same name.
        var seen = Set<String>()
        let screenshots = screenshots.filter {
            seen.insert($0.identityKey(appStoreID: metadata.appStoreID, storefront: metadata.storefront)).inserted
        }
        _ = replaceScreenshots(
            in: &listing, of: metadata.identityKey, with: screenshots, isRankingEvidence: false, dateInterval: 0
        )
        try store(listing, in: &stored, of: metadata, in: modelContext)
    }

    /// A detail page replaces every screenshot. A search result only knows some
    /// platforms and fewer details, so it leaves other platforms alone and does
    /// not replace newer or richer screenshots. All replacements share one
    /// source and date. Unchanged screenshots only move to the new date if the
    /// old one is at least `dateInterval` away. Returns whether anything but the
    /// date changed.
    private func replaceScreenshots(
        in listing: inout StorefrontListing,
        of pageKey: String,
        with replacements: [ListingScreenshot],
        isRankingEvidence: Bool,
        dateInterval: TimeInterval
    ) -> Bool {
        let existing = listing.screenshots
        var replacements = replacements
        func confirmationKey(_ platform: String) -> String { "\(pageKey)::\(platform)" }
        func storedDate(_ platform: String) -> Date? {
            existing.lazy.filter { $0.platformRaw == platform }.map(\.lastFetchedAt).max()
        }
        if isRankingEvidence {
            let rejectedPlatforms = Dictionary(grouping: replacements, by: \.platformRaw).filter { platform, incoming in
                if let stored = storedDate(platform),
                   incoming[0].lastFetchedAt < confirmedDates.latest(confirmationKey(platform), stored: stored) { return true }
                return incoming[0].source == .appStoreWebSearch && !incoming.contains(where: \.isDetailed)
                    && existing.contains { $0.platformRaw == platform && $0.isDetailed }
            }.keys
            replacements.removeAll { rejectedPlatforms.contains($0.platformRaw) }
        }
        guard let evidence = replacements.first else { return false }

        let platforms = Set(replacements.map(\.platformRaw))
        let isReplaced = { (screenshot: ListingScreenshot) in
            !isRankingEvidence || platforms.contains(screenshot.platformRaw)
        }
        let replaced = existing.filter(isReplaced)
        let sorted = StorefrontListing(screenshots: replacements).screenshots
        guard replaced.map(\.content) == sorted.map(\.content) else {
            listing.setScreenshots(existing.filter { !isReplaced($0) } + replacements)
            return true
        }

        let sourceChanged = replaced.contains { $0.sourceRaw != evidence.sourceRaw }
        if sourceChanged
            || replaced.contains(where: { isDue($0.lastFetchedAt, at: evidence.lastFetchedAt, after: dateInterval) })
        {
            listing.setScreenshots(existing.map { screenshot in
                guard isReplaced(screenshot) else { return screenshot }
                var screenshot = screenshot
                screenshot.sourceRaw = evidence.sourceRaw
                screenshot.lastFetchedAt = evidence.lastFetchedAt
                return screenshot
            })
        } else {
            for platform in platforms {
                guard let stored = storedDate(platform) else { continue }
                confirmedDates.confirm(confirmationKey(platform), stored: stored, at: evidence.lastFetchedAt)
            }
        }
        return sourceChanged
    }

    private func normalizedScreenshotPlatform(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func normalizedScreenshotDisplayType(_ value: String) -> String {
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized.isEmpty ? "default" : normalized
    }

    private func metadataSource(
        for item: SearchRankingItem,
        from rankingSource: RankingSource
    ) -> AppStorefrontMetadataSource {
        switch rankingSource {
        case .appStoreWeb:
            return .appStoreWebSearch
        case .appStoreWebFirst:
            return item.hasFullDetails ? .iTunesSearch : .appStoreWebSearch
        case .iTunesFallback:
            return .iTunesSearch
        }
    }

    private func fetchStorefrontMetadata(identityKey: String, in modelContext: ModelContext) throws -> AppStorefrontMetadata? {
        let targetIdentityKey = identityKey
        var descriptor = FetchDescriptor<AppStorefrontMetadata>(
            predicate: #Predicate { metadata in
                metadata.identityKey == targetIdentityKey
            }
        )
        descriptor.fetchLimit = 1

        return try modelContext.fetch(descriptor).first
    }

    private func fetchStorefrontMetadata(
        identityKeys: [String],
        in modelContext: ModelContext
    ) throws -> [String: AppStorefrontMetadata] {
        guard !identityKeys.isEmpty else { return [:] }

        let targetIdentityKeys = identityKeys
        let descriptor = FetchDescriptor<AppStorefrontMetadata>(
            predicate: #Predicate { metadata in
                targetIdentityKeys.contains(metadata.identityKey)
            }
        )

        return Dictionary(uniqueKeysWithValues: try modelContext.fetch(descriptor).map { ($0.identityKey, $0) })
    }

    private func fetchListings(
        of pages: [AppStorefrontMetadata],
        in modelContext: ModelContext
    ) throws -> [String: StoredListing] {
        let archives = try StorefrontListingStore.archives(of: pages, in: modelContext)
        let listings = try StorefrontListingStore.listings(in: archives.values, of: pages)
        return Dictionary(uniqueKeysWithValues: pages.compactMap { page in
            listings[page.identityKey].map {
                (page.identityKey, StoredListing(
                    listing: $0, archive: archives[page.identityKey], pageDate: page.lastFetchedAt
                ))
            }
        })
    }

    private func isCanonicalStorefront(storeApp: StoreApp, storefront: String?) -> Bool {
        guard let storefront else { return true }
        let normalizedStorefront = storefront.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalizedStorefront == normalizedStorefrontCode(storeApp.defaultStorefront)
    }

    private func repairCanonicalStorefront(
        _ storeApp: StoreApp,
        canonicalStorefrontCode: String?
    ) {
        guard let canonicalStorefrontCode else { return }
        let normalizedCanonicalStorefront = normalizedStorefrontCode(canonicalStorefrontCode)
        if storeApp.defaultStorefront != normalizedCanonicalStorefront {
            storeApp.defaultStorefront = normalizedCanonicalStorefront
        }
    }

    private func normalizedLanguageCodes(_ values: [String]) -> [String] {
        Array(Set(values.compactMap { nonEmpty($0)?.uppercased() })).sorted()
    }

    private func nonEmpty(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let trimmed, !trimmed.isEmpty else { return nil }
        return trimmed
    }

    @discardableResult
    private func assignIfChanged<Root: AnyObject, Value: Equatable>(
        _ object: Root,
        _ keyPath: ReferenceWritableKeyPath<Root, Value>,
        _ value: Value
    ) -> Bool {
        guard object[keyPath: keyPath] != value else { return false }
        object[keyPath: keyPath] = value
        return true
    }
}

private extension ListingScreenshot {
    /// What the page shows, without when and where it was fetched.
    struct Content: Equatable {
        let platformRaw: String
        let displayTypeRaw: String
        let sortOrder: Int
        let urlString: String
        let width: Int?
        let height: Int?
    }

    var content: Content {
        Content(
            platformRaw: platformRaw, displayTypeRaw: displayTypeRaw, sortOrder: sortOrder,
            urlString: urlString, width: width, height: height
        )
    }

    var isDetailed: Bool {
        displayTypeRaw != "default" || width != nil || height != nil
    }
}
