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
    /// What the chart shows before anyone chose keywords: the ten best ranked
    /// ones. Equal ranks go by popularity and then keep the order of `rows`,
    /// which is alphabetical.
    init(initialFor rows: [KeywordWorkspaceRow]) {
        let candidates = rows.indices.filter { !rows[$0].trendPoints.isEmpty }.map { index in
            (rank: rows[index].positionSortValue, popularity: rows[index].popularitySortValue, index: index)
        }
        let best = candidates.sorted { ($0.rank, $1.popularity, $0.index) < ($1.rank, $0.popularity, $1.index) }
        self.init(places: best.prefix(10).map { rows[$0.index].id })
    }
}
