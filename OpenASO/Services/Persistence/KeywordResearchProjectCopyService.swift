import Foundation
import SwiftData

/// Previews and atomically copies all or some of a research project's current
/// memberships to one existing tracked App Store app.
///
/// The copy creates only missing `TrackedAppKeyword` rows. It keeps the
/// research project, never overwrites an existing track, points new tracks at
/// the existing shared `KeywordQuery`, and deliberately creates no tracked
/// ranking, refresh-status, or refresh-attempt history.
actor KeywordResearchProjectCopyService {
    private let modelStore: BackgroundModelStore
    private let now: @Sendable () -> Date
    private let mutationCheckpoint: @Sendable (_ insertedCount: Int) throws -> Void

    init(
        backgroundModelStore: BackgroundModelStore,
        now: @escaping @Sendable () -> Date = { Date() },
        mutationCheckpoint: @escaping @Sendable (_ insertedCount: Int) throws -> Void = { _ in }
    ) {
        self.modelStore = backgroundModelStore
        self.now = now
        self.mutationCheckpoint = mutationCheckpoint
    }

    /// All tracked apps: pinned ones first, then from A to Z.
    func listTargets() async throws -> [KeywordResearchCopyTargetSnapshot] {
        try await modelStore.read { modelContext in
            try modelContext.fetch(FetchDescriptor<TrackedApp>())
                .sorted(by: Self.isListedBefore)
                .map { target in
                    guard target.storeApp.appStoreID == target.appStoreID else {
                        throw KeywordResearchProjectCopyError.staleTarget(target.appStoreID)
                    }
                    return try Self.targetSnapshot(target)
                }
        }
    }

    /// Compares the project as it is now with the keywords of the app.
    func preview(
        project generation: KeywordResearchProjectGeneration,
        targetAppStoreID: Int64
    ) async throws -> KeywordResearchProjectCopyPreview {
        try Task.checkCancellation()

        return try await modelStore.read { modelContext in
            try Task.checkCancellation()
            let project = try Self.requireProject(
                generation: generation,
                in: modelContext
            )
            let target = try Self.requireTarget(
                appStoreID: targetAppStoreID,
                in: modelContext
            )
            let keywords = try Self.requireBoundedKeywords(
                projectID: project.id,
                in: modelContext
            )
            _ = try Self.requireQueries(for: keywords, in: modelContext)

            let identityKeys = keywords.map {
                TrackedAppKeyword.makeIdentityKey(
                    appStoreID: target.appStoreID,
                    term: $0.term,
                    storefront: $0.storefront,
                    platform: $0.platform
                )
            }
            let existingTracks = try Self.requireTargetTracks(
                target: target,
                identityKeys: identityKeys,
                in: modelContext
            )
            // Of keywords that only differ in the bytes of their accents, the
            // app gets the first one.
            var trackedIdentityKeys = Set(existingTracks.map(\.identityKey))
            let popularity = try Self.popularityByQueryKey(for: keywords, in: modelContext)
            let projectSnapshot = Self.projectSnapshot(project)
            let targetSnapshot = try Self.targetSnapshot(target)

            return KeywordResearchProjectCopyPreview(
                project: projectSnapshot,
                target: targetSnapshot,
                bundleCompatibility: Self.bundleCompatibility(
                    projectBundleID: projectSnapshot.bundleID,
                    targetBundleID: targetSnapshot.bundleID
                ),
                items: zip(keywords, identityKeys).map { keyword, identityKey in
                    KeywordResearchProjectCopyItem(
                        keyword: Self.keywordSnapshot(keyword),
                        trackIdentityKey: identityKey,
                        disposition: trackedIdentityKeys.insert(identityKey).inserted
                            ? .add
                            : .alreadyPresent,
                        popularity: popularity[keyword.queryKey]
                    )
                }
            )
        }
    }

    /// Copies the keywords of a preview, which may hold only some of the
    /// project's keywords. Refuses when the project, one of these keywords, or
    /// their tracks in the app have changed since the preview.
    func copy(
        preview: KeywordResearchProjectCopyPreview
    ) async throws -> KeywordResearchProjectCopyResult {
        try Task.checkCancellation()
        let now = now
        let mutationCheckpoint = mutationCheckpoint

        return try await modelStore.write { modelContext in
            try Task.checkCancellation()
            let project = try Self.requireProject(
                revision: preview.project.revision,
                in: modelContext
            )
            guard Self.projectSnapshot(project) == preview.project else {
                throw KeywordResearchProjectCopyError.stalePreview
            }

            let target = try Self.requireTarget(
                appStoreID: preview.target.appStoreID,
                in: modelContext
            )
            let currentTargetSnapshot = try Self.targetSnapshot(target)
            guard Self.sameTargetGeneration(currentTargetSnapshot, preview.target) else {
                throw KeywordResearchProjectCopyError.staleTarget(target.appStoreID)
            }

            let projectKeywords = try Self.requireBoundedKeywords(
                projectID: project.id,
                in: modelContext
            )
            guard let keywords = Self.keywords(of: preview, in: projectKeywords) else {
                throw KeywordResearchProjectCopyError.stalePreview
            }
            let queries = try Self.requireQueries(for: keywords, in: modelContext)
            let allIdentityKeys = preview.trackIdentityKeys
            let currentTracks = try Self.requireTargetTracks(
                target: target,
                identityKeys: allIdentityKeys,
                in: modelContext
            )
            let currentIdentityKeys = Set(currentTracks.map(\.identityKey))
            let plannedItems = preview.items.filter { $0.disposition == .add }
            let presentItems = preview.items.filter { $0.disposition == .alreadyPresent }
            let expectedIdentityKeys = Set(presentItems.map(\.trackIdentityKey))
                .subtracting(plannedItems.map(\.trackIdentityKey))
            let completeIdentityKeys = Set(allIdentityKeys)

            if currentIdentityKeys == completeIdentityKeys,
               currentIdentityKeys != expectedIdentityKeys {
                guard try Self.hasConvergedCopyPostcondition(
                    tracks: currentTracks,
                    preview: preview,
                    in: modelContext
                ) else {
                    throw KeywordResearchProjectCopyError.stalePreview
                }
                let identityKeys = Self.identityKeys(of: currentTracks, for: preview.items)
                return KeywordResearchProjectCopyResult(
                    project: preview.project,
                    target: currentTargetSnapshot,
                    trackIdentityKeys: identityKeys,
                    insertedTrackIdentityKeys: [],
                    alreadyPresentTrackIdentityKeys: identityKeys,
                    convergedCompletedCopy: true
                )
            }
            guard currentTargetSnapshot == preview.target else {
                throw KeywordResearchProjectCopyError.staleTarget(target.appStoreID)
            }
            guard currentIdentityKeys == expectedIdentityKeys else {
                throw KeywordResearchProjectCopyError.stalePreview
            }

            var insertedTracks: [TrackedAppKeyword] = []
            for item in plannedItems {
                try Task.checkCancellation()
                guard let query = queries[item.keyword.queryKey] else {
                    throw KeywordResearchProjectCopyError.sharedQueryNotFound(
                        item.keyword.queryKey
                    )
                }

                let track = TrackedAppKeyword(
                    term: item.keyword.term,
                    storefront: item.keyword.storefront,
                    platform: item.keyword.platform,
                    trackedApp: target,
                    query: query,
                    createdAt: now()
                )
                guard track.identityKey == item.trackIdentityKey else {
                    throw KeywordResearchProjectCopyError.stalePreview
                }
                track.notes = item.keyword.notes
                target.keywordTracks.append(track)
                modelContext.insert(track)
                insertedTracks.append(track)
                try mutationCheckpoint(insertedTracks.count)
            }
            try Task.checkCancellation()

            let tracks = currentTracks + insertedTracks
            return KeywordResearchProjectCopyResult(
                project: preview.project,
                target: preview.target,
                trackIdentityKeys: Self.identityKeys(of: tracks, for: preview.items),
                insertedTrackIdentityKeys: insertedTracks.map(\.identityKey),
                alreadyPresentTrackIdentityKeys: Self.identityKeys(of: currentTracks, for: presentItems),
                convergedCompletedCopy: false
            )
        }
    }
}

private extension KeywordResearchProjectCopyService {
    static func isListedBefore(_ first: TrackedApp, _ second: TrackedApp) -> Bool {
        if first.isPinned != second.isPinned { return first.isPinned }
        let order = first.name.localizedStandardCompare(second.name)
        return order == .orderedSame ? first.appStoreID < second.appStoreID : order == .orderedAscending
    }

    static func requireProject(
        generation: KeywordResearchProjectGeneration,
        in modelContext: ModelContext
    ) throws -> KeywordResearchProject {
        let projectID = generation.id
        var descriptor = FetchDescriptor<KeywordResearchProject>(
            predicate: #Predicate { project in
                project.id == projectID
            }
        )
        descriptor.fetchLimit = 1
        guard let project = try modelContext.fetch(descriptor).first,
              project.incarnationID == generation.incarnationID
        else {
            throw KeywordResearchProjectStoreError.projectNotFound(projectID)
        }
        return project
    }

    static func requireProject(
        revision: KeywordResearchProjectRevision,
        in modelContext: ModelContext
    ) throws -> KeywordResearchProject {
        let project = try requireProject(generation: revision.generation, in: modelContext)
        guard project.updatedAt == revision.updatedAt else {
            throw KeywordResearchProjectStoreError.staleProjectRevision(project.id)
        }
        return project
    }

    static func requireTarget(
        appStoreID: Int64,
        in modelContext: ModelContext
    ) throws -> TrackedApp {
        let targetAppStoreID = appStoreID
        var descriptor = FetchDescriptor<TrackedApp>(
            predicate: #Predicate { app in
                app.appStoreID == targetAppStoreID
            }
        )
        descriptor.fetchLimit = 1
        guard let target = try modelContext.fetch(descriptor).first else {
            throw KeywordResearchProjectCopyError.targetNotFound(appStoreID)
        }
        guard target.storeApp.appStoreID == appStoreID else {
            throw KeywordResearchProjectCopyError.staleTarget(appStoreID)
        }
        return target
    }

    static func requireBoundedKeywords(
        projectID: UUID,
        in modelContext: ModelContext
    ) throws -> [KeywordResearchKeyword] {
        let targetProjectID = projectID
        var descriptor = FetchDescriptor<KeywordResearchKeyword>(
            predicate: #Predicate { keyword in
                keyword.projectID == targetProjectID
            },
            sortBy: [
                SortDescriptor(\KeywordResearchKeyword.createdAt, order: .forward),
                SortDescriptor(\KeywordResearchKeyword.id, order: .forward)
            ]
        )
        descriptor.fetchLimit = KeywordResearchProjectStore.maximumKeywordCountPerProject + 1
        let keywords = try modelContext.fetch(descriptor)
        guard keywords.count <= KeywordResearchProjectStore.maximumKeywordCountPerProject else {
            throw KeywordResearchProjectCopyError.projectKeywordLimitExceeded(
                maximum: KeywordResearchProjectStore.maximumKeywordCountPerProject
            )
        }
        return keywords
    }

    static func requireQueries(
        for keywords: [KeywordResearchKeyword],
        in modelContext: ModelContext
    ) throws -> [ExactText: KeywordQuery] {
        let queryKeys = Set(keywords.map { ExactText($0.queryKey) }).map(\.value)
        guard !queryKeys.isEmpty else { return [:] }

        let descriptor = FetchDescriptor<KeywordQuery>(
            predicate: #Predicate { query in
                queryKeys.contains(query.queryKey)
            }
        )
        let queries = try modelContext.fetch(descriptor)
        let queriesByKey = Dictionary(uniqueKeysWithValues: queries.map { (ExactText($0.queryKey), $0) })
        for keyword in keywords {
            guard let query = queriesByKey[keyword.queryKey] else {
                throw KeywordResearchProjectCopyError.sharedQueryNotFound(keyword.queryKey)
            }
            guard query.queryKey == keyword.queryKey,
                  query.term == keyword.term,
                  query.storefront == keyword.storefront,
                  query.platform == keyword.platform
            else {
                throw KeywordResearchProjectCopyError.sharedQueryMismatch(keyword.queryKey)
            }
        }
        return queriesByKey
    }

    static func popularityByQueryKey(
        for keywords: [KeywordResearchKeyword],
        in modelContext: ModelContext
    ) throws -> [String: Int] {
        try KeywordDailyMetric.byQueryKey(keywords.map(\.queryKey), in: modelContext).compactMapValues(\.popularityScore)
    }

    static func requireTargetTracks(
        target: TrackedApp,
        identityKeys: [String],
        in modelContext: ModelContext
    ) throws -> [TrackedAppKeyword] {
        let boundedIdentityKeys = ExactText.spellings(of: identityKeys)
        guard !boundedIdentityKeys.isEmpty else { return [] }
        let targetAppStoreID = target.appStoreID
        let descriptor = FetchDescriptor<TrackedAppKeyword>(
            predicate: #Predicate { track in
                boundedIdentityKeys.contains(track.identityKey)
            }
        )
        let tracks = try modelContext.fetch(descriptor)
        for track in tracks {
            guard track.appStoreID == targetAppStoreID,
                  track.trackedApp === target,
                  track.trackedApp.appStoreID == target.appStoreID,
                  track.query.queryKey == track.queryKey,
                  track.query.queryKey == KeywordQuery.makeQueryKey(
                    term: track.query.term,
                    storefront: track.query.storefront,
                    platform: track.query.platform
                  ),
                  track.identityKey == TrackedAppKeyword.makeIdentityKey(
                    appStoreID: target.appStoreID,
                    term: track.term,
                    storefront: track.storefront,
                    platform: track.platform
                  )
            else {
                throw KeywordResearchProjectCopyError.targetTrackMismatch(track.identityKey)
            }
        }
        return tracks
    }

    /// The keys as they are stored. The app can have a keyword of the project
    /// with other bytes for the same accents.
    static func identityKeys(
        of tracks: [TrackedAppKeyword], for items: [KeywordResearchProjectCopyItem]
    ) -> [String] {
        let tracksByIdentity = Dictionary(grouping: tracks, by: \.identityKey)
        var found = Set<ExactText>()
        return items.compactMap { item in
            let matches = tracksByIdentity[item.trackIdentityKey] ?? []
            let track = matches.first(where: \.identityKey, isExactly: item.trackIdentityKey) ?? matches.first
            return track.flatMap { found.insert(ExactText($0.identityKey)).inserted ? $0.identityKey : nil }
        }
    }

    /// The previewed keywords, or nil if one of them is missing, changed, or
    /// listed twice.
    static func keywords(
        of preview: KeywordResearchProjectCopyPreview,
        in projectKeywords: [KeywordResearchKeyword]
    ) -> [KeywordResearchKeyword]? {
        var remaining = Dictionary(uniqueKeysWithValues: projectKeywords.map { ($0.id, $0) })
        var keywords: [KeywordResearchKeyword] = []
        for item in preview.items {
            guard let keyword = remaining.removeValue(forKey: item.keyword.id),
                  keywordSnapshot(keyword) == item.keyword,
                  item.trackIdentityKey == TrackedAppKeyword.makeIdentityKey(
                    appStoreID: preview.target.appStoreID,
                    term: keyword.term,
                    storefront: keyword.storefront,
                    platform: keyword.platform
                  )
            else { return nil }
            keywords.append(keyword)
        }
        return keywords
    }

    static func hasConvergedCopyPostcondition(
        tracks: [TrackedAppKeyword],
        preview: KeywordResearchProjectCopyPreview,
        in modelContext: ModelContext
    ) throws -> Bool {
        let plannedItems = preview.items.filter { $0.disposition == .add }
        let tracksByIdentity = Dictionary(tracks.map { ($0.identityKey, $0) }) { first, _ in first }
        for item in plannedItems {
            guard let track = tracksByIdentity[item.trackIdentityKey],
                  track.notes == item.keyword.notes,
                  track.rankingAppCount == nil,
                  track.lastRefreshAt == nil,
                  track.statusMessage == nil,
                  track.snapshots.isEmpty
            else { return false }
        }

        let plannedIdentityKeys = ExactText.spellings(of: plannedItems.map(\.trackIdentityKey))
        guard !plannedIdentityKeys.isEmpty else { return true }
        let snapshotCount = try modelContext.fetchCount(
            FetchDescriptor<TrackedKeywordDailyRanking>(
                predicate: #Predicate { snapshot in
                    plannedIdentityKeys.contains(snapshot.trackIdentityKey)
                }
            )
        )
        let statusCount = try modelContext.fetchCount(
            FetchDescriptor<TrackedKeywordRefreshStatus>(
                predicate: #Predicate { status in
                    plannedIdentityKeys.contains(status.trackIdentityKey)
                }
            )
        )
        let attemptCount = try modelContext.fetchCount(
            FetchDescriptor<TrackedAppKeywordRefreshAttempt>(
                predicate: #Predicate { attempt in
                    plannedIdentityKeys.contains(attempt.trackIdentityKey)
                }
            )
        )
        return snapshotCount == 0 && statusCount == 0 && attemptCount == 0
    }

    static func bundleCompatibility(
        projectBundleID: String?,
        targetBundleID: String?
    ) -> KeywordResearchBundleCompatibility {
        guard let projectBundleID = normalizedBundleID(projectBundleID),
              let targetBundleID = normalizedBundleID(targetBundleID)
        else { return .unavailable }
        return projectBundleID == targetBundleID ? .matches : .mismatch
    }

    static func normalizedBundleID(_ bundleID: String?) -> String? {
        guard let bundleID else { return nil }
        let normalized = bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized.isEmpty ? nil : normalized
    }

    static func sameTargetGeneration(
        _ lhs: KeywordResearchCopyTargetSnapshot,
        _ rhs: KeywordResearchCopyTargetSnapshot
    ) -> Bool {
        lhs.persistentIdentifierToken == rhs.persistentIdentifierToken
            && lhs.appStoreID == rhs.appStoreID
            && lhs.createdAt == rhs.createdAt
    }

    static func targetSnapshot(
        _ target: TrackedApp
    ) throws -> KeywordResearchCopyTargetSnapshot {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return KeywordResearchCopyTargetSnapshot(
            persistentIdentifierToken: try encoder.encode(target.persistentModelID),
            appStoreID: target.appStoreID,
            createdAt: target.createdAt,
            name: target.name,
            bundleID: target.bundleID,
            subtitle: target.subtitle,
            sellerName: target.sellerName,
            iconURLString: target.storeApp.iconURLString,
            defaultPlatform: target.defaultPlatform
        )
    }

    static func projectSnapshot(
        _ project: KeywordResearchProject
    ) -> KeywordResearchProjectSnapshot {
        KeywordResearchProjectSnapshot(
            id: project.id,
            incarnationID: project.incarnationID,
            name: project.name,
            bundleID: project.bundleID,
            defaultStorefront: project.defaultStorefront,
            defaultPlatform: project.defaultPlatform,
            notes: project.notes,
            createdAt: project.createdAt,
            updatedAt: project.updatedAt
        )
    }

    static func keywordSnapshot(
        _ keyword: KeywordResearchKeyword
    ) -> KeywordResearchKeywordSnapshot {
        KeywordResearchKeywordSnapshot(
            id: keyword.id,
            incarnationID: keyword.incarnationID,
            projectID: keyword.projectID,
            queryKey: keyword.queryKey,
            term: keyword.term,
            storefront: keyword.storefront,
            platform: keyword.platform,
            notes: keyword.notes,
            createdAt: keyword.createdAt,
            updatedAt: keyword.updatedAt
        )
    }
}
