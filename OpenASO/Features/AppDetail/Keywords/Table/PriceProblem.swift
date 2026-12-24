import Foundation

/// Why prices or purchases are missing, in words for the person who waits for them.
enum PriceProblem: Hashable, Sendable {
    case offline
    case noAnswer
    case tooManyChecks
    /// The page says that the app sells purchases, but its list can't be read.
    case unreadablePurchases
    /// The lists of several apps can't be read, so it isn't about one app.
    case changedPages
    case other(ErrorText)

    init(_ error: any Error) {
        switch error {
        case let error as URLError where error.code == .notConnectedToInternet:
            self = .offline
        case is URLError, OpenASOError.networkUnavailable:
            self = .noAnswer
        case OpenASOError.rateLimited:
            self = .tooManyChecks
        case VisibleProductPricingError.unreadablePurchases:
            self = .unreadablePurchases
        // It says whether Apple's servers have a problem.
        case OpenASOError.unexpectedResponse(let text):
            self = .other(text)
        default:
            let text = ErrorText(error)
            self = .other(ErrorText(
                "The App Store sent something unexpected. Try again in a few minutes.",
                details: text.details ?? text.message
            ))
        }
    }

    /// Whether other countries and apps can't be checked either.
    var concernsAllChecks: Bool {
        switch self {
        case .offline, .noAnswer, .tooManyChecks, .changedPages: true
        case .unreadablePurchases, .other: false
        }
    }

    var text: ErrorText {
        switch self {
        case .offline:
            ErrorText("Your Mac is offline. Connect to the internet and try again.")
        case .noAnswer:
            ErrorText("The App Store doesn't answer. Check your internet connection and try again.")
        case .tooManyChecks:
            ErrorText("Apple limits how often you can check. Wait a few minutes and try again.")
        case .unreadablePurchases:
            ErrorText("The App Store page says that the app sells some.")
        case .changedPages:
            ErrorText(
                "Couldn't read the purchases of several apps. Apple may have changed its pages. "
                    + "Check for a new version of OpenASO."
            )
        case .other(let text):
            text
        }
    }

    /// Names what is missing, too: "Couldn't read purchases in Germany and Japan. …"
    ///
    /// - Parameter countries: Nil when it is missing in all of the compared countries.
    func text(missing things: String, in countries: [String]?) -> ErrorText {
        let place = countries.map { " in " + CountryNames.inSentence($0) } ?? ""
        return ErrorText("Couldn't read \(things)\(place). \(text.message)", details: text.details)
    }
}
