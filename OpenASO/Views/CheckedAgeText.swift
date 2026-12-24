import SwiftUI

/// "Checked 23m ago". The text keeps up with the clock, and its tooltip has the full date.
struct CheckedAgeText: View {
    let date: Date?
    /// Nil for a column that is already called "Checked".
    var prefix: String? = "Checked"
    var missingText = "Not checked yet"

    var body: some View {
        if let date {
            TimelineView(.everyMinute) { timeline in
                Text(text(for: DisplayText.age(of: date, now: timeline.date)))
                    .monospacedDigit()
            }
            .help(DisplayText.moment(date))
        } else {
            Text(missingText)
        }
    }

    private func text(for age: String) -> String {
        if let prefix { return "\(prefix) \(age)" }
        return age.prefix(1).uppercased() + age.dropFirst()
    }
}
