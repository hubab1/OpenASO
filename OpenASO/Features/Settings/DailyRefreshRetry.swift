import Foundation

extension AppServices {
    /// Refreshes again what the last daily refresh could not update.
    /// - Returns: False when the background item, another process, refreshes at the moment.
    @discardableResult
    func retryDailyRefresh(_ retry: LastRefresh.Retry) async throws -> Bool {
        // The lock keeps the background item from refreshing the same apps at the same time. When it is
        // taken, a refresh is running already and General shows it.
        let attempt = try await Self.dailyRefreshLock.attempt {
            settingsStore.reloadBackgroundRefreshState()
            let failedApps = settingsStore.lastBackgroundRefreshRun?.failedApps ?? []
            let retry: DailyRefreshRetry = switch retry {
            case .allApps: .allApps
            case .apps(let ids): .failedApps(failedApps.filter { ids.contains($0.appStoreID) })
            }
            _ = await runAutomaticHeadlessRefresh(HeadlessRefreshRunRequest(
                scheduledFor: .now,
                refreshRatingsAndReviews: !settingsStore.hasRefreshedRatingsReviews(on: .now),
                retry: retry
            ))
        }
        return if case .acquired = attempt { true } else { false }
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
    /// - Parameter appStoreIDs: The apps that were tried again. Nil for all that failed.
    func updated(
        byRetry retry: BackgroundRefreshRunRecord, of appStoreIDs: Set<Int64>? = nil
    ) -> BackgroundRefreshRunRecord {
        let hasResult = switch HeadlessRefreshRunDisposition(rawValue: retry.disposition) {
        case .noWork, .success, .partialFailure: true
        case .failure: retry.plannedAppCount > 0
        default: false
        }
        guard let failedApps, hasResult else { return retry }
        var result = self
        result.finishedAt = retry.finishedAt
        // An app that was deleted since then doesn't count any more.
        let others = failedApps.filter { appStoreIDs?.contains($0.appStoreID) == false }
        result.plannedAppCount -= failedApps.count - others.count - retry.plannedAppCount
        result.completedAppCount = result.plannedAppCount
        result.failedApps = others + (retry.failedApps ?? [])
        let failedCount = result.failedApps?.count ?? 0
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
