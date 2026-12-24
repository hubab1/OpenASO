import Foundation
import SwiftData

/// Loads the ratings and reviews of an app and stores every country as soon as it is there.
struct RatingsReviewsRefresher: Sendable {
    let modelStore: BackgroundModelStore
    let ratingService: AppStorefrontRatingService
    let reviewService: AppStorefrontReviewService
    let appStoreConnectReviewService: AppStoreConnectReviewService
    let log: RatingsDownloadLog
    let request: AppDetailRefreshRequest
    let progress: AppDetailRefreshProgress?
    /// Lets a more important refresh go first.
    let makeWay: @Sendable () async throws -> Void

    private var app: AppDetailRefreshAppSnapshot { request.app }

    /// The countries that are checked in any case.
    private var chosenCountries: [String] {
        AppStorefrontReviewService.normalizedStorefronts(from: request.storefrontSelection.codes)
    }

    // MARK: - Ratings

    func refreshRatings() async throws -> [AppStorefrontRatingRefreshOutcome] {
        let apps = request.run?.apps ?? [app]
        let codes = request.run?.storefronts ?? chosenCountries
        guard !codes.isEmpty else {
            return [AppStorefrontRatingRefreshOutcome(storefront: "all", result: nil, error: .noCountry)]
        }

        let known = await request.run?.checkedCountries ?? []
        let missing = codes.filter { code in !known.contains { $0.code == code } }
        if !missing.isEmpty { try await prepareLog(for: apps) }

        // A country that did not answer is no problem of an app that nobody has rated there.
        let downloads = log.download(of: app.appStoreID)?.reviews ?? [:]
        let ownCountries = Set(chosenCountries).union(downloads.filter { $0.value.ratingCount > 0 }.keys)
        func outcome(in country: AppStorefrontRatingService.Country) -> AppStorefrontRatingRefreshOutcome? {
            country.outcomes[app.appStoreID].flatMap {
                $0.error == nil || apps.count == 1 || ownCountries.contains(country.code) ? $0 : nil
            }
        }

        var outcomes = known.compactMap(outcome)
        var newCountries: [AppStorefrontRatingService.Country] = []
        func showProgress() async {
            await progress?.updateStep(
                .ratings, completed: known.count + newCountries.count, total: known.count + missing.count,
                failureCount: outcomes.count { $0.error != nil }
            )
        }
        await showProgress()

        var writtenCount = 0
        func writeDownNewCountries() {
            writeDown(newCountries[writtenCount...], for: apps)
            writtenCount = newCountries.count
        }
        defer { writeDownNewCountries() }
        try await ratingService.checkRatings(of: apps.map(\.appStoreID), in: missing) { country in
            try await store(country, for: apps)
            await request.run?.add(country)
            newCountries.append(country)
            if let outcome = outcome(in: country) { outcomes.append(outcome) }
            if newCountries.count == writtenCount + 10 { writeDownNewCountries() }
            await showProgress()
            try await makeWay()
        }
        return outcomes
    }

    private func store(_ country: AppStorefrontRatingService.Country, for apps: [AppDetailRefreshAppSnapshot]) async throws {
        let ratedApps = apps.filter { country.outcomes[$0.appStoreID]?.result != nil }
        guard !ratedApps.isEmpty else { return }
        try await modelStore.write { modelContext in
            try Task.checkCancellation()
            // An app that was deleted while a long run goes on must not come back.
            let storeApps = try StoreApp.updated(from: ratedApps, insertsMissing: apps.count == 1, in: modelContext)
            try ratingService.persist(
                storeApps.keys.compactMap { country.outcomes[$0] }, storeApps: storeApps, in: modelContext
            )
        }
    }

    private func prepareLog(for apps: [AppDetailRefreshAppSnapshot]) async throws {
        let ids = apps.map(\.appStoreID)
        let counts = try await modelStore.read { modelContext in
            var descriptor = FetchDescriptor<LatestAppRating>(predicate: #Predicate { ids.contains($0.appStoreID) })
            descriptor.propertiesToFetch = [\.appStoreID, \.storefront, \.ratingCount]
            return try modelContext.fetch(descriptor).reduce(into: [Int64: [String: Int]]()) { counts, rating in
                counts[rating.appStoreID, default: [:]][rating.storefront] = rating.ratingCount ?? 0
            }
        }
        log.prepare(ids, ratingCounts: counts, allCountries: Set(StorefrontCatalog.definitions.map(\.code)))
    }

    private func writeDown(_ countries: ArraySlice<AppStorefrontRatingService.Country>, for apps: [AppDetailRefreshAppSnapshot]) {
        guard !countries.isEmpty else { return }
        for app in apps {
            let codes = countries.filter { $0.outcomes[app.appStoreID]?.error == nil }.map(\.code)
            log.update(app.appStoreID) { $0.checkedCountries.formUnion(codes) }
        }
    }

    // MARK: - Reviews

    /// - Parameter ratings: What the ratings step found, empty when it did not run.
    func refreshReviews(
        after ratings: [AppStorefrontRatingRefreshOutcome]
    ) async throws -> [AppStorefrontReviewRefreshOutcome] {
        try Task.checkCancellation()
        guard request.appStoreConnectCredentials.isComplete,
              let bundleID = app.bundleID?.trimmingCharacters(in: .whitespacesAndNewlines), !bundleID.isEmpty
        else { return try await refreshPublicReviews(after: ratings) }

        await progress?.updateStep(.reviews, completed: 0, total: 1, failureCount: 0)
        do {
            let outcome = try await refreshAppStoreConnectReviews(bundleID: bundleID)
            await progress?.updateStep(.reviews, completed: 1, total: 1, failureCount: 0)
            return [outcome]
        } catch OpenASOError.appNotFound {
            // It belongs to somebody else.
            try Task.checkCancellation()
            return try await refreshPublicReviews(after: ratings)
        } catch {
            try Task.checkCancellation()
            await progress?.updateStep(.reviews, completed: 1, total: 1, failureCount: 1)
            return [AppStorefrontReviewRefreshOutcome(
                storefront: "app-store-connect", fetchedReviews: 0, storedReviews: 0, error: .map(error)
            )]
        }
    }

    private func refreshAppStoreConnectReviews(bundleID: String) async throws -> AppStorefrontReviewRefreshOutcome {
        let connectApp = try await appStoreConnectReviewService.resolveApp(
            bundleID: bundleID, using: request.appStoreConnectCredentials
        )
        try Task.checkCancellation()
        var storedCount = 0
        let fetchedCount = try await appStoreConnectReviewService.fetchReviewPages(
            appStoreConnectAppID: connectApp.id,
            appStoreID: app.appStoreID,
            credentials: request.appStoreConnectCredentials
        ) { reviews in
            let newCount = try await modelStore.write { modelContext in
                try Task.checkCancellation()
                return try appStoreConnectReviewService.upsert(
                    reviews, storeApp: try StoreApp.updated(from: app, in: modelContext), in: modelContext
                )
            }
            storedCount += newCount
            try await makeWay()
            return newCount == reviews.count
        }
        try Task.checkCancellation()
        return AppStorefrontReviewRefreshOutcome(
            storefront: "app-store-connect", fetchedReviews: fetchedCount, storedReviews: storedCount, error: nil
        )
    }

    private func refreshPublicReviews(
        after ratings: [AppStorefrontRatingRefreshOutcome]
    ) async throws -> [AppStorefrontReviewRefreshOutcome] {
        let chosenCountries = chosenCountries
        guard !chosenCountries.isEmpty || request.run != nil else {
            return [AppStorefrontReviewRefreshOutcome(
                storefront: "all", fetchedReviews: 0, storedReviews: 0, error: .noCountry
            )]
        }
        var ratingCounts: [String: Int] = [:]
        for outcome in ratings where outcome.error == nil {
            // Without a result the app is not sold there.
            ratingCounts[outcome.storefront] = outcome.result.map(\.ratingCount) ?? 0
        }
        let downloads = log.download(of: app.appStoreID)?.reviews ?? [:]
        let plan = ReviewCheckPlan(Set(chosenCountries).union(ratings.map(\.storefront)).map { code in
            ReviewCheckPlan.Country(
                code: code,
                isAlwaysChecked: chosenCountries.contains(code),
                ratingCount: ratingCounts[code],
                download: downloads[code]
            )
        })
        log.update(app.appStoreID) { download in
            for code in plan.leftOut { download.reviews[code, default: .notStarted].isWaiting = true }
            for (code, count) in ratingCounts {
                guard let earlier = download.reviews[code], count < earlier.ratingCount else { continue }
                // Without any rating nothing is left to load. The app may no longer be sold there.
                if count == 0 { download.reviews[code] = ReviewDownload() }
                // Otherwise the next new rating would not count as one.
                download.reviews[code]?.ratingCount = count
            }
        }

        // Without any rating there are no reviews to ask for.
        var outcomes = chosenCountries.filter { !plan.countries.contains($0) && !plan.leftOut.contains($0) }.map {
            AppStorefrontReviewRefreshOutcome(storefront: $0, fetchedReviews: 0, storedReviews: 0, error: nil)
        }
        var failureCount = 0
        var offline: OpenASOError?
        await progress?.updateStep(.reviews, completed: 0, total: plan.countries.count, failureCount: 0)

        for (index, code) in plan.countries.enumerated() {
            let outcome = if let offline {
                AppStorefrontReviewRefreshOutcome(storefront: code, fetchedReviews: 0, storedReviews: 0, error: offline)
            } else {
                try await refreshPublicReviews(in: code, ratingCount: ratingCounts[code])
            }
            if let error = outcome.error {
                failureCount += 1
                if error.isOffline { offline = error }
            }
            outcomes.append(outcome)
            await progress?.updateStep(
                .reviews, completed: index + 1, total: plan.countries.count, failureCount: failureCount
            )
            try await makeWay()
        }
        return outcomes.isEmpty
            ? [AppStorefrontReviewRefreshOutcome(storefront: "all", fetchedReviews: 0, storedReviews: 0, error: nil)]
            : outcomes
    }

    private func refreshPublicReviews(
        in storefront: String, ratingCount: Int?
    ) async throws -> AppStorefrontReviewRefreshOutcome {
        let appStoreID = app.appStoreID
        var storedCount = 0
        do {
            let fetchedCount = try await reviewService.downloadReviews(
                appStoreID: appStoreID,
                storefront: storefront,
                download: log.download(of: appStoreID)?.reviews[storefront] ?? .notStarted,
                storedCount: {
                    try await modelStore.read {
                        try PublicReviewFeed.storedReviewCount(appStoreID: appStoreID, storefront: storefront, in: $0)
                    }
                },
                save: { reviews in
                    let newCount = try await modelStore.write { modelContext in
                        try Task.checkCancellation()
                        return try reviewService.upsert(
                            reviews, storeApp: try StoreApp.updated(from: app, in: modelContext), in: modelContext
                        )
                    }
                    storedCount += newCount
                    return newCount
                },
                didAdvance: { download in
                    log.updateReviews(appStoreID, in: storefront) {
                        $0.nextPage = download.nextPage
                        $0.isUnverified = download.isUnverified
                    }
                    try await makeWay()
                }
            )
            try Task.checkCancellation()
            log.updateReviews(appStoreID, in: storefront) {
                $0.ratingCount = ratingCount ?? $0.ratingCount
                $0.isWaiting = false
            }
            return AppStorefrontReviewRefreshOutcome(
                storefront: storefront, fetchedReviews: fetchedCount, storedReviews: storedCount, error: nil
            )
        } catch {
            try Task.checkCancellation()
            return AppStorefrontReviewRefreshOutcome(
                storefront: storefront, fetchedReviews: 0, storedReviews: storedCount, error: .map(error)
            )
        }
    }
}

private extension StoreApp {
    static func updated(from app: AppDetailRefreshAppSnapshot, in modelContext: ModelContext) throws -> StoreApp {
        // One app in, one app out.
        try updated(from: [app], in: modelContext)[app.appStoreID]!
    }

    /// The stored apps by App Store ID, with the values of the sidebar.
    static func updated(
        from apps: [AppDetailRefreshAppSnapshot], insertsMissing: Bool = true, in modelContext: ModelContext
    ) throws -> [Int64: StoreApp] {
        let ids = apps.map(\.appStoreID)
        let stored = try modelContext.fetch(FetchDescriptor<StoreApp>(
            predicate: #Predicate { ids.contains($0.appStoreID) }
        ))
        var storeApps = Dictionary(uniqueKeysWithValues: stored.map { ($0.appStoreID, $0) })
        for app in apps {
            if let storeApp = storeApps[app.appStoreID] {
                storeApp.update(from: app)
            } else if insertsMissing {
                let storeApp = StoreApp(
                    appStoreID: app.appStoreID,
                    bundleID: app.bundleID,
                    name: app.name,
                    subtitle: app.subtitle,
                    sellerName: app.sellerName,
                    iconURLString: nil,
                    defaultPlatform: app.defaultPlatform
                )
                modelContext.insert(storeApp)
                storeApps[app.appStoreID] = storeApp
            }
        }
        return storeApps
    }

    /// Writes only what differs, because every written row is saved again.
    private func update(from app: AppDetailRefreshAppSnapshot) {
        if bundleID != app.bundleID { bundleID = app.bundleID }
        if name != app.name { name = app.name }
        if subtitle != app.subtitle { subtitle = app.subtitle }
        if sellerName != app.sellerName { sellerName = app.sellerName }
        if defaultPlatform != app.defaultPlatform { defaultPlatform = app.defaultPlatform }
    }
}
