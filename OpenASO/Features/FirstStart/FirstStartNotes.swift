import SwiftUI

/// What the first screen says about OpenASO's habits. It only says what is true with the current settings.
struct FirstStartNotes: Equatable {
    static let storage = "Your apps, keywords, and history stay on this Mac."

    let dailyCheck: String?
    /// The name of the Settings window follows as a link.
    let usageData: String?

    /// - Parameters:
    ///   - checkMinutes: When the daily check starts, in minutes after midnight. Nil if it is switched off.
    ///   - sendsUsageData: Whether the switch for usage data is on.
    init(checkMinutes: Int?, sendsUsageData: Bool, locale: Locale = .autoupdatingCurrent) {
        dailyCheck = checkMinutes.map {
            // A day without clock changes, because on some real days an hour is missing.
            let time = Date(timeIntervalSinceReferenceDate: TimeInterval($0 * 60))
            let style = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: .gmt)
            return "OpenASO checks your ranks once a day, after \(time.formatted(style))."
        }
        usageData = sendsUsageData
            ? "\(checkMinutes == nil ? "OpenASO" : "It") sends anonymous usage data. You can turn this off in"
            : nil
    }
}

/// The quiet lines at the bottom of the first screen.
struct FirstStartNotesView: View {
    @Environment(AppServices.self) private var services
    @Environment(\.openSettings) private var openSettings

    private var notes: FirstStartNotes {
        let settings = services.settingsStore
        return FirstStartNotes(
            checkMinutes: settings.isAutomaticRefreshEnabled ? settings.refreshTimeMinutes : nil,
            sendsUsageData: settings.isAnalyticsEnabled
        )
    }

    var body: some View {
        let notes = notes
        VStack(alignment: .leading, spacing: 5) {
            FirstStartNote(systemImage: "lock.shield.fill") {
                Text(FirstStartNotes.storage)
            }
            if let dailyCheck = notes.dailyCheck {
                FirstStartNote(systemImage: "clock.fill") {
                    Text(dailyCheck)
                }
            }
            if let usageData = notes.usageData {
                FirstStartNote(systemImage: "chart.bar.fill") {
                    Text(usageData)
                    Button("Settings") {
                        services.settingsStore.requestSettingsFocus(.analytics)
                        openSettings()
                    }
                    .buttonStyle(.link)
                    .foregroundStyle(.link)
                    .padding(.leading, 3)
                    Text(".")
                        .accessibilityHidden(true)
                }
                .onSeen { services.analyticsService.noticeWasShown() }
            }
        }
    }
}

private struct FirstStartNote<Content: View>: View {
    let systemImage: String
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Image(systemName: systemImage)
                .frame(width: FirstStepsLayout.iconWidth)
                .padding(.trailing, FirstStepsLayout.spacing)
                .accessibilityHidden(true)
            content
        }
        .captionText()
        .fixedSize()
    }
}
