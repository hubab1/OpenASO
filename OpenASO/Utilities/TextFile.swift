import Foundation

/// Reads text that any program saved. Excel alone writes UTF-8, UTF-16 and the
/// old Windows encodings.
enum TextFile {
    static func text(from data: Data, language: String = macLanguage) -> String {
        utf16Text(from: data)
            ?? String(data: data, encoding: .utf8)
            ?? textInOldEncoding(from: data, language: language)
            ?? String(decoding: data, as: UTF8.self)
    }

    /// English stands for all languages that share the Western encoding, such as
    /// German, French and Spanish.
    private static let macLanguage = NSString.defaultCStringEncoding == String.Encoding.macOSRoman.rawValue
        ? "en"
        : Locale.preferredLanguages.first ?? "en"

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
    /// the encoding that fits the letters. A short file has too few of them:
    /// "bebé" can be "bebй" as well. Then the language of the Mac decides.
    private static func textInOldEncoding(from data: Data, language: String) -> String? {
        var options: [StringEncodingDetectionOptionsKey: Any] = [.allowLossyKey: false]
        if Set(data.filter { $0 > 127 }).count < 5 {
            options[.likelyLanguageKey] = language
        }
        var text: NSString?
        NSString.stringEncoding(
            for: data,
            encodingOptions: options,
            convertedString: &text,
            usedLossyConversion: nil
        )
        return text as String?
    }
}
