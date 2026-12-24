import Foundation

/// Whether the app can ask Apple Ads for popularity.
enum KeywordPopularityAccess: Equatable {
    /// Apple Ads was never connected. The page says that once above the table.
    case notConnected
    case connected
    /// The only connection is a sign-in that has expired.
    case expired
    /// Apple doesn't accept the saved key any more. OpenASO doesn't ask Web Access then.
    case refused
}

extension AppServices {
    var keywordPopularityAccess: KeywordPopularityAccess {
        let credentials = appleAdsCredentialStore
        if credentials.hasCompleteAPICredentials, credentials.lastAPICheck?.isAccepted == false { return .refused }
        if hasAppleAdsPopularityConnection { return .connected }
        return appleAdsWebSessionStore.hasSession ? .expired : .notConnected
    }
}

/// Why a keyword has no popularity or an old one, and what helps.
struct KeywordPopularityNote: Equatable {
    enum Action: Equatable {
        case refresh
        case reconnect
        case openSettings

        var title: String {
            switch self {
            case .refresh: "Refresh This Keyword"
            case .reconnect: "Sign In Again…"
            case .openSettings: "Open Settings…"
            }
        }
    }

    let text: String
    /// Nil when nobody can change it.
    let action: Action?
    /// Whether the row shows a sign. Without one, the text is only the tooltip of the missing number.
    private(set) var hasSign = true

    /// Nil when there is nothing to say.
    /// - Parameter freshDate: Popularity from before this date is old.
    init?(_ row: KeywordWorkspaceRow, access: KeywordPopularityAccess, freshDate: Date, now: Date = .now) {
        guard access != .notConnected else { return nil }
        let message = row.popularityMessage

        if let message, message.hasPrefix("Popularity unavailable.") {
            let isCountryMissing = message.contains("does not support") || message.contains("not available")
            text = isCountryMissing
                ? "Apple Ads doesn't cover this country."
                : "Too few searches. Apple only reports keywords with at least 500 searches and 10 impressions in the period."
            action = nil
            return
        }

        let updatedAt = row.displayedPopularityScore == nil ? nil : row.metrics?.updatedAt
        if let updatedAt, updatedAt >= freshDate { return nil }

        let reason: String
        if access == .expired {
            reason = "Your Apple Ads sign-in has expired."
            action = .reconnect
        } else if access == .refused {
            reason = "Apple Ads doesn't accept your key."
            action = .openSettings
        } else if let message {
            let cause = message.trimmingPrefix("Popularity failed to fetch.").trimmingCharacters(in: .whitespaces)
            // A technical text such as "HTTP 503" is no sentence and helps nobody.
            reason = cause.hasSuffix(".") ? cause : "The last request to Apple Ads failed. The next refresh tries again."
            action = cause.contains("Settings") ? .openSettings : .refresh
        } else if updatedAt == nil {
            // Nobody asked for it yet, which is so for all keywords of a new list.
            reason = "The next refresh asks Apple Ads for it."
            action = nil
            hasSign = false
        } else {
            reason = "The next refresh updates it."
            action = .refresh
        }
        let state = switch updatedAt {
        case nil: "No popularity yet."
        // The file did not say when.
        case .distantPast?: "Popularity is from an imported file."
        case let date?: "Popularity is from \(Self.day(date, now: now))."
        }
        text = "\(state) \(reason)"
    }

    /// "11 December", with the year when it is not this one.
    private static func day(_ date: Date, now: Date) -> String {
        let isThisYear = Calendar.current.isDate(date, equalTo: now, toGranularity: .year)
        let style = Date.FormatStyle.dateTime.day().month(.wide)
        return date.formatted(isThisYear ? style : style.year())
    }
}
