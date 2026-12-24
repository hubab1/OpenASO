import Foundation

/// Writes the path of the app so that the program that reads it gets back the same path, also with spaces and quotation marks.
enum MCPQuoting {
    static func shell(_ path: String) -> String {
        if path.wholeMatch(of: /[A-Za-z0-9\/._-]+/) != nil { return path }
        return "'" + path.replacing("'", with: #"'\''"#) + "'"
    }

    /// For JSON and also for TOML, where the same rules apply.
    static func json(_ path: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        guard let data = try? encoder.encode(path) else { return "\"\(path)\"" }
        return String(decoding: data, as: UTF8.self)
    }

    /// For the input field of VS Code. It accepts a path in quotation marks, but no quotation mark inside it: `nil`.
    static func vsCode(_ path: String) -> String? {
        if path.contains("\"") { return nil }
        return path.contains(where: \.isWhitespace) ? "\"\(path)\"" : path
    }
}
