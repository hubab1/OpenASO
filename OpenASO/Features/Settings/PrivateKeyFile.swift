import Foundation
import UniformTypeIdentifiers

/// Reads the text of a private key from a file such as AuthKey_2X9R4HXF34.p8 or private-key.pem.
enum PrivateKeyFile {
    enum ReadingError: LocalizedError {
        case tooLarge
        case noPrivateKey

        var errorDescription: String? {
            switch self {
            case .tooLarge: "The file is too large for a key."
            case .noPrivateKey: "The file has no line with BEGIN and PRIVATE KEY."
            }
        }
    }

    static let fileExtensions = ["p8", "pem"]
    static let contentTypes = fileExtensions.compactMap { UTType(filenameExtension: $0) } + [.plainText]
    private static let largestFileSize = 64 * 1024

    static func text(at url: URL) throws -> String {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= largestFileSize else { throw ReadingError.tooLarge }
        let text = try String(contentsOf: url, encoding: .utf8)
        guard text.contains("BEGIN"), text.contains("PRIVATE KEY") else { throw ReadingError.noPrivateKey }
        return text
    }

    static func problem(_ error: any Error, at url: URL) -> ErrorText {
        ErrorText(
            error is ReadingError
                ? "“\(url.lastPathComponent)” contains no private key. Choose the file with the private key."
                : "OpenASO couldn't read “\(url.lastPathComponent)”. Check that the file is still there.",
            details: error.localizedDescription
        )
    }

    /// The file behind a text that is only the path of a key file.
    static func url(from text: String) -> URL? {
        let path = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.contains(where: \.isNewline) else { return nil }
        let url: URL? = if path.hasPrefix("file:") {
            URL(string: path)
        } else if path.hasPrefix("/") || path.hasPrefix("~") {
            URL(filePath: (path as NSString).expandingTildeInPath)
        } else {
            nil
        }
        guard let url, fileExtensions.contains(url.pathExtension.lowercased()) else { return nil }
        return url
    }
}
