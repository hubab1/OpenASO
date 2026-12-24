import Foundation

/// Reads text that any program saved. Excel alone writes UTF-8, UTF-16 and the
/// old Windows encodings.
enum TextFile {
    static func text(from data: Data) -> String {
        utf16Text(from: data)
            ?? String(data: data, encoding: .utf8)
            ?? textInOldEncoding(from: data)
            ?? String(decoding: data, as: UTF8.self)
    }

    /// Only text in UTF-16 has zero bytes.
    private static func utf16Text(from data: Data) -> String? {
        guard data.contains(0) else { return nil }
        return switch data.first {
        case 0xFE, 0xFF: String(data: data, encoding: .utf16)
        case 0: String(data: data, encoding: .utf16BigEndian)
        default: String(data: data, encoding: .utf16LittleEndian)
        }
    }

    /// Mostly Windows-1252, but not in Poland, Russia or Japan. The system finds
    /// the encoding that fits the letters.
    private static func textInOldEncoding(from data: Data) -> String? {
        var text: NSString?
        NSString.stringEncoding(
            for: data,
            encodingOptions: [.allowLossyKey: false],
            convertedString: &text,
            usedLossyConversion: nil
        )
        return text as String?
    }
}
