import Foundation

/// A file that a person saves, and what to say about it.
struct CSVExport: Equatable, Sendable {
    let csv: String
    /// What the file holds, such as "163 reviews". The page says it once the file is saved.
    var contents: String?
    /// Whether the file would only have its column titles.
    var isEmpty = false
    /// Why it is empty, when there is more to say than that nothing matches.
    var emptyText: String?
}

extension CSVTable {
    /// Text that other people wrote. A spreadsheet would run it as a formula
    /// when it starts with one of these characters.
    static func text(_ value: String?) -> String {
        guard let value else { return "" }
        return startsFormula(value) ? "'" + value : value
    }

    /// The text before `text(_:)` changed it.
    static func withoutProtection(_ cell: String) -> String {
        guard cell.first == "'", startsFormula(cell.dropFirst()) else { return cell }
        return String(cell.dropFirst())
    }

    private static func startsFormula(_ text: some StringProtocol) -> Bool {
        text.unicodeScalars.first.map { "=+-@＝＋－＠\t\r\n".unicodeScalars.contains($0) } ?? false
    }
}
