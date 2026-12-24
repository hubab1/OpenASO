import Foundation

/// What the daily refresh could not update, for the card people find in the morning.
struct DailyRefreshProblem: Equatable, Sendable {
    /// "Last night: 8 of 10 apps updated"
    let title: String
    /// Says more when no app is to blame.
    let text: String?
    var details: String?
    /// Without those that a person took off the screen.
    let apps: [FailedAppRefresh]
    /// Nil when it can only be tried again on another page.
    let retry: LastRefresh.Retry?

    /// Nil when there is nothing that a person should know.
    /// - Parameter isRunning: Whether the daily refresh runs at the moment, here or in the background.
    init?(
        record: BackgroundRefreshRunRecord?,
        lastClaimedAt: Date?,
        isRunning: Bool,
        now: Date = .now,
        calendar: Calendar = .autoupdatingCurrent
    ) {
        // Older versions kept no result.
        guard let record else { return nil }
        let closedAt = record.closedAt ?? .distantPast
        if !isRunning, let lastClaimedAt, lastClaimedAt > record.finishedAt {
            guard closedAt < lastClaimedAt else { return nil }
            title = "\(Self.name(of: lastClaimedAt, now: now, calendar: calendar)): not finished"
            text = "OpenASO or your Mac was shut down during the refresh."
            apps = []
            retry = .allApps
            return
        }
        guard closedAt < record.finishedAt else { return nil }
        let name = Self.name(of: record.scheduledFor, now: now, calendar: calendar)
        let failedApps = record.failedApps ?? []

        switch HeadlessRefreshRunDisposition(rawValue: record.disposition) {
        case .partialFailure, .failure:
            break
        default:
            return nil
        }
        if !failedApps.isEmpty {
            apps = failedApps.filter { record.closedAppStoreIDs?.contains($0.appStoreID) != true }
            guard !apps.isEmpty else { return nil }
            let updated = max(0, record.plannedAppCount - failedApps.count)
            title = "\(name): \(updated.formatted()) of \(DisplayText.count(record.plannedAppCount, "app")) updated"
            text = nil
            retry = .apps(Set(apps.map(\.appStoreID)))
        } else if let research = record.research, research.failed > 0 {
            title = "\(name): \(DisplayText.count(research.failed, "keyword")) could not be checked"
            text = "They belong to your research projects. Try again in Keyword Research."
            apps = []
            retry = nil
        } else if record.plannedAppCount == 0 {
            title = "\(name): no app was updated"
            text = "OpenASO couldn't read your apps."
            details = record.issueMessage
            apps = []
            retry = .allApps
        } else {
            // A missing popularity, for example, which the page of the app explains.
            return nil
        }
    }

    /// Most people let it run while they sleep. Somebody else can have chosen the afternoon.
    private static func name(of date: Date, now: Date, calendar: Calendar) -> String {
        let hour = calendar.component(.hour, from: date)
        let isRecent = now.timeIntervalSince(date) < 24 * 60 * 60
        return isRecent && (hour < 9 || hour >= 21) ? "Last night" : "Daily refresh"
    }
}
