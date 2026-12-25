import SwiftUI

/// "Checked 23m ago", which opens a menu with the older checks, and the button that checks the keyword again.
struct KeywordRankingCheckControl: View {
    let checks: KeywordRankingChecksModel
    let isTracked: Bool
    let checkAgain: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            if checks.isChecking {
                ProgressView().controlSize(.small)
                Text("Checking").padding(.horizontal, 4)
                Button("Stop", action: checks.stopChecking)
                    .buttonStyle(.link)
                    .help("Stop checking this keyword")
            } else if let shown = checks.shown {
                CheckMenu(checks: checks, shown: shown, isTracked: isTracked)
                Button("Check Again", systemImage: "arrow.clockwise", action: checkAgain)
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.secondary)
                    .iconHitArea()
                    .buttonStyle(.plain)
                    .help("Check this keyword again")
            }
        }
        .frame(height: 24)
    }
}

private struct CheckMenu: View {
    let checks: KeywordRankingChecksModel
    let shown: KeywordRankingCrawlSummary
    let isTracked: Bool

    var body: some View {
        TimelineView(.everyMinute) { timeline in
            let title = title(now: timeline.date)
            if let all = checks.checks, all.count > 1 {
                Menu {
                    items(KeywordRankingCheckList(all))
                } label: {
                    title
                }
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .help("\(DisplayText.moment(shown.searchedAt)). Click to open an older check.")
            } else {
                title.help(DisplayText.moment(shown.searchedAt))
            }
        }
        .monospacedDigit()
    }

    private func title(now: Date) -> Text {
        let date = shown.searchedAt
        guard checks.olderCheck == nil else { return Text("Checked \(DisplayText.day(date))") }
        return Text("Checked \(DisplayText.age(of: date, now: now))")
            .accessibilityLabel(Text("Checked \(DisplayText.spokenAge(of: date, now: now))"))
    }

    @ViewBuilder
    private func items(_ list: KeywordRankingCheckList) -> some View {
        picker(list.recent)
        if !list.months.isEmpty {
            Divider()
            ForEach(list.months) { month in
                Menu(month.title) { picker(month.checks) }
            }
        }
    }

    private func picker(_ items: [KeywordRankingCrawlSummary]) -> some View {
        Picker("Checks", selection: Binding { shown.id } set: { checks.show(checkWithID: $0) }) {
            ForEach(items) { check in
                Text(itemTitle(check)).tag(check.id)
            }
        }
        .pickerStyle(.inline)
        .labelsHidden()
    }

    private func itemTitle(_ check: KeywordRankingCrawlSummary) -> String {
        "\(DisplayText.moment(check.searchedAt)) · \(KeywordRankingRankText(check: check, isTracked: isTracked).short)"
    }
}

/// The checks of a keyword for a menu: the newest ones directly, the others by month.
struct KeywordRankingCheckList {
    struct Month: Identifiable {
        let id: Date
        let checks: [KeywordRankingCrawlSummary]

        var title: String { id.formatted(.dateTime.month(.wide).year()) }
    }

    static let recentCount = 14

    let recent: [KeywordRankingCrawlSummary]
    let months: [Month]

    /// - Parameter checks: The newest first.
    init(_ checks: [KeywordRankingCrawlSummary], calendar: Calendar = .current) {
        recent = Array(checks.prefix(Self.recentCount))
        months = Dictionary(grouping: checks.dropFirst(Self.recentCount)) { check in
            calendar.dateInterval(of: .month, for: check.searchedAt)?.start ?? check.searchedAt
        }
        .map { Month(id: $0, checks: $1) }
        .sorted { $0.id > $1.id }
    }
}
