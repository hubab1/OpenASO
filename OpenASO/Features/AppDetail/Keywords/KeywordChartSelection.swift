import Foundation

/// The keywords in the ranking chart. Each one has a place, which decides its
/// colour. It keeps the place when others are added or taken out, and whatever
/// the filters and the order of the table are.
struct KeywordChartSelection: Equatable {
    private static let freePlace = ExactText("")

    /// Keyword IDs in the order of their places. An empty text is a free place.
    private(set) var places: [ExactText]

    init(places: [String] = []) {
        self.places = places.map(ExactText.init)
    }

    /// The place of every keyword in the chart.
    var placesByKeyword: [ExactText: Int] {
        let keywords = zip(places, places.indices).filter { id, _ in id != Self.freePlace }
        return Dictionary(keywords) { first, _ in first }
    }

    var isEmpty: Bool { placesByKeyword.isEmpty }

    /// The place of a keyword, nil when it is not in the chart.
    func place(of keywordID: String) -> Int? {
        keywordID.isEmpty ? nil : places.firstIndex(of: ExactText(keywordID))
    }

    /// Puts a keyword into the first free place.
    mutating func insert(_ keywordID: String) {
        guard !keywordID.isEmpty, place(of: keywordID) == nil else { return }
        if let place = places.firstIndex(of: Self.freePlace) {
            places[place] = ExactText(keywordID)
        } else {
            places.append(ExactText(keywordID))
        }
    }

    mutating func remove(_ keywordID: String) {
        guard let place = place(of: keywordID) else { return }
        places[place] = Self.freePlace
        while places.last == Self.freePlace { places.removeLast() }
    }
}

extension KeywordChartSelection {
    private static let initialCount = 5

    /// What the chart shows before anyone chose keywords: the five that moved
    /// most, because the ones that stay where they are need no attention.
    /// - Parameters:
    ///   - rows: All keywords of the country, best rank first. A filter must not
    ///     change them, otherwise the lines get other colours.
    ///   - visibleRows: The keywords in the table. They only count when a filter
    ///     hides everything that the chart would show.
    init(initialFor rows: [KeywordWorkspaceRow], visible visibleRows: [KeywordWorkspaceRow]? = nil) {
        self.init(places: Self.mostMoved(in: rows))
        if let visibleRows, !visibleRows.contains(where: { place(of: $0.id) != nil }) {
            self = Self(places: Self.mostMoved(in: visibleRows))
        }
    }

    /// The IDs in the order of `rows`, so that the first colours belong to the
    /// best ranks. Equal moves go by rank, popularity and then the order of `rows`.
    private static func mostMoved(in rows: [KeywordWorkspaceRow]) -> [String] {
        let candidates = rows.indices.filter { !rows[$0].trendPoints.isEmpty }.map { index in
            let row = rows[index]
            // A keyword that dropped out or came in moved further than any number
            // tells. One with a single check comes after those that stayed.
            let distance = row.movement.map { abs($0.sortValue) } ?? -1
            return (distance: distance, rank: row.positionSortValue, popularity: row.popularitySortValue, index: index)
        }
        // Files could bring any number, so that not every popularity has a negative one.
        let sorted = candidates.sorted {
            ($1.distance, $0.rank, $1.popularity, $0.index) < ($0.distance, $1.rank, $0.popularity, $1.index)
        }
        return sorted.prefix(initialCount).map(\.index).sorted().map { rows[$0].id }
    }
}
