import Foundation
import SwiftData

/// The first row of the Apple Ads tab: whether OpenASO gets popularity, and from where.
enum AppleAdsSettingsStatus {
    /// The way that is in use. The key comes first, because OpenASO asks the Platform API first.
    enum Source {
        case key
        case webAccess
        case none
    }

    /// - Parameter hasSession: Whether a sign-in is saved, also an expired one.
    static func source(hasKey: Bool, hasSession: Bool) -> Source {
        if hasKey { return .key }
        return hasSession ? .webAccess : .none
    }

    static let notConnected = SettingsStatus(
        .off, "Not connected", detail: "Connect Apple Ads to see how popular each keyword is."
    )

    /// - Parameter isConnected: Whether the connection works, but no keyword got a value.
    static func paymentNote(isConnected: Bool) -> SettingsStatus {
        SettingsStatus(
            .note(systemImage: "creditcard"),
            "Apple needs payment or tax details in your Apple Ads account first",
            detail: isConnected
                ? "None of your keywords has a popularity value yet. Fetching popularity is free."
                : "Fetching popularity is free, and you don't need an ad campaign."
        )
    }

    /// - Parameter usesWebAccess: Whether Web Access adds the values that the Platform API doesn't have.
    static func key(
        check: SavedKeyCheck?,
        isChecking: Bool,
        accountName: String?,
        usesWebAccess: Bool,
        now: Date = .now,
        calendar: Calendar = .autoupdatingCurrent,
        locale: Locale = .autoupdatingCurrent
    ) -> SettingsStatus {
        .savedKey(
            check,
            isChecking: isChecking,
            title: accountName.map { "Connected to \($0)" } ?? "Connected",
            detail: "Popularity comes from the Platform API\(usesWebAccess ? " and Web Access" : "").",
            now: now,
            calendar: calendar,
            locale: locale
        )
    }

    /// - Parameters:
    ///   - hasKey: Whether a key is saved as well. The sign-in only fills gaps then.
    ///   - hasSavedLogin: Whether OpenASO types the Apple Account and the password.
    static func webAccess(
        _ state: AppleAdsConnectionState,
        hasKey: Bool,
        hasSavedLogin: Bool,
        now: Date = .now,
        calendar: Calendar = .autoupdatingCurrent,
        locale: Locale = .autoupdatingCurrent
    ) -> SettingsStatus {
        let help = hasSavedLogin ? " OpenASO fills in your saved login." : ""
        switch state {
        case .notConnected:
            return SettingsStatus(
                .off, "Not connected", detail: "Apple's sign-in page opens in its own window.\(help)"
            )
        case .accountSelectionRequired:
            return SettingsStatus(
                .needsYou, "Choose an Apple Account",
                detail: "OpenASO doesn't use the Apple Account of this Mac by itself. Sign in again and choose "
                    + "“Use a Different Apple Account” if Apple asks. Then type the account you want to use."
            )
        case .openingBrowser:
            return SettingsStatus(.busy, "Signing in", detail: "Sign in to Apple Ads in the window that has opened.")
        case .detectingLinkedApp:
            return SettingsStatus(.busy, "Looking for your app in Apple Ads")
        case .validatingSession:
            return SettingsStatus(.busy, "Asking Apple Ads for popularity")
        case .notChecked:
            return SettingsStatus(.off, "Not checked yet", detail: "Check whether Apple Ads accepts your sign-in.")
        case .connected(let checkedAt):
            let checked = SettingsStatus.checked(checkedAt, now: now, calendar: calendar, locale: locale)
            return SettingsStatus(
                .ready, "Connected with Web Access",
                detail: hasKey ? checked : "\(checked) Popularity comes from Web Access."
            )
        case .expiredSession:
            return SettingsStatus(
                .needsYou, "Your sign-in has expired",
                detail: "Sign in again to get popularity from Web Access.\(help)"
            )
        case .noLinkedApps:
            return SettingsStatus(
                .needsYou, "Choose your app",
                detail: "OpenASO couldn't find your app by itself. Pick one of your own apps. "
                    + "You don't need an ad campaign."
            )
        case .apiIssue(let text):
            return SettingsStatus(
                .failed, "Web Access doesn't work", detail: text.message, technicalDetails: text.details
            )
        }
    }
}

/// What the saved keywords tell about the popularity that Apple sends.
enum SavedPopularity {
    /// Whether Apple was asked and not a single keyword got a value. Apple Ads accounts without payment or
    /// tax details look like this.
    ///
    /// - Parameter connectedAt: Failures before that moment only mean that nothing was connected.
    static func isMissingEverywhere(since connectedAt: Date, in modelContext: ModelContext) throws -> Bool {
        var values = FetchDescriptor<KeywordDailyMetric>(predicate: #Predicate { $0.popularityScore != nil })
        values.fetchLimit = 1
        guard try modelContext.fetchCount(values) == 0 else { return false }

        let domain = KeywordRefreshStatusDomain.popularity.rawValue
        var failures = FetchDescriptor<TrackedKeywordRefreshStatus>(
            predicate: #Predicate {
                $0.domainRaw == domain && $0.message != nil && $0.updatedAt >= connectedAt
            }
        )
        failures.fetchLimit = 1
        return try modelContext.fetchCount(failures) > 0
    }
}
