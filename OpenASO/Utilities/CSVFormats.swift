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
        // Without this mark, Excel takes the file for an old encoding and breaks accents and other scripts.
        FileWrapper(regularFileWithContents: Data("\u{FEFF}\(text)".utf8))
    }
}

enum CSVTable {
    static func encode(headers: [String], rows: some Sequence<[String]>) -> String {
        var csv = ""
        func append(_ row: [String]) {
            for (index, cell) in row.enumerated() {
                if index > 0 { csv += "," }
                csv += escape(cell)
            }
            csv += "\n"
        }
        append(headers)
        for row in rows { append(row) }
        return csv
    }

    /// Works on bytes, because a file can have millions of characters.
    /// - Parameter delimiter: An ASCII character.
    static func parse(_ csv: String, delimiter: Character = ",") -> [[String]] {
        let quote = UInt8(ascii: "\""), newline = UInt8(ascii: "\n"), carriageReturn = UInt8(ascii: "\r")
        let delimiter = delimiter.asciiValue ?? UInt8(ascii: ",")
        let bytes = Array(csv.utf8)
        var rows: [[String]] = []
        var row: [String] = []
        var cell: [UInt8] = []
        var isInsideQuotes = false
        var index = 0

        func finishCell() {
            row.append(String(decoding: cell, as: UTF8.self))
            cell.removeAll(keepingCapacity: true)
        }
        func finishRow() {
            finishCell()
            rows.append(row)
            row.removeAll(keepingCapacity: true)
        }

        while index < bytes.count {
            let byte = bytes[index]
            let next = index + 1 < bytes.count ? bytes[index + 1] : nil
            index += 1

            if isInsideQuotes {
                if byte != quote {
                    cell.append(byte)
                } else if next == quote {
                    cell.append(quote)
                    index += 1
                } else {
                    isInsideQuotes = false
                }
                continue
            }
            switch byte {
            case quote where cell.isEmpty:
                isInsideQuotes = true
            case delimiter:
                finishCell()
            case newline:
                finishRow()
            case carriageReturn:
                finishRow()
                if next == newline { index += 1 }
            default:
                cell.append(byte)
            }
        }
        if !cell.isEmpty || !row.isEmpty { finishRow() }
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

    var errorDescription: String? {
        switch self {
        case .missingColumns(let names):
            "This file has the columns \(Self.list(of: names)). OpenASO needs a column Keyword."
        case .noKeywords:
            "This file has no keywords."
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
    var status = ""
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
        (\.tags, ["Tags"]),
        (\.status, ["Status"])
    ]

    static func encode(rows: [TrackedKeywordCSVRow]) -> String {
        CSVTable.encode(
            headers: columns.map { $0.names[0] },
            rows: rows.map { row in columns.map { row[keyPath: $0.field] } }
        )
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
