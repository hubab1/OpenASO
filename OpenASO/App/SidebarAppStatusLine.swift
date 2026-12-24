import SwiftUI

/// The second line of an app in the sidebar: what the last check of its keywords found.
struct SidebarAppStatusLine: View {
    @Environment(AppServices.self) private var services

    let appStoreID: Int64

    var body: some View {
        let summary = summary

        TimelineView(.everyDay) { timeline in
            Text(text(for: summary))
                .lineLimit(1)
                .help(summary.help(now: timeline.date))
        }
    }

    private func text(for summary: AppCheckSummary) -> String {
        if services.refreshProgressStore.isCheckingKeywords(ofApp: appStoreID) { return "Checking…" }
        // A blank line keeps the space until the keywords were read.
        return services.keywordWorkspaces.checkSummaries == nil ? " " : summary.text
    }

    /// The number of keywords is there first.
    private var summary: AppCheckSummary {
        let store = services.keywordWorkspaces
        let keywordCount = store.keywordCounts[appStoreID] ?? 0
        guard keywordCount > 0, var summary = store.checkSummaries?[appStoreID] else {
            return AppCheckSummary(keywordCount: keywordCount)
        }
        summary.keywordCount = keywordCount
        return summary
    }
}

private extension AppRefreshProgressStore {
    /// Whether the ranks of an app are being fetched now, or its new keywords wait for that.
    func isCheckingKeywords(ofApp appStoreID: Int64) -> Bool {
        checkedAppID == appStoreID || jobs.contains { $0.coversOnlyKeywords && $0.covers(appStoreID) }
    }
}

/// Updates a text such as "today at 05:12" when the day changes.
struct EveryDaySchedule: TimelineSchedule {
    func entries(from startDate: Date, mode: TimelineScheduleMode) -> AnySequence<Date> {
        AnySequence(sequence(first: startDate) { date in
            Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: date))
        })
    }
}

extension TimelineSchedule where Self == EveryDaySchedule {
    static var everyDay: EveryDaySchedule { EveryDaySchedule() }
}
