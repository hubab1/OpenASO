import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct CSVDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText] }

    var text: String

    init(text: String) {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            text = ""
            return
        }

        text = String(decoding: data, as: UTF8.self)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

enum CSVTable {
    static func encode(headers: [String], rows: [[String]]) -> String {
        ([headers] + rows)
            .map { row in row.map(escape).joined(separator: ",") }
            .joined(separator: "\n") + "\n"
    }

    static func parse(_ csv: String, delimiter: Character = ",") -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var isInsideQuotedField = false
        var index = csv.startIndex

        func finishRow() {
            row.append(field)
            rows.append(row)
            row = []
            field = ""
        }

        while index < csv.endIndex {
            let character = csv[index]
            let nextIndex = csv.index(after: index)

            if isInsideQuotedField {
                if character == "\"" {
                    if nextIndex < csv.endIndex, csv[nextIndex] == "\"" {
                        field.append("\"")
                        index = csv.index(after: nextIndex)
                        continue
                    }
                    isInsideQuotedField = false
                } else {
                    field.append(character)
                }
            } else {
                switch character {
                case "\"" where field.isEmpty:
                    isInsideQuotedField = true
                case "\"":
                    field.append(character)
                case delimiter:
                    row.append(field)
                    field = ""
                case "\r\n":
                    finishRow()
                case "\n":
                    finishRow()
                case "\r":
                    finishRow()
                    if nextIndex < csv.endIndex, csv[nextIndex] == "\n" {
                        index = nextIndex
                    }
                default:
                    field.append(character)
                }
            }

            index = nextIndex
        }

        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }

        return rows
    }

    static func string(from date: Date?) -> String {
        guard let date else { return "" }
        return dateFormatter.string(from: date)
    }

    static func string(from date: Date) -> String {
        dateFormatter.string(from: date)
    }

    static func date(from string: String) -> Date? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return dateFormatter.date(from: trimmed) ?? ISO8601DateFormatter().date(from: trimmed)
    }

    private static func escape(_ field: String) -> String {
        guard field.contains(",") || field.contains("\"") || field.contains("\n") || field.contains("\r") else {
            return field
        }

        return "\"\(field.replacingOccurrences(of: "\"", with: "\"\""))\""
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        return formatter
    }()
}

enum CSVError: LocalizedError, Equatable {
    case missingColumns(found: [String])
    case noKeywords
    case noCountries

    var errorDescription: String? {
        switch self {
        case .missingColumns(let names):
            "This file has the columns \(Self.list(of: names)). OpenASO needs the columns Keyword and Country."
        case .noKeywords:
            "This file has no keywords."
        case .noCountries:
            "This file names no countries. Add a column Country, or paste the keywords into Add Keywords."
        }
    }

    private static func list(of names: [String]) -> String {
        let names = names.filter { !$0.isEmpty }
        var list = names.prefix(8).map(\.shortenedForMessage)
        if names.count > list.count { list.append("\(names.count - list.count) more") }
        return list.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
    }
}

struct TrackedKeywordCSVRow: Equatable {
    var appName = ""
    var appID = ""
    var platform = ""
    var keyword = ""
    var storeDomain = ""
    var store = ""
    var note = ""
    var lastUpdate = ""
    var ranking = ""
    var change = ""
    var popularity = ""
    var difficulty = ""
    var appsInRanking = ""
    var tags = ""
}

enum TrackedKeywordCSVFormat {
    typealias Field = WritableKeyPath<TrackedKeywordCSVRow, String> & Sendable

    /// Files are written with the first name of a column and read with all of them.
    static let columns: [(field: Field, names: [String])] = [
        (\.appName, ["App Name"]),
        (\.appID, ["App Id", "AppID"]),
        (\.platform, ["Platform", "Device"]),
        (\.keyword, ["Keyword", "Keywords"]),
        (\.storeDomain, ["Store Domain", "Country", "Country Code", "Country or Region", "Storefront"]),
        (\.store, ["Store"]),
        (\.note, ["Note", "Notes"]),
        (\.lastUpdate, ["Last Update"]),
        (\.ranking, ["Ranking"]),
        (\.change, ["Change"]),
        (\.popularity, ["Popularity"]),
        (\.difficulty, ["Difficulty"]),
        (\.appsInRanking, ["Apps in Ranking"]),
        (\.tags, ["Tags"])
    ]

    static func encode(rows: [TrackedKeywordCSVRow]) -> String {
        CSVTable.encode(
            headers: columns.map { $0.names[0] },
            rows: rows.map { row in columns.map { row[keyPath: $0.field] } }
        )
    }

    /// For an import that doesn't show which rows it skips: they come back
    /// empty, so it counts them as invalid.
    static func decode(_ csv: String) throws -> [TrackedKeywordCSVRow] {
        guard case .keywords(let rows, let skipped) = try KeywordFile(text: csv) else { throw CSVError.noCountries }
        return rows + skipped.map { _ in TrackedKeywordCSVRow() }
    }

    static func debugImportSummary(
        csv: String,
        fileName: String,
        filePath: String,
        byteCount: Int,
        didAccessSecurityScopedResource: Bool
    ) -> String {
        let table = CSVTable.parse(csv)
        let headers = table.first ?? []
        let dataRows = table.dropFirst()
        let firstDataRow = dataRows.first ?? []
        let decodedRowDescription: String
        do {
            decodedRowDescription = "\(try decode(csv).count)"
        } catch {
            decodedRowDescription = "error=\(error.localizedDescription)"
        }

        return [
            "[CSVImportDebug] file=\(fileName) path=\(filePath) bytes=\(byteCount) characters=\(csv.count) securityScoped=\(didAccessSecurityScopedResource)",
            "[CSVImportDebug] parsedRows=\(table.count) dataRows=\(dataRows.count) headerCount=\(headers.count) headers=\(debugJoinedFields(headers))",
            "[CSVImportDebug] firstDataRowCount=\(firstDataRow.count) firstDataRow=\(debugJoinedFields(firstDataRow))",
            "[CSVImportDebug] decodedKeywordRows=\(decodedRowDescription)"
        ].joined(separator: "\n")
    }

    static func string(from date: Date?) -> String {
        CSVTable.string(from: date)
    }

    static func date(from string: String) -> Date? {
        CSVTable.date(from: string)
    }

    private static func debugJoinedFields(_ fields: [String]) -> String {
        guard !fields.isEmpty else {
            return "<none>"
        }

        return fields
            .prefix(16)
            .map(debugField)
            .joined(separator: " | ")
    }

    private static func debugField(_ field: String) -> String {
        let escaped = field
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\n", with: "\\n")
        if escaped.count <= 80 {
            return escaped
        }
        return "\(escaped.prefix(80))..."
    }
}

struct RatingsCSVRow {
    var appName: String
    var appID: String
    var storefront: String
    var store: String
    var ratingCount: String
    var ratingCountChange: String
    var averageRating: String
    var averageRatingChange: String
    var oneStarRatingCount: String = ""
    var oneStarRatingCountChange: String = ""
    var twoStarRatingCount: String = ""
    var twoStarRatingCountChange: String = ""
    var threeStarRatingCount: String = ""
    var threeStarRatingCountChange: String = ""
    var fourStarRatingCount: String = ""
    var fourStarRatingCountChange: String = ""
    var fiveStarRatingCount: String = ""
    var fiveStarRatingCountChange: String = ""
    var ratingDate: String
    var observedAt: String
    var source: String
}

enum RatingsCSVFormat {
    private static let headers = [
        "App Name",
        "App Id",
        "Storefront",
        "Store",
        "Rating Count",
        "Rating Count Change",
        "Average Rating",
        "Average Rating Change",
        "1 Star Rating Count",
        "1 Star Rating Count Change",
        "2 Star Rating Count",
        "2 Star Rating Count Change",
        "3 Star Rating Count",
        "3 Star Rating Count Change",
        "4 Star Rating Count",
        "4 Star Rating Count Change",
        "5 Star Rating Count",
        "5 Star Rating Count Change",
        "Rating Date",
        "Observed At",
        "Source"
    ]

    static func encode(rows: [RatingsCSVRow]) -> String {
        CSVTable.encode(headers: headers, rows: rows.map(fields))
    }

    static func string(from date: Date) -> String {
        CSVTable.string(from: date)
    }

    private static func fields(for row: RatingsCSVRow) -> [String] {
        [
            row.appName,
            row.appID,
            row.storefront,
            row.store,
            row.ratingCount,
            row.ratingCountChange,
            row.averageRating,
            row.averageRatingChange,
            row.oneStarRatingCount,
            row.oneStarRatingCountChange,
            row.twoStarRatingCount,
            row.twoStarRatingCountChange,
            row.threeStarRatingCount,
            row.threeStarRatingCountChange,
            row.fourStarRatingCount,
            row.fourStarRatingCountChange,
            row.fiveStarRatingCount,
            row.fiveStarRatingCountChange,
            row.ratingDate,
            row.observedAt,
            row.source
        ]
    }
}

struct KeywordRankingHistoryCSVRow {
    var appName: String
    var appID: String
    var platform: String
    var keyword: String
    var storeDomain: String
    var store: String
    var observedAt: String
    var ranking: String
    var change: String
    var periodChange: String
    var popularity: String
    var difficulty: String
    var appsInRanking: String
    var source: String
    var error: String
}

enum KeywordRankingHistoryCSVFormat {
    private static let headers = [
        "App Name",
        "App Id",
        "Platform",
        "Keyword",
        "Store Domain",
        "Store",
        "Observed At",
        "Ranking",
        "Change",
        "Period Change",
        "Popularity",
        "Difficulty",
        "Apps in Ranking",
        "Source",
        "Error"
    ]

    static func encode(rows: [KeywordRankingHistoryCSVRow]) -> String {
        CSVTable.encode(headers: headers, rows: rows.map(fields))
    }

    static func string(from date: Date) -> String {
        CSVTable.string(from: date)
    }

    private static func fields(for row: KeywordRankingHistoryCSVRow) -> [String] {
        [
            row.appName,
            row.appID,
            row.platform,
            row.keyword,
            row.storeDomain,
            row.store,
            row.observedAt,
            row.ranking,
            row.change,
            row.periodChange,
            row.popularity,
            row.difficulty,
            row.appsInRanking,
            row.source,
            row.error
        ]
    }
}
