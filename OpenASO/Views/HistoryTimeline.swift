import Foundation

/// The dates of a chart: whole days, from the first check until today.
///
/// The first day is at position 0, the next one at position 1. A check is at
/// the position of its day. More checks on the same day follow between this
/// position and the next one.
struct HistoryTimeline: Equatable {
    struct Column: Equatable {
        /// The time of the first check in this column.
        let date: Date
        let position: Double
        /// The day has more columns, so only the time tells them apart.
        let sharesDay: Bool
    }

    struct Tick: Equatable {
        let position: Double
        let label: String
    }

    let columns: [Column]
    /// The beginning of each day.
    private let days: [Date]
    private let calendar: Calendar
    private let today: Date

    /// - Parameters:
    ///   - checks: The times of the checks of each keyword, oldest first.
    /// - Returns: The timeline, and for each keyword the columns of its checks.
    static func arranging(
        _ checks: [[Date]], now: Date = .now, calendar: Calendar = .current
    ) -> (timeline: HistoryTimeline, columns: [[Int]]) {
        let first = checks.compactMap(\.first).min() ?? now
        let last = max(checks.compactMap(\.last).max() ?? now, now)
        let days = days(from: first, through: last, calendar: calendar)
        let (columns, columnsOfChecks) = columns(for: checks, on: days)
        let timeline = HistoryTimeline(
            columns: columns, days: days, calendar: calendar, today: calendar.startOfDay(for: now)
        )
        return (timeline, columnsOfChecks)
    }

    private static func days(from first: Date, through last: Date, calendar: Calendar) -> [Date] {
        var days = [calendar.startOfDay(for: first)]
        while let day = days.last, let next = calendar.date(byAdding: .day, value: 1, to: day), next <= last {
            days.append(next)
        }
        return days
    }

    /// Keywords are checked one after the other, so the checks of one refresh
    /// share a column. The next column of a day begins when a keyword is
    /// checked again.
    private static func columns(for checks: [[Date]], on days: [Date]) -> (columns: [Column], ofChecks: [[Int]]) {
        var columns: [Column] = []
        var columnsOfChecks = checks.map { _ in [Int]() }
        var nextChecks = checks.map { _ in 0 }

        for position in days.indices {
            let end = position + 1 < days.count ? days[position + 1] : .distantFuture
            var checksOfDay: [(date: Date, keyword: Int)] = []
            for keyword in checks.indices {
                while nextChecks[keyword] < checks[keyword].count, checks[keyword][nextChecks[keyword]] < end {
                    checksOfDay.append((checks[keyword][nextChecks[keyword]], keyword))
                    nextChecks[keyword] += 1
                }
            }
            checksOfDay.sort { $0.date < $1.date }

            var refreshes: [(date: Date, keywords: Set<Int>)] = []
            for check in checksOfDay {
                if refreshes.last?.keywords.contains(check.keyword) != false {
                    refreshes.append((check.date, []))
                }
                refreshes[refreshes.count - 1].keywords.insert(check.keyword)
                columnsOfChecks[check.keyword].append(columns.count + refreshes.count - 1)
            }
            columns += refreshes.enumerated().map { index, refresh in
                Column(
                    date: refresh.date,
                    position: Double(position) + Double(index) / Double(refreshes.count),
                    sharesDay: refreshes.count > 1
                )
            }
        }
        return (columns, columnsOfChecks)
    }

    /// The position at the end of the chart.
    var end: Double {
        max(Double(days.count - 1), columns.last?.position ?? 0)
    }

    /// The day of a column, counted from the first one.
    func day(ofColumn column: Int) -> Int {
        Int(columns[column].position)
    }

    // MARK: - Labels

    /// Labels for whole days, for the beginnings of months or for years. The last one stands for today.
    /// - Parameter distance: How many days there are between two labels at least.
    func ticks(atLeastDaysApart distance: Double) -> [Tick] {
        let last = days.count - 1
        if last == 0, columns.count > 1 {
            // Only the times tell the checks of a single day apart.
            return [0, columns.count - 1].map { Tick(position: columns[$0].position, label: title(ofColumn: $0)) }
        }
        let today = Tick(position: Double(last), label: dayText(for: days[last]))
        if let step = [1, 2, 3, 5, 7, 10, 14].first(where: { Double($0) >= distance }) {
            return stride(from: last - step, through: 0, by: -step).reversed().map { day in
                Tick(position: Double(day), label: days[day].formatted(style.day().month(.abbreviated)))
            } + [today]
        }

        let step = [1, 2, 3, 6, 12, 24, 60].first { Double($0) * 30 >= distance } ?? 120
        var ticks: [Tick] = []
        var shownYear = calendar.component(.year, from: days[last])
        var month = calendar.dateInterval(of: .month, for: days[0])?.start
        while let date = month, date < days[last] {
            month = calendar.date(byAdding: .month, value: 1, to: date)
            let parts = calendar.dateComponents([.year, .month], from: date)
            guard
                let year = parts.year, let number = parts.month, (year * 12 + number - 1).isMultiple(of: step),
                let day = calendar.dateComponents([.day], from: days[0], to: date).day,
                day >= 0, Double(last - day) >= distance
            else { continue }
            let label = if step >= 12 {
                date.formatted(style.year())
            } else if year == shownYear {
                date.formatted(style.month(.abbreviated))
            } else {
                date.formatted(style.month(.abbreviated).year())
            }
            shownYear = year
            ticks.append(Tick(position: Double(day), label: label))
        }
        return ticks + [today]
    }

    /// "18 Dec", "Today", or "Today, 09:12" when only the time tells the columns apart.
    func title(ofColumn index: Int) -> String {
        let column = columns[index]
        let day = dayText(for: column.date)
        return column.sharesDay ? "\(day), \(column.date.formatted(style.hour().minute()))" : day
    }

    /// "18 Dec", with the year when it is not this one, or "Today".
    /// - Parameter todayText: "today" for the middle of a sentence.
    func dayText(for date: Date, today todayText: String = "Today") -> String {
        if calendar.isDate(date, inSameDayAs: today) { return todayText }
        let day = style.day().month(.abbreviated)
        return date.formatted(calendar.isDate(date, equalTo: today, toGranularity: .year) ? day : day.year())
    }

    private var style: Date.FormatStyle {
        Date.FormatStyle(locale: calendar.locale ?? .autoupdatingCurrent, calendar: calendar, timeZone: calendar.timeZone)
    }
}

extension HistoryTimeline {
    /// The timeline between the edges of a chart.
    struct Layout: Equatable {
        struct DateLabel: Equatable {
            let x: CGFloat
            let text: String
        }

        /// The x of each column.
        let columns: [CGFloat]
        let labels: [DateLabel]
        /// False when dots at the checks would melt into a thick line.
        let hasRoomForDots: Bool

        func column(nearestTo x: CGFloat) -> Int? {
            columns.indices.min { abs(columns[$0] - x) < abs(columns[$1] - x) }
        }
    }

    /// The first day is at the left edge and the last check or today at the
    /// right one. A single moment is in the middle.
    func layout(between edges: ClosedRange<CGFloat>) -> Layout {
        let width = edges.upperBound - edges.lowerBound
        func x(_ position: Double) -> CGFloat {
            end > 0 ? edges.lowerBound + width * position / end : (edges.lowerBound + edges.upperBound) / 2
        }
        // Eight labels at most, each with enough room for "18 Dec" and some air.
        let distance = max(end / 8, end * 64 / max(width, 1))
        return Layout(
            columns: columns.map { x($0.position) },
            labels: columns.isEmpty ? [] : ticks(atLeastDaysApart: distance).map { .init(x: x($0.position), text: $0.label) },
            hasRoomForDots: width / CGFloat(max(columns.count - 1, 1)) >= 8
        )
    }
}
