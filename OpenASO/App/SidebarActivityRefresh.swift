import SwiftUI

/// The running refresh, or for a few seconds what it has done. Its numbers change many times a second,
/// and only this view follows them.
struct SidebarRefreshCard: View {
    @Environment(AppServices.self) private var services

    var body: some View {
        let store = services.refreshProgressStore

        if let job = store.currentJob {
            RunningActivityCard(
                title: job.title,
                fraction: store.fraction,
                detail: job.detail(store.activeRefresh),
                waiting: RefreshJob.waitingText(store.waitingJobs),
                isStopping: job.isStopping,
                stop: services.appRefresh.stop
            )
        } else if let result = store.result {
            FinishedActivityCard(
                kind: result.wasStopped ? .stopped : .done, title: result.title, text: result.text,
                close: store.closeResult
            )
            .onHover(perform: store.holdResult)
        }
    }
}

/// What refreshes could not update. A card stays until a person closes it or another refresh works.
struct SidebarRefreshProblemCards: View {
    @Environment(AppServices.self) private var services
    @Environment(\.openSettings) private var openSettings

    let trackedApps: [TrackedApp]

    @State private var retryProblem: String?

    var body: some View {
        let store = services.appRefresh.problemStore
        let problems = shownProblems

        if let daily = store.dailyProblem, !runsDailyRefresh,
           let card = RefreshProblemCard(daily: daily, problems: problems) {
            FinishedActivityCard(
                kind: .problem, title: card.title, text: card.text,
                reasons: card.reasons + [retryProblem].compactMap(\.self), details: card.details,
                actions: daily.retry.map { retry in
                    [.init(title: "Try Again", isEnabled: !isBusy) { tryAgain(retry, of: card) }]
                } ?? [],
                close: {
                    retryProblem = nil
                    store.closeDailyCard()
                }
            )
        }
        if let card = RefreshProblemCard(
            problems: problems.filter { !$0.value.isFromDailyRefresh },
            popularityProblem: runsPopularityRefresh ? nil : store.popularityProblem, lastRun: store.lastRun
        ) {
            FinishedActivityCard(
                kind: .problem, title: card.title, text: card.text, reasons: card.reasons, details: card.details,
                actions: [action(for: card)],
                close: store.closeCard
            )
        }
    }

    /// Without the apps that are being refreshed again, and those that were deleted.
    private var shownProblems: [Int64: AppRefreshProblem] {
        let problems = services.appRefresh.problems
        guard !problems.isEmpty else { return [:] }
        let trackedIDs = Set(trackedApps.map(\.appStoreID))
        let jobs = services.refreshProgressStore.jobs
        return problems.filter { id, _ in trackedIDs.contains(id) && !jobs.contains { $0.covers(id) } }
    }

    private var isBusy: Bool { services.refreshProgressStore.hasJobs }

    private var runsDailyRefresh: Bool {
        services.refreshProgressStore.jobs.contains { $0.kind == .daily }
    }

    private var runsPopularityRefresh: Bool {
        services.refreshProgressStore.jobs.contains { $0.kind == .popularity(appName: nil) }
    }

    /// Popularity only comes back when a person signs in again.
    private func action(for card: RefreshProblemCard) -> FinishedActivityCard.Action {
        if card.missesOnlyPopularity, services.appleAdsWebSessionStore.requiresReconnect {
            return .init(title: "Sign In Again…") {
                services.settingsStore.requestSettingsFocus(.webSession)
                openSettings()
            }
        }
        return .init(title: "Try Again", isEnabled: !isBusy) {
            if card.appStoreIDs.isEmpty {
                services.appRefresh.refreshStalePopularity(services: services)
            } else {
                services.appRefresh.tryAgain(card.appStoreIDs, services: services)
            }
        }
    }

    private func tryAgain(_ retry: LastRefresh.Retry, of card: RefreshProblemCard) {
        retryProblem = nil
        // Some of the apps can have been refreshed since the night.
        let retry = if case .apps = retry { LastRefresh.Retry.apps(Set(card.appStoreIDs)) } else { retry }
        Task {
            do {
                let didRun = try await services.retryDailyRefresh(retry)
                retryProblem = didRun ? nil : "A refresh runs in the background already. Its result appears here."
                if didRun { await services.appRefresh.readDailyResult(services: services, isRetry: true) }
            } catch {
                retryProblem = "OpenASO couldn't start the refresh. Try again in a moment."
            }
        }
    }
}

extension View {
    /// Shows the result of the daily refresh, which mostly runs in the background item, another process.
    func followsDailyRefresh() -> some View {
        modifier(DailyRefreshFollower())
    }
}

private struct DailyRefreshFollower: ViewModifier {
    @Environment(AppServices.self) private var services
    @Environment(\.appearsActive) private var appearsActive

    func body(content: Content) -> some View {
        content
            // Starts anew when a person comes back to the window, in the morning for example.
            .task(id: appearsActive) {
                while !Task.isCancelled {
                    let isRunning = await services.appRefresh.readDailyResult(services: services)
                    try? await Task.sleep(for: isRunning ? .seconds(20) : .seconds(5 * 60))
                }
            }
    }
}

/// Marks an app in the sidebar that refreshes could not update.
struct SidebarProblemSign: View {
    @Environment(AppServices.self) private var services

    let appStoreID: Int64

    var body: some View {
        if let problem = services.appRefresh.problems[appStoreID] {
            // VoiceOver reads it each time it comes to the app, so it leaves out the reasons.
            sign(problem.fullText, spokenText: problem.summary)
        } else if let text = services.appMetadataRefreshProgressStore.problemText(ofApp: appStoreID) {
            sign(text, spokenText: text)
        }
    }

    private func sign(_ text: String, spokenText: String) -> some View {
        Image(systemName: "exclamationmark.triangle.fill")
            .imageScale(.small)
            .foregroundStyle(.attention)
            .help(text)
            .accessibilityLabel(spokenText)
    }
}
