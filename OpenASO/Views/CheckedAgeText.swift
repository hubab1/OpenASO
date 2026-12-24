import SwiftUI

/// "Checked 23m ago". The text keeps up with the clock, and its tooltip has the full date.
struct CheckedAgeText: View {
    let date: Date?
    /// Nil for a column that is already called "Checked".
    var prefix: String? = "Checked"
    var missingText = "Not checked yet"
    /// Follows the date in the tooltip, for example why a later check failed.
    var note: String?

    var body: some View {
        if let date {
            TimelineView(.everyMinute) { timeline in
                Text(text(for: DisplayText.age(of: date, now: timeline.date)))
                    .monospacedDigit()
                    .accessibilityLabel(spokenText(for: date, now: timeline.date))
            }
            .help([DisplayText.moment(date), note].compactMap { $0 }.joined(separator: "\n"))
        } else {
            Text(missingText)
        }
    }

    private func text(for age: String) -> String {
        if let prefix { return "\(prefix) \(age)" }
        return age.prefix(1).uppercased() + age.dropFirst()
    }

    /// "Checked 23 minutes ago"
    private func spokenText(for date: Date, now: Date) -> String {
        let age = "\(prefix ?? "Checked") \(DisplayText.spokenAge(of: date, now: now))"
        return [age, note].compactMap { $0 }.joined(separator: ". ")
    }
}
