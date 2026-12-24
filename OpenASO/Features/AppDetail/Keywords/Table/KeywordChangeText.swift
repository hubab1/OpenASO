import Foundation

/// What the column "Change" says about a keyword in the chosen period.
struct KeywordChangeText: Equatable {
    enum Direction {
        case up
        case down
    }

    /// "+3", "−1", "±0", "New" or "Dropped out, was #22".
    let text: String
    /// Decides the colour. Nil when the app neither won nor lost places.
    let direction: Direction?
    /// The ranks behind the change, or why there is none.
    let help: String
    /// For VoiceOver.
    let spokenText: String

    /// - Parameter row: With the checks of the period.
    init(_ row: KeywordWorkspaceRow, period: Period) {
        guard let movement = row.movement else {
            text = DisplayText.missing
            direction = nil
            spokenText = Self.reasonForNoChange(row, period: period)
            help = spokenText + "."
            return
        }

        let rank = row.currentRank ?? 0
        let ranks: String
        switch movement {
        case .up(let places?):
            text = "+\(places)"
            ranks = "#\(rank + places) to #\(rank)"
            spokenText = "Up \(places) \(period.phrase)"
        case .down(let places?):
            // A real minus sign, as wide as the plus.
            text = "−\(places)"
            ranks = "#\(rank - places) to #\(rank)"
            spokenText = "Down \(places) \(period.phrase)"
        case .up(nil):
            text = "Up"
            ranks = "up to #\(rank). \(Self.unknownPlaces)"
            spokenText = "Up \(period.phrase)"
        case .down(nil):
            text = "Down"
            ranks = "down to #\(rank). \(Self.unknownPlaces)"
            spokenText = "Down \(period.phrase)"
        case .same:
            text = "±0"
            ranks = "still #\(rank)"
            spokenText = "Same rank \(period.phrase)"
        case .new:
            text = "New"
            ranks = "not ranked before, now #\(rank)"
            spokenText = "New \(period.phrase)"
        case .droppedOut(let lastRank):
            text = "Dropped out, was #\(lastRank)"
            ranks = "was #\(lastRank), now not ranked"
            spokenText = "Dropped out \(period.phrase), was rank \(lastRank)"
        }
        help = "\(period.heading): \(ranks)"
        direction = switch movement {
        case .up, .new: .up
        case .down, .droppedOut: .down
        case .same: nil
        }
    }

    private static let unknownPlaces = """
        The places can't be counted, because some ranks are from the App Store's page and others from Apple's search service.
        """

    private static func reasonForNoChange(_ row: KeywordWorkspaceRow, period: Period) -> String {
        guard row.latestSnapshot != nil else { return "Not checked yet" }
        switch row.trendSnapshots.count {
        case 0: return "No check \(period.phrase)"
        case 1: return "Only one check \(period == .allTime ? "so far" : period.phrase)"
        default: break
        }
        guard !row.trendPoints.isEmpty else { return "Not ranked \(period.phrase)" }
        return "The ranks can't be compared. Some are from the App Store's page, others from Apple's search service"
    }
}

private extension Period {
    /// "in the last 7 days"
    var phrase: String {
        self == .allTime ? "since the first check" : "in the \(title.lowercased())"
    }

    /// "Last 7 days"
    var heading: String {
        self == .allTime ? "Since the first check" : title.prefix(1) + title.dropFirst().lowercased()
    }
}
