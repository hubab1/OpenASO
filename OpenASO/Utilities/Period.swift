import Foundation

/// The periods that every page offers.
enum Period: CaseIterable, Identifiable, Sendable {
    case last7Days
    case last30Days
    case last90Days
    case last12Months
    case allTime

    var id: Self { self }

    var title: String {
        switch self {
        case .last7Days: "Last 7 Days"
        case .last30Days: "Last 30 Days"
        case .last90Days: "Last 90 Days"
        case .last12Months: "Last 12 Months"
        case .allTime: "All Time"
        }
    }

    /// For a control where all periods are next to each other, or one with little room.
    var shortTitle: String {
        switch self {
        case .last7Days: "7 Days"
        case .last30Days: "30 Days"
        case .last90Days: "90 Days"
        case .last12Months: "12 Months"
        case .allTime: "All Time"
        }
    }

    /// The beginning of the period that ends at `end`, nil for all time.
    func start(endingAt end: Date = .now, calendar: Calendar = .current) -> Date? {
        switch self {
        case .last7Days: calendar.date(byAdding: .day, value: -7, to: end)
        case .last30Days: calendar.date(byAdding: .day, value: -30, to: end)
        case .last90Days: calendar.date(byAdding: .day, value: -90, to: end)
        case .last12Months: calendar.date(byAdding: .year, value: -1, to: end)
        case .allTime: nil
        }
    }
}
