import Foundation

extension AppServices {
    /// Refreshes the apps again that the last daily refresh could not update.
    func retryDailyRefresh(_ retry: LastRefresh.Retry) async throws {
        let previous = settingsStore.lastBackgroundRefreshRun
        let appStoreIDs: Set<Int64>? = if case .apps(let ids) = retry { ids } else { nil }

        // The lock keeps the background item from refreshing the same apps at the same time. When it is
        // taken, a refresh is running already and General shows it.
        let attempt = try await Self.dailyRefreshLock.attempt {
            await runAutomaticHeadlessRefresh(HeadlessRefreshRunRequest(
                scheduledFor: .now,
                refreshRatingsAndReviews: !settingsStore.hasRefreshedRatingsReviews(on: .now),
                appStoreIDs: appStoreIDs
            ))
        }
        if appStoreIDs != nil, let previous, case .acquired(let summary) = attempt {
            settingsStore.recordBackgroundRefreshRun(
                previous.updated(byRetry: BackgroundRefreshRunRecord(summary: summary))
            )
        }
    }

    /// Whether the background item, another process, refreshes at the moment.
    func isDailyRefreshRunningElsewhere() async -> Bool {
        // Without a refresh that was started and has no result yet there is nothing to look for.
        guard let startedAt = settingsStore.lastAutomaticRefreshClaimedAt,
              startedAt > settingsStore.lastBackgroundRefreshRun?.finishedAt ?? .distantPast
        else {
            return false
        }
        return if case .unavailable = try? await Self.dailyRefreshLock.attempt({}) { true } else { false }
    }

    private static var dailyRefreshLock: CrossProcessFileLock {
        CrossProcessFileLock(namespace: .current, fileName: BackgroundRefreshRuntime.dailyLockFileName)
    }
}

extension BackgroundRefreshRunRecord {
    /// The result of all apps after the failed ones were refreshed once more. A retry that did not get
    /// through its apps speaks for itself.
    func updated(byRetry retry: BackgroundRefreshRunRecord) -> BackgroundRefreshRunRecord {
        let hasResult = switch HeadlessRefreshRunDisposition(rawValue: retry.disposition) {
        case .noWork, .success, .partialFailure: true
        case .failure: retry.plannedAppCount > 0
        default: false
        }
        guard let failedApps, hasResult else { return retry }
        var result = self
        result.finishedAt = retry.finishedAt
        // An app that was deleted since then doesn't count any more.
        result.plannedAppCount -= failedApps.count - retry.plannedAppCount
        result.completedAppCount = result.plannedAppCount
        result.failedApps = retry.failedApps
        let failedCount = retry.failedApps?.count ?? 0
        let failedKeywordCount = research?.failed ?? 0
        let disposition: HeadlessRefreshRunDisposition = if result.plannedAppCount == 0, research == nil {
            .noWork
        } else if failedCount == 0 {
            failedKeywordCount == 0 ? .success : .partialFailure
        } else {
            failedCount == result.plannedAppCount ? .failure : .partialFailure
        }
        result.disposition = disposition.rawValue
        return result
    }
}
