import AppKit
import SwiftUI

/// The daily refresh and the anonymous analytics.
struct GeneralSettingsTab: View {
    var body: some View {
        SettingsPage {
            DailyRefreshSection()
            AnalyticsSection()
        }
    }
}

private struct DailyRefreshSection: View {
    @Environment(AppServices.self) private var services

    @State private var now = Date.now
    @State private var isRunningElsewhere = false
    @State private var isRetrying = false
    @State private var retryProblem: ErrorText?

    private var settings: AppSettingsStore { services.settingsStore }
    private var agent: BackgroundRefreshAgentController { services.backgroundRefreshAgentController }

    var body: some View {
        Section {
            Toggle(isOn: isEnabled) {
                Text("Daily Refresh")
                Text("Updates ranks, ratings and reviews of all apps in OpenASO, even while it is closed.")
                    .captionText()
                Text("Also checks the keywords of research projects with “Refresh daily” switched on.")
                    .captionText()
            }

            Picker(selection: hour) {
                ForEach(0..<24, id: \.self) { hour in
                    Text(DisplayText.hour(hour)).tag(hour)
                }
            } label: {
                Text("Refresh Time")
                if let nextRefresh {
                    Text(nextRefresh).captionText()
                }
            }
            .disabled(!settings.isAutomaticRefreshEnabled)

            if settings.isAutomaticRefreshEnabled, let backgroundProblem {
                SettingsStatusRow(backgroundProblem, alignsWithPlainRows: true) {
                    if agent.status == .requiresApproval {
                        Button("Open System Settings", action: agent.openSystemSettings)
                    } else {
                        Button("Try Again") {
                            Task { await agent.reconcile(isEnabled: true) }
                        }
                    }
                }
            }

            LastRefreshRow(refresh: lastRefresh, isRetryDisabled: isRetrying) { retry in
                Task { await tryAgain(retry) }
            }

            if let retryProblem {
                MessageRow(error: retryProblem, close: { self.retryProblem = nil })
            }
        }
        .task {
            await agent.refreshStatus()
        }
        .task {
            await services.observeHeadlessRefreshes()
        }
        .task {
            // The background item is another process. Its results only show up when they are read again.
            while !Task.isCancelled {
                settings.reloadBackgroundRefreshState()
                isRunningElsewhere = await services.isDailyRefreshRunningElsewhere()
                now = .now
                try? await Task.sleep(for: .seconds(5))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // The person may come back from System Settings.
            Task { await agent.refreshStatus() }
        }
    }

    private var isEnabled: Binding<Bool> {
        Binding {
            settings.isAutomaticRefreshEnabled
        } set: { isEnabled in
            settings.setAutomaticRefreshEnabled(isEnabled)
            Task { await agent.reconcile(isEnabled: isEnabled) }
        }
    }

    private var hour: Binding<Int> {
        Binding { settings.refreshHour } set: { settings.saveRefreshHour($0) }
    }

    private var nextRefresh: String? {
        DailyRefreshStatus.nextRefresh(
            configuration: settings.scheduleConfiguration,
            lastClaimedAt: settings.lastAutomaticRefreshClaimedAt,
            agentStatus: agent.status,
            now: now
        )
    }

    private var backgroundProblem: SettingsStatus? {
        DailyRefreshStatus.backgroundProblem(
            agentStatus: agent.status,
            isBeingSetUp: agent.isReconciling,
            error: agent.lastError
        )
    }

    private var lastRefresh: LastRefresh {
        LastRefresh(
            activeRun: services.headlessRefreshSnapshot.activeRun,
            isRunningElsewhere: isRunningElsewhere,
            record: settings.lastBackgroundRefreshRun,
            lastClaimedAt: settings.lastAutomaticRefreshClaimedAt,
            now: now
        )
    }

    private func tryAgain(_ retry: LastRefresh.Retry) async {
        guard !isRetrying else { return }
        retryProblem = nil
        isRetrying = true
        defer { isRetrying = false }
        do {
            try await services.retryDailyRefresh(retry)
        } catch {
            retryProblem = ErrorText(
                "OpenASO couldn't start the refresh. Try again in a moment.",
                details: ErrorText.technicalDetails(of: error)
            )
        }
    }
}

private struct LastRefreshRow: View {
    let refresh: LastRefresh
    let isRetryDisabled: Bool
    let tryAgain: (LastRefresh.Retry) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SettingsStatusRow(refresh.status, alignsWithPlainRows: true) {
                if let retry = refresh.retry {
                    Button("Try Again") { tryAgain(retry) }
                        .disabled(isRetryDisabled)
                }
            }
            if let progress = refresh.progress {
                ProgressView(value: Double(progress.completed), total: Double(progress.total))
                    .accessibilityLabel("Daily refresh")
            }
        }
    }
}

private struct AnalyticsSection: View {
    @Environment(AppServices.self) private var services

    var body: some View {
        Section {
            Toggle(isOn: isEnabled) {
                Text("Share Anonymous Analytics")
                Text("Sends which features you use, plus details such as your macOS version and language.")
                    .captionText()
                Text("Never sends your apps, keywords, reviews or keys.")
                    .captionText()
            }
            DisclosureGroup("What is sent") {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Self.sentData, id: \.self) { text in
                        Text(text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.leading, SettingsDisclosureStyle.indent)
            }
        }
    }

    private static let sentData = [
        "That you open OpenASO, Settings or a page of an app, add or remove apps and keywords, refresh, "
            + "translate or answer a review, or use a CSV file, and whether it worked. "
            + "Amounts only as a rough range such as “6-20”.",
        "The version of OpenASO and macOS, the processor type, screen size, language and time zone, "
            + "and whether your Mac uses Wi-Fi.",
        "A random ID for this Mac. It is not connected to your name or your Apple Account.",
        "The analytics service PostHog receives all this. Like every website you open, it also sees your IP address."
    ]

    private var isEnabled: Binding<Bool> {
        Binding {
            services.settingsStore.isAnalyticsEnabled
        } set: { isEnabled in
            services.analyticsService.setAnalyticsEnabled(isEnabled)
        }
    }
}
