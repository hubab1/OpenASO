import Foundation

/// The keywords in a CSV or text file, whatever program saved it.
enum KeywordFile: Equatable, Sendable {
    /// Every row has the code of its country.
    case keywords([TrackedKeywordCSVRow], skipped: [SkippedRow])
    /// The file names no countries. Ask for them before the import.
    case keywordsWithoutCountry([TrackedKeywordCSVRow], skipped: [SkippedRow])

    /// A row that can't be imported.
    struct SkippedRow: Equatable, Sendable {
        enum Reason: Equatable, Sendable {
            case noKeyword
            case noCountry
            case unknownCountry(String)
            case unknownDevice(String)
            case invalidAppID(String)
        }

        /// The number that a spreadsheet shows next to the row.
        let number: Int
        let reason: Reason

        var text: String {
            switch reason {
            case .noKeyword: "Row \(number): no keyword"
            case .noCountry: "Row \(number): no country"
            case .unknownCountry(let country): "Row \(number): unknown country “\(country.shortenedForMessage)”"
            case .unknownDevice(let device): "Row \(number): unknown device “\(device.shortenedForMessage)”"
            case .invalidAppID(let appID): "Row \(number): “\(appID.shortenedForMessage)” isn't an App Store ID"
            }
        }
    }

    var skippedRows: [SkippedRow] {
        switch self {
        case .keywords(_, let skipped), .keywordsWithoutCountry(_, let skipped): skipped
        }
    }

    var needsCountries: Bool {
        if case .keywordsWithoutCountry = self { true } else { false }
    }

    /// The rows with a keyword, before countries are chosen.
    var keywords: [TrackedKeywordCSVRow] {
        switch self {
        case .keywords(let rows, _), .keywordsWithoutCountry(let rows, _): rows
        }
    }

    func rowCount(inCountries count: Int) -> Int {
        keywords.count * (needsCountries ? count : 1)
    }

    /// The rows to import. Only a file without countries needs the codes.
    func rows(in countries: [String]) -> [TrackedKeywordCSVRow] {
        switch self {
        case .keywords(let rows, _):
            rows
        case .keywordsWithoutCountry(let rows, _):
            countries.flatMap { country in
                rows.map { row in
                    var row = row
                    row.storeDomain = country
                    return row
                }
            }
        }
    }
}

// MARK: - Reading

extension KeywordFile {
    init(_ data: Data) throws {
        try self.init(text: TextFile.text(from: data))
    }

    init(text: String) throws {
        // Many programs mark the start of a file with this character.
        var text = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        let delimiter = Self.takeSeparatorLine(from: &text) ?? Self.delimiter(in: text)
        let rows = Self.filledRows(in: text, delimiter: delimiter)
        guard let first = rows.first else { throw CSVError.noKeywords }

        let headerIndex = Self.headerIndex(in: rows)
        let names = rows[headerIndex ?? 0].cells
        let hasOneColumn = names.count { !$0.isEmpty } == 1
        if hasOneColumn || (headerIndex == nil && rows.count == 1) {
            self = try Self.list(headerIndex == nil ? rows[...] : rows.dropFirst())
        } else if let headerIndex {
            self = try Self.table(rows.dropFirst(headerIndex + 1), columns: Columns(names: names))
        } else {
            throw CSVError.missingColumns(found: first.cells)
        }
    }

    /// One keyword per line, or all of them in one line.
    private static func list(_ rows: ArraySlice<Row>) throws -> KeywordFile {
        let keywords = rows.flatMap(\.cells).filter { !$0.isEmpty }
        guard !keywords.isEmpty else { throw CSVError.noKeywords }
        return .keywordsWithoutCountry(keywords.map { TrackedKeywordCSVRow(keyword: CSVTable.withoutProtection($0)) }, skipped: [])
    }

    private static func table(_ rows: ArraySlice<Row>, columns: Columns) throws -> KeywordFile {
        let rows = rows.map { (number: $0.number, keyword: columns.keyword(in: $0.cells)) }
        guard rows.contains(where: { !$0.keyword.keyword.isEmpty }) else { throw CSVError.noKeywords }
        let namesCountries = rows.contains { !$0.keyword.storeDomain.isEmpty }

        var keywords: [TrackedKeywordCSVRow] = []
        var skipped: [SkippedRow] = []
        for (number, var keyword) in rows {
            if let reason = check(&keyword, namesCountries: namesCountries) {
                skipped.append(SkippedRow(number: number, reason: reason))
            } else {
                keywords.append(keyword)
            }
        }
        return namesCountries
            ? .keywords(keywords, skipped: skipped)
            : .keywordsWithoutCountry(keywords, skipped: skipped)
    }

    /// Writes the country, the device and the app the way the App Store does, or says why
    /// the row can't be imported.
    private static func check(_ keyword: inout TrackedKeywordCSVRow, namesCountries: Bool) -> SkippedRow.Reason? {
        guard !keyword.keyword.isEmpty else { return .noKeyword }

        if namesCountries {
            let country = keyword.storeDomain
            guard !country.isEmpty else { return .noCountry }
            guard let code = CountryNames.code(for: country) else { return .unknownCountry(country) }
            keyword.storeDomain = code
        }
        if !keyword.platform.isEmpty {
            guard let device = devices[keyword.platform.lowercased()] else { return .unknownDevice(keyword.platform) }
            keyword.platform = device?.rawValue ?? ""
        }
        if !keyword.appID.isEmpty {
            guard let appID = appStoreID(in: keyword.appID) else {
                return .invalidAppID(keyword.appID)
            }
            keyword.appID = String(appID)
        }
        return nil
    }

    /// In a column for IDs, every number is an ID. Links work, too.
    private static func appStoreID(in text: String) -> Int64? {
        if let id = Int64(text) { return id > 0 ? id : nil }
        return if case .app(let id, _) = AppSearchInput(text) { id } else { nil }
    }

    /// Other programs write the system, or only that it is Apple's store.
    private static let devices: [String: AppPlatform?] = [
        "iphone": .iphone, "ios": .iphone, "ipad": .ipad, "ipados": .ipad,
        "mac": .mac, "macos": .mac, "desktop": .mac, "app store": nil, "apple": nil
    ]
}

// MARK: - Rows and columns

private extension KeywordFile {
    struct Row {
        let number: Int
        let cells: [String]
    }

    /// Where the values of a keyword are. When a file has a column twice, the
    /// first one with a value counts.
    struct Columns {
        private let columns: [(field: TrackedKeywordCSVFormat.Field, indexes: [Int])]

        init(names: [String]) {
            let names = names.map { $0.lowercased() }
            columns = TrackedKeywordCSVFormat.columns.map { column in
                (column.field, column.names.flatMap { name in
                    names.indices.filter { names[$0] == name.lowercased() }
                })
            }
        }

        func contains(_ field: TrackedKeywordCSVFormat.Field) -> Bool {
            columns.contains { $0.field == field && !$0.indexes.isEmpty }
        }

        func keyword(in cells: [String]) -> TrackedKeywordCSVRow {
            var row = TrackedKeywordCSVRow()
            for (field, indexes) in columns {
                if let index = indexes.first(where: { $0 < cells.count && !cells[$0].isEmpty }) {
                    row[keyPath: field] = CSVTable.withoutProtection(cells[index])
                }
            }
            return row
        }
    }

    /// The rows with text. The others count as well, so the numbers stay right.
    static func filledRows(in text: String, delimiter: Character) -> [Row] {
        CSVTable.parse(text, delimiter: delimiter).enumerated().compactMap { index, cells in
            let cells = cells.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            return cells.allSatisfy(\.isEmpty) ? nil : Row(number: index + 1, cells: cells)
        }
    }

    /// The first row, unless a program wrote a title above the names of the columns.
    static func headerIndex(in rows: [Row]) -> Int? {
        rows.prefix(10).indices.first { index in
            let columns = Columns(names: rows[index].cells)
            return columns.contains(\.keyword) && (index == 0 || columns.contains(\.storeDomain))
        }
    }

    /// Excel can write the separator into a line of its own, such as "sep=;".
    static func takeSeparatorLine(from text: inout String) -> Character? {
        guard let line = text.prefixMatch(of: #/"?sep=(.)"?\R/#.ignoresCase()) else { return nil }
        let delimiter = line.1.first
        text.removeSubrange(line.range)
        return delimiter
    }

    /// The separator that makes a column "Keyword", or the most frequent one in
    /// the first line.
    static func delimiter(in text: String) -> Character {
        let start = String(text.prefix(5_000))
        let delimiters: [Character] = [",", ";", "\t"]
        if let delimiter = delimiters.first(where: { headerIndex(in: filledRows(in: start, delimiter: $0)) != nil }) {
            return delimiter
        }

        let line = start.split(whereSeparator: \.isNewline).first { !$0.allSatisfy(\.isWhitespace) } ?? ""
        var isQuoted = false
        let counts = line.reduce(into: [Character: Int]()) { counts, character in
            if character == "\"" {
                isQuoted.toggle()
            } else if !isQuoted {
                counts[character, default: 0] += 1
            }
        }
        return delimiters.max { counts[$0, default: 0] < counts[$1, default: 0] } ?? ","
    }
}

extension String {
    /// The start of a long text, so a message stays readable.
    var shortenedForMessage: String {
        count > 40 ? prefix(40) + "…" : self
    }
}
