import Foundation

/// The purchases of one app in the compared countries, one line for each name.
///
/// App Store pages give no product IDs, only names and prices. The same name therefore counts as the same purchase in every
/// country. When a country has several prices for one name, the page doesn't say which is which: the line then shows them all.
struct AppPurchases: Equatable {
    enum Status: Equatable {
        case waiting
        case loading
        /// Loading has stopped before this country, until the person goes on.
        case notLoaded
        case listed([VisibleProductPrice])
        /// This country doesn't have the app.
        case notSold
        case failed(PriceProblem)
    }

    struct Country: Equatable {
        let code: String
        let status: Status
    }

    struct Line: Identifiable, Equatable {
        let id: String
        let name: String
        /// The prices by country code, lowest first. A country that doesn't list the purchase has none.
        fileprivate(set) var prices: [String: [String]] = [:]

        /// Whether the name stands for more than one purchase.
        var isShared: Bool { prices.values.contains { $0.count > 1 } }
    }

    /// What a line has below a country.
    enum Cell: Equatable {
        case prices([String])
        case notListed
        case notSold
        /// The page is still missing or couldn't be read.
        case unknown
    }

    struct Problem: Equatable {
        let reason: PriceProblem
        let countries: [String]
        let text: ErrorText
    }

    let countries: [Country]
    /// In the order of the first country. Names that only other countries have come after them.
    let lines: [Line]
    let problems: [Problem]

    init(_ countries: [Country]) {
        self.countries = countries
        lines = Self.lines(in: countries)
        problems = Self.problems(in: countries)
    }

    func cell(of line: Line, in country: Country) -> Cell {
        if let prices = line.prices[country.code] { return .prices(prices) }
        switch country.status {
        case .listed: return .notListed
        case .notSold: return .notSold
        case .waiting, .loading, .notLoaded, .failed: return .unknown
        }
    }

    /// Nil when every page is there or has failed.
    var progressText: String? {
        let statuses = countries.map(\.status)
        if statuses.contains(.loading) { return "Loading purchases…" }
        if statuses.contains(.waiting) { return "Waiting…" }
        let missing = countries.filter { $0.status == .notLoaded }.map(\.code)
        guard !missing.isEmpty else { return nil }
        return missing.count == countries.count
            ? "Not loaded yet"
            : "Not loaded yet in \(CountryNames.inSentence(missing))"
    }

    /// Whether the missing pages wait for the person.
    var isStopped: Bool {
        let statuses = countries.map(\.status)
        return statuses.contains(.notLoaded) && !statuses.contains(.loading) && !statuses.contains(.waiting)
    }

    /// Stands in place of the lines when there are none.
    var emptyText: String? {
        guard lines.isEmpty, progressText == nil || isStopped else { return nil }
        let withoutPurchases = countries.filter { $0.status == .listed([]) }.map(\.code)
        if withoutPurchases.count == countries.count {
            return "No purchases listed"
        }
        if !withoutPurchases.isEmpty {
            return "No purchases listed in \(CountryNames.inSentence(withoutPurchases))"
        }
        let withoutApp = countries.filter { $0.status == .notSold }.map(\.code)
        return withoutApp.isEmpty ? nil : "Not available in \(CountryNames.inSentence(withoutApp))"
    }

    private static func lines(in countries: [Country]) -> [Line] {
        var lines: [Line] = []
        for country in countries {
            guard case .listed(let purchases) = country.status else { continue }
            for purchase in purchases {
                let id = id(of: purchase.name)
                let index = lines.firstIndex { $0.id == id } ?? lines.endIndex
                if index == lines.endIndex { lines.append(Line(id: id, name: purchase.name)) }
                var prices = lines[index].prices[country.code] ?? []
                if !prices.contains(purchase.displayPrice) { prices.append(purchase.displayPrice) }
                lines[index].prices[country.code] = prices.sorted { amount(of: $0) < amount(of: $1) }
            }
        }
        return lines
    }

    private static func problems(in countries: [Country]) -> [Problem] {
        var codes: [PriceProblem: [String]] = [:]
        var reasons: [PriceProblem] = []
        for country in countries {
            guard case .failed(let reason) = country.status else { continue }
            if codes[reason] == nil { reasons.append(reason) }
            codes[reason, default: []].append(country.code)
        }
        return reasons.map { reason in
            let codes = codes[reason] ?? []
            let text = reason.text(missing: "purchases", in: codes.count == countries.count ? nil : codes)
            return Problem(reason: reason, countries: codes, text: text)
        }
    }

    /// Apple's lists have "Otter Pro (yearly)" next to "Otter Pro (Yearly)".
    private static func id(of name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    /// The number in a price such as "1.209,99 ₺" or "Rp 299ribu". Only good for sorting the prices of one country.
    static func amount(of price: String) -> Double {
        guard let start = price.firstIndex(where: \.isWholeNumber),
              let end = price.lastIndex(where: \.isWholeNumber) else {
            return 0
        }
        let number = price[start ... end]
        let digits = Double(number.compactMap(\.wholeNumberValue).map(String.init).joined()) ?? 0
        let unit = price[end...].lowercased()
        // Indonesian prices count in thousands ("ribu") and millions ("juta").
        let factor: Double = unit.contains("juta") ? 1_000_000 : unit.contains("ribu") ? 1_000 : 1

        guard let separator = number.lastIndex(where: { !$0.isWholeNumber }) else { return digits * factor }
        let decimals = number.distance(from: separator, to: number.endIndex) - 1
        // Three digits after the last separator are thousands: "860.000đ".
        return decimals < 3 || factor > 1 ? digits / pow(10, Double(decimals)) * factor : digits
    }
}
