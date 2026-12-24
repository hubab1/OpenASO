import Foundation

/// The words of a card that says what refreshes could not update.
struct RefreshProblemCard: Equatable {
    /// How many apps a refresh covered, and which of them failed.
    struct LastRun: Equatable {
        var appCount = 0
        var failedAppStoreIDs: Set<Int64> = []
    }

    let title: String
    /// Counts what is missing. Nil when the title does that.
    let text: String?
    /// Full sentences. With several apps each one names its apps.
    let reasons: [String]
    let details: String?
    let appStoreIDs: [Int64]
    var missesOnlyPopularity = false

    /// What did not work in refreshes that a person started. Nil when there is nothing.
    init?(problems: [Int64: AppRefreshProblem], popularityProblem: ErrorText? = nil, lastRun: LastRun = LastRun()) {
        let apps = problems.sorted { ($0.value.appName, $0.key) < ($1.value.appName, $1.key) }
        appStoreIDs = apps.map(\.key)

        switch apps.count {
        case 0:
            guard let popularityProblem else { return nil }
            title = "Popularity"
            text = "Popularity could not be updated"
            reasons = [popularityProblem.message]
            details = popularityProblem.details
            missesOnlyPopularity = true
        case 1:
            let problem = apps[0].value
            title = problem.appName.isEmpty ? "Refresh" : DisplayText.shortAppName(problem.appName)
            text = problem.summary
            missesOnlyPopularity = problem.failedParts == [.popularity]
            reasons = problem.reasons.map(\.message)
            let texts = problem.reasons.compactMap(\.details)
            details = texts.isEmpty ? nil : texts.joined(separator: "\n")
        default:
            let isLastRun = Set(appStoreIDs).isSubset(of: lastRun.failedAppStoreIDs)
            let updatedCount = lastRun.appCount - apps.count
            title = isLastRun && updatedCount > 0
                ? "\(DisplayText.count(updatedCount, "app")) updated, \(apps.count.formatted()) failed"
                : "\(DisplayText.count(apps.count, "app")) could not be updated"
            text = nil
            reasons = Self.reasons(apps.map { ($0.value.appName, $0.value.reasons.first?.message ?? "") })
            details = Self.details(apps.map { ($0.value.appName, $0.value.summary, $0.value.reasons.first) })
        }
    }

    /// What is left of the daily refresh. Nil when all its apps were refreshed or closed since then.
    /// - Parameter problems: Those that come from the daily refresh.
    init?(daily: DailyRefreshProblem, problems: [Int64: AppRefreshProblem]) {
        let apps = daily.apps.filter { problems[$0.appStoreID]?.isFromDailyRefresh == true }
        guard daily.apps.isEmpty || !apps.isEmpty else { return nil }
        title = daily.title
        text = daily.text
        appStoreIDs = apps.map(\.appStoreID)
        // The same words as in Settings.
        reasons = LastRefresh.reasons(for: apps)
        details = daily.details ?? Self.details(apps.map { app in
            (app.name, problems[app.appStoreID]?.summary ?? "", ErrorText(app.message, details: app.details))
        })
    }

    /// For VoiceOver, when it appears.
    var announcement: String {
        ([title, text].compactMap(\.self) + reasons).joinedSentences
    }

    /// One sentence per reason: "Otter and Fireflies: Apple is limiting requests. Try again in a few minutes."
    private static func reasons(_ apps: [(name: String, message: String)]) -> [String] {
        var messages: [String] = []
        for app in apps where !messages.contains(app.message) { messages.append(app.message) }
        // The title counts them, and names would only push the reason off the card. The details have them all.
        if messages.count == 1, apps.count > 3 { return messages }
        return messages.map { message in
            let names = apps.filter { $0.message == message }.map(\.name)
            return "\(LastRefresh.nameList(DisplayText.shortAppNames(names))): \(message)"
        }
    }

    /// One line per app. Only useful when the sentences leave something out.
    private static func details(_ apps: [(name: String, summary: String, reason: ErrorText?)]) -> String? {
        guard !apps.isEmpty else { return nil }
        return apps.map { app in
            let text = "\(app.name): \(app.summary.prefix(1).lowercased())\(app.summary.dropFirst())."
            return [text, app.reason?.details].compactMap(\.self).joined(separator: " ")
        }.joined(separator: "\n")
    }
}
