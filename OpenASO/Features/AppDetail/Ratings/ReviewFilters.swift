import Foundation

/// What limits the list of reviews besides the country and the search.
struct ReviewFilterState: Equatable {
    var period = Period.allTime
    var rating = ReviewRatingFilter.all
}

enum ReviewRatingFilter: CaseIterable, Identifiable, Sendable {
    case all
    case five
    case four
    case three
    case two
    case one

    var id: Self { self }

    var title: String {
        switch self {
        case .all:
            return "All Stars"
        case .five:
            return "5 Stars"
        case .four:
            return "4 Stars"
        case .three:
            return "3 Stars"
        case .two:
            return "2 Stars"
        case .one:
            return "1 Star"
        }
    }

    var rating: Int? {
        switch self {
        case .all:
            return nil
        case .five:
            return 5
        case .four:
            return 4
        case .three:
            return 3
        case .two:
            return 2
        case .one:
            return 1
        }
    }
}
