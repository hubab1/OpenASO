import Foundation
import OSLog

enum OpenASOLog {
    static let subsystem = Bundle.main.bundleIdentifier ?? "com.thirdtech.openaso"

    static let appDetail = Logger(subsystem: subsystem, category: "app-detail")
    static let ratings = Logger(subsystem: subsystem, category: "ratings")
    static let refresh = Logger(subsystem: subsystem, category: "refresh-observability")
    static let rankingMigration = Logger(subsystem: subsystem, category: "ranking-migration")
}

/// One case per cause, with a plain sentence that says what to do. Two errors
/// are equal when they have the same cause: the sentence can name another
/// server, and the technical text differs with every request.
enum OpenASOError: LocalizedError, Equatable, Sendable {
    case emptyQuery
    case invalidAppStoreID
    case appNotFound
    case networkUnavailable(ErrorText)
    case rateLimited(ErrorText)
    case decodingFailed(ErrorText)
    case unexpectedResponse(ErrorText)
    /// For a sentence that a service already has.
    case providerUnavailable(String)

    static let networkUnavailable = unreachable("Apple")
    static let offline = OpenASOError.networkUnavailable(
        ErrorText("Your Mac is offline. Connect to the internet and try again.")
    )
    static let rateLimited = limited(by: "Apple")
    static let decodingFailed = OpenASOError.decodingFailed(
        ErrorText("The App Store page has changed. Check for an OpenASO update.")
    )
    static let unexpectedResponse = OpenASOError.unexpectedResponse(
        ErrorText("OpenASO got an answer it can't use. Try again in a few minutes.")
    )
    static let serversFailed = serversFailed(of: "Apple")
    static let noCountry = OpenASOError.providerUnavailable("No country was chosen. Choose a country and try again.")

    var errorDescription: String? {
        text.message
    }

    /// The sentence and the technical text, for logs and the MCP server.
    var fullDescription: String {
        [text.message, text.details].compactMap(\.self).joined(separator: " Details: ")
    }

    fileprivate var text: ErrorText {
        switch self {
        case .emptyQuery:
            ErrorText("Enter a keyword or an app name.")
        case .invalidAppStoreID:
            ErrorText("This isn't an App Store ID. Use the number after “id” in the app's App Store link.")
        case .appNotFound:
            ErrorText("This app wasn't found. Check its App Store ID or choose another country.")
        case .networkUnavailable(let text), .rateLimited(let text), .decodingFailed(let text), .unexpectedResponse(let text):
            text
        case .providerUnavailable(let message):
            ErrorText(message)
        }
    }

    static func == (left: OpenASOError, right: OpenASOError) -> Bool {
        switch (left, right) {
        case (.emptyQuery, .emptyQuery),
             (.invalidAppStoreID, .invalidAppStoreID),
             (.appNotFound, .appNotFound),
             (.networkUnavailable, .networkUnavailable),
             (.rateLimited, .rateLimited),
             (.decodingFailed, .decodingFailed),
             (.unexpectedResponse, .unexpectedResponse):
            true
        case (.providerUnavailable(let left), .providerUnavailable(let right)):
            left == right
        default:
            false
        }
    }

    /// The same cause and sentence with a technical text.
    func with(details: String) -> OpenASOError {
        switch self {
        case .networkUnavailable(let text):
            .networkUnavailable(ErrorText(text.message, details: details))
        case .rateLimited(let text):
            .rateLimited(ErrorText(text.message, details: details))
        case .decodingFailed(let text):
            .decodingFailed(ErrorText(text.message, details: details))
        case .unexpectedResponse(let text):
            .unexpectedResponse(ErrorText(text.message, details: details))
        case .emptyQuery, .invalidAppStoreID, .appNotFound, .providerUnavailable:
            self
        }
    }
}

extension OpenASOError {
    static func map(_ error: any Error) -> OpenASOError {
        switch error {
        case let error as OpenASOError:
            error
        case let error as SearchRankingProviderError:
            error.cause
        case let error as URLError:
            connectionFailed(error)
        // A firewall that blocks the app or a cut connection comes as an error of the system, without a server.
        case let error as POSIXError:
            .networkUnavailable(ErrorText(
                "OpenASO can't connect. Check your internet connection and your firewall, then try again.",
                details: "NSPOSIXErrorDomain \(error.errorCode): \(error.localizedDescription)"
            ))
        case let error as DecodingError:
            .decodingFailed(ErrorText(
                "OpenASO can't read the answer. Check for an OpenASO update.",
                details: "\(error)"
            ))
        default:
            .providerUnavailable(error.localizedDescription)
        }
    }

    /// What the status code of a failed request means.
    static func status(_ status: Int, from host: String?) -> OpenASOError {
        let details = "HTTP \(status)" + (host.map { " from \($0)" } ?? "")
        switch (status, host) {
        case (404, _):
            return .appNotFound
        case (401, "api.appstoreconnect.apple.com"):
            return .unexpectedResponse(ErrorText(
                "App Store Connect didn't accept your key. Check it in Settings.",
                details: details
            ))
        case (403, "api.appstoreconnect.apple.com"):
            return .unexpectedResponse(ErrorText(
                "App Store Connect refused access with your key. Its role may be too low, "
                    + "or the Account Holder has to accept a new agreement.",
                details: details
            ))
        // The App Store also answers with 403 when it gets too many requests.
        case (429, _), (403, "itunes.apple.com"), (403, "apps.apple.com"):
            return limited(by: serverName(host)).with(details: details)
        case (500..., _):
            return serversFailed(of: serverName(host)).with(details: details)
        default:
            return unexpectedResponse.with(details: details)
        }
    }

    private static func connectionFailed(_ error: URLError) -> OpenASOError {
        let host = error.failingURL?.host()
        let details = "NSURLErrorDomain \(error.errorCode)" + (host.map { " from \($0)" } ?? "")
            + ": \(error.localizedDescription)"
        switch error.code {
        case .cancelled:
            return .providerUnavailable("This was stopped before it finished. Try again.")
        case .notConnectedToInternet, .dataNotAllowed:
            return offline.with(details: details)
        case .badURL, .unsupportedURL, .badServerResponse, .cannotParseResponse,
             .cannotDecodeRawData, .cannotDecodeContentData, .httpTooManyRedirects:
            return unexpectedResponse.with(details: details)
        default:
            return unreachable(serverName(host)).with(details: details)
        }
    }

    private static func unreachable(_ server: String) -> OpenASOError {
        .networkUnavailable(ErrorText("OpenASO can't reach \(server). Check your internet connection and try again."))
    }

    private static func limited(by server: String) -> OpenASOError {
        .rateLimited(ErrorText("\(server) is limiting requests. Try again in a few minutes."))
    }

    private static func serversFailed(of server: String) -> OpenASOError {
        .unexpectedResponse(ErrorText("\(server) has a problem with its servers. Try again in a few minutes."))
    }

    /// Nearly all requests go to Apple. Any other server is called by its name.
    private static func serverName(_ host: String?) -> String {
        guard let host, !host.hasSuffix(".apple.com") else { return "Apple" }
        return host
    }
}

/// What went wrong in one plain sentence, and the technical text behind it.
struct ErrorText: Hashable, Sendable {
    let message: String
    let details: String?

    init(_ message: String, details: String? = nil) {
        self.message = message
        self.details = details
    }

    init(_ error: any Error) {
        let error = OpenASOError.map(error)
        if case .providerUnavailable(let message) = error, Self.isTechnical(message) {
            self.init("OpenASO couldn't finish this. Try again.", details: message)
        } else {
            self = error.text
        }
    }

    /// A status code, or the system's text for an error without a description:
    /// "The operation couldn't be completed. (Domain error 1.)"
    private static func isTechnical(_ message: String) -> Bool {
        message.contains(#/HTTP \d{3}|\(.+ error -?\d+\.\)/#)
    }
}
