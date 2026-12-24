import Foundation

/// What another try of the daily refresh covers.
enum DailyRefreshRetry: Hashable, Sendable {
    case allApps
    case failedApps([FailedAppRefresh])
}

/// How often the daily refresh was tried again on a day, without anybody asking for it.
struct DailyRefreshRetryCount: Codable, Equatable, Sendable {
    var day: Date
    var count: Int
}

/// Decides whether the refresh of today has to be tried again. The background item asks once an hour.
enum DailyRefreshRetryPolicy {
    static let maximumPerDay = 3
    /// Without it, a second window would start another try right away.
    static let minimumInterval: TimeInterval = 45 * 60

    struct Plan: Equatable {
        let retry: DailyRefreshRetry
        let earliestDate: Date
    }

    /// - Parameters:
    ///   - lastClaimedAt: When the last refresh was started, or the last try.
    ///   - count: The tries until now. Those of another day don't count.
    static func plan(
        record: BackgroundRefreshRunRecord?,
        lastClaimedAt: Date?,
        count: DailyRefreshRetryCount?,
        now: Date,
        calendar: Calendar
    ) -> Plan? {
        guard let lastClaimedAt, calendar.isDate(lastClaimedAt, inSameDayAs: now),
              triesToday(count, now: now, calendar: calendar) < maximumPerDay,
              let retry = retry(record: record, lastClaimedAt: lastClaimedAt, calendar: calendar)
        else { return nil }
        return Plan(retry: retry, earliestDate: lastClaimedAt.addingTimeInterval(minimumInterval))
    }

    private static func retry(
        record: BackgroundRefreshRunRecord?, lastClaimedAt: Date, calendar: Calendar
    ) -> DailyRefreshRetry? {
        // A result from another day belongs to a refresh before this one, which was shut down half-way.
        guard let record, calendar.isDate(record.scheduledFor, inSameDayAs: lastClaimedAt) else { return .allApps }

        switch HeadlessRefreshRunDisposition(rawValue: record.disposition) {
        case .noWork, .success, .cancelled, .skippedAlreadyRunning, .rejectedRequestConflict, nil:
            // Somebody stopped it, or there is nothing to do.
            return nil
        case .partialFailure, .failure:
            if let failedApps = record.failedApps, !failedApps.isEmpty { return .failedApps(failedApps) }
            // Failed research keywords are tried again on their own page.
            return record.plannedAppCount == 0 && record.research == nil ? .allApps : nil
        }
    }

    static func triesToday(_ count: DailyRefreshRetryCount?, now: Date, calendar: Calendar) -> Int {
        guard let count, calendar.isDate(count.day, inSameDayAs: now) else { return 0 }
        return count.count
    }
}

extension BackgroundRefreshRunRecord {
    /// Nothing reached Apple, for example because the Mac woke up before its Wi-Fi did.
    /// Such a try does not count, so that the refresh is made up for as soon as the Mac is online.
    var wasOffline: Bool {
        guard let failedApps, !failedApps.isEmpty else { return false }
        return failedApps.count == plannedAppCount && failedApps.allSatisfy { $0.reason == .unreachable }
    }

    /// The failed apps without what a person took off the screen.
    var shownFailedApps: [FailedAppRefresh] {
        (failedApps ?? []).filter { closedAppStoreIDs?.contains($0.appStoreID) != true }.compactMap { app in
            AppDetailWorkspaceView.allCases.reduce(app) { rest, page in
                closedPages?[page.rawValue]?.contains(app.appStoreID) == true ? rest?.closed(on: page) : rest
            }
        }
    }

    /// - Parameter page: Nil for everything about the app.
    mutating func close(_ appStoreID: Int64, on page: AppDetailWorkspaceView?) {
        guard failedApps?.contains(where: { $0.appStoreID == appStoreID }) == true else { return }
        if let page {
            closedPages = (closedPages ?? [:]).merging([page.rawValue: [appStoreID]]) { $0.union($1) }
        } else {
            closedAppStoreIDs = (closedAppStoreIDs ?? []).union([appStoreID])
        }
    }

    /// Leaves out an app that was refreshed in the meantime, or a part of it.
    mutating func updateFailedApp(_ appStoreID: Int64, _ update: (FailedAppRefresh) -> FailedAppRefresh?) {
        guard let index = failedApps?.firstIndex(where: { $0.appStoreID == appStoreID }), let app = failedApps?[index]
        else { return }
        if let rest = update(app) {
            failedApps?[index] = rest
        } else {
            failedApps?.remove(at: index)
        }
        if failedApps?.isEmpty == true {
            disposition = (research?.failed ?? 0) == 0
                ? HeadlessRefreshRunDisposition.success.rawValue
                : HeadlessRefreshRunDisposition.partialFailure.rawValue
        }
    }
}

extension AppSettingsStore {
    /// Keeps the result of a daily refresh for Settings and the card in the sidebar.
    /// - Parameter retriedAppStoreIDs: The apps that had failed before, when only they were refreshed.
    func recordDailyRefresh(_ record: BackgroundRefreshRunRecord, retriedAppStoreIDs: Set<Int64>?) {
        // Another process can have written a newer one.
        reloadBackgroundRefreshState()
        let previous = retriedAppStoreIDs == nil ? nil : lastBackgroundRefreshRun
        var result = previous?.updated(byRetry: record, of: retriedAppStoreIDs) ?? record
        switch HeadlessRefreshRunDisposition(rawValue: record.disposition) {
        case .skippedAlreadyRunning, .rejectedRequestConflict:
            return
        case .cancelled:
            // The apps of the first try are still not updated.
            if let previous {
                result = previous
                result.finishedAt = record.finishedAt
            }
        default:
            break
        }
        recordBackgroundRefreshRun(result)
        if record.wasOffline, let count = automaticRetryCount, count.count > 0 {
            automaticRetryCount = DailyRefreshRetryCount(day: count.day, count: count.count - 1)
        }
    }
}
