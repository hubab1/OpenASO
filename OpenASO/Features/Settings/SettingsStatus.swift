import Foundation

/// What a row in Settings says about a connection or a background task. All tabs use the same kinds.
struct SettingsStatus: Equatable {
    enum Kind: Equatable {
        /// Not set up or not known yet. Nothing is wrong.
        case off
        /// Good to know, with a grey symbol of its own.
        case note(systemImage: String)
        case ready
        /// Works again once a person does something.
        case needsYou
        case failed
        case busy
    }

    let kind: Kind
    let title: String
    let detail: String?
    /// The technical text, shown only on request.
    let technicalDetails: String?

    init(_ kind: Kind, _ title: String, detail: String? = nil, technicalDetails: String? = nil) {
        self.kind = kind
        self.title = title
        self.detail = detail
        self.technicalDetails = technicalDetails
    }
}

extension ErrorText {
    /// What "Details" shows for an error: its technical text, or else the only sentence there is.
    static func technicalDetails(of error: any Error) -> String {
        let text = ErrorText(error)
        return text.details ?? text.message
    }
}

extension SettingsStatus {
    /// The state of a key in the Keychain.
    ///
    /// - Parameters:
    ///   - check: The result of the last check, nil for a key that was never checked.
    ///   - title: What to say when Apple accepted the key.
    ///   - detail: A sentence after the date of the check, also only for an accepted key.
    static func savedKey(
        _ check: SavedKeyCheck?,
        isChecking: Bool,
        title: String = "Connected",
        detail: String? = nil,
        now: Date = .now,
        calendar: Calendar = .autoupdatingCurrent,
        locale: Locale = .autoupdatingCurrent
    ) -> SettingsStatus {
        if isChecking {
            return SettingsStatus(.busy, "Checking the key with Apple")
        }
        guard let check else {
            return SettingsStatus(.off, "Not checked yet", detail: "Check whether Apple accepts the saved key.")
        }
        let date = checked(check.date, now: now, calendar: calendar, locale: locale)
        guard check.isAccepted else {
            return SettingsStatus(
                .failed, "The key doesn't work",
                detail: [check.problem, date].compactMap(\.self).joined(separator: " "),
                technicalDetails: check.details
            )
        }
        return SettingsStatus(.ready, title, detail: [date, detail].compactMap(\.self).joined(separator: " "))
    }

    /// "Checked 23 Dec at 22:04."
    static func checked(
        _ date: Date,
        now: Date = .now,
        calendar: Calendar = .autoupdatingCurrent,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        "Checked \(DisplayText.dayAndTime(date, now: now, calendar: calendar, locale: locale))."
    }
}
