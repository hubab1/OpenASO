import Foundation
import Observation

/// Everything that refreshes could not update. The cards in the sidebar, the signs in its rows and the
/// line above the pages of an app all come from here, so that they appear and go away together.
@Observable
@MainActor
final class RefreshProblemStore {
    /// By app. A problem stays until a later refresh works or a person closes it.
    private(set) var problems: [Int64: AppRefreshProblem] = [:]
    /// Why the popularity could not be loaded after Apple Ads was connected.
    private(set) var popularityProblem: ErrorText?
    /// What the daily refresh could not update. Its apps are in `problems`, too.
    private(set) var dailyProblem: DailyRefreshProblem?
    /// The last refresh that a person started, to say how many apps worked.
    private(set) var lastRun = RefreshProblemCard.LastRun()

    @ObservationIgnored private let settings: AppSettingsStore?
    /// When the problems were found that do not come from the daily refresh.
    @ObservationIgnored private var foundAt: [Int64: Date] = [:]

    /// - Parameter settings: Keeps the result of the daily refresh. Nil in previews.
    init(settings: AppSettingsStore?) {
        self.settings = settings
    }

    // MARK: - Results

    func keep(_ result: AppDetailRefreshResult, of request: AppDetailRefreshRequest) {
        let appStoreID = request.app.appStoreID
        problems[appStoreID] = AppRefreshProblem(result, of: request, after: problems[appStoreID])
        foundAt[appStoreID] = problems[appStoreID] == nil ? nil : .now
        updateDailyRecord(appStoreID) { $0.updated(by: result, of: request) }
    }

    func keep(_ error: any Error, ofApps appStoreIDs: [Int64]) {
        for id in appStoreIDs {
            problems[id] = AppRefreshProblem(error, appName: problems[id]?.appName ?? "")
            foundAt[id] = .now
        }
    }

    /// - Parameter appStoreID: Nil for all apps.
    func keep(popularityProblem: ErrorText?, ofApp appStoreID: Int64?) {
        if let appStoreID {
            problems[appStoreID] = problems[appStoreID]?.updating(popularity: popularityProblem)
        } else {
            self.popularityProblem = popularityProblem
        }
    }

    /// The App Store information of an app is up to date again.
    func clearInformation(ofApp appStoreID: Int64) {
        problems[appStoreID] = problems[appStoreID]?.withoutInformation
        updateDailyRecord(appStoreID) { $0.updatedInformation() }
    }

    func finishRun(appCount: Int, failedAppStoreIDs: Set<Int64>) {
        lastRun = .init(appCount: appCount, failedAppStoreIDs: failedAppStoreIDs)
    }

    /// Takes over what the daily refresh found. Something newer about the same app stays.
    func readDailyRecord(lastClaimedAt: Date?, isRunning: Bool) {
        let record = settings?.lastBackgroundRefreshRun
        if let record, record.plannedAppCount > 0, record.disposition != HeadlessRefreshRunDisposition.cancelled.rawValue {
            // It covered all apps, so what failed before it is out of date.
            for (id, date) in foundAt where date < record.scheduledFor {
                problems[id] = nil
                foundAt[id] = nil
            }
        }
        show(DailyRefreshProblem(record: record, lastClaimedAt: lastClaimedAt, isRunning: isRunning))
    }

    private func show(_ daily: DailyRefreshProblem?) {
        guard daily != dailyProblem else { return }
        dailyProblem = daily
        let failures = Dictionary(
            (daily?.apps ?? []).map { ($0.appStoreID, AppRefreshProblem($0)) }, uniquingKeysWith: { first, _ in first }
        )
        problems = failures.merging(problems.filter { !$0.value.isFromDailyRefresh }) { $1 }
    }

    // MARK: - Closing

    /// Hides what did not work for an app until the next refresh.
    func close(ofApp appStoreID: Int64) {
        guard let problem = problems[appStoreID] else { return }
        problems[appStoreID] = nil
        didClose(appStoreID, hadKeywords: !problem.keywords.isEmpty)
    }

    /// Hides what one page says about an app.
    func close(ofApp appStoreID: Int64, on page: AppDetailWorkspaceView) {
        guard let problem = problems[appStoreID] else { return }
        problems[appStoreID] = problem.closed(on: page)
        didClose(appStoreID, hadKeywords: page == .keywords && !problem.keywords.isEmpty)
    }

    /// Hides the card of the refreshes that a person started.
    func closeCard() {
        popularityProblem = nil
        problems.filter { !$0.value.isFromDailyRefresh }.keys.forEach(close)
    }

    func closeDailyCard() {
        problems.filter { $0.value.isFromDailyRefresh }.keys.forEach(close)
        if dailyProblem?.apps.isEmpty == true {
            settings?.updateBackgroundRefreshRun { $0.closedAt = .now }
        }
        dailyProblem = nil
    }

    private func didClose(_ appStoreID: Int64, hadKeywords: Bool) {
        settings?.updateBackgroundRefreshRun { record in
            guard record.failedApps?.contains(where: { $0.appStoreID == appStoreID }) == true else { return }
            record.closedAppStoreIDs = (record.closedAppStoreIDs ?? []).union([appStoreID])
        }
        if hadKeywords { settings?.closeKeywordFailures(ofApp: appStoreID) }
    }

    /// The background item then doesn't load the same again, and Settings counts the app as updated.
    private func updateDailyRecord(_ appStoreID: Int64, _ update: (FailedAppRefresh) -> FailedAppRefresh?) {
        guard settings?.lastBackgroundRefreshRun?.failedApps?.contains(where: { $0.appStoreID == appStoreID }) == true
        else { return }
        settings?.updateBackgroundRefreshRun { $0.updateFailedApp(appStoreID, update) }
    }
}
