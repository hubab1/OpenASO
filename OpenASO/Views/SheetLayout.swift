import SwiftUI

/// Title of a sheet and one line that says what it is for.
struct SheetHeader<Accessory: View>: View {
    private let title: String
    private let subtitle: String?
    private let titleLineLimit: Int?
    private let accessory: Accessory

    /// - Parameter titleLineLimit: A longer title loses its middle.
    init(
        _ title: String, subtitle: String? = nil, titleLineLimit: Int? = nil,
        @ViewBuilder accessory: () -> Accessory = { EmptyView() }
    ) {
        self.title = title
        self.subtitle = subtitle
        self.titleLineLimit = titleLineLimit
        self.accessory = accessory()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.title2.bold())
                    .lineLimit(titleLineLimit)
                    .truncationMode(.middle)
                    .accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            accessory
        }
    }
}

/// Top of every sheet about one keyword: what the sheet shows, and below it
/// the keyword with its country and device.
struct KeywordSheetHeader<Accessory: View>: View {
    private let title: String
    private let keyword: String
    private let country: String
    private let platform: AppPlatform
    private let checkedAt: Date?
    private let accessory: Accessory

    /// - Parameters:
    ///   - country: The code of the country, such as "us".
    ///   - checkedAt: The last check, for a sheet that shows its results.
    init(
        _ title: String, keyword: String, country: String, platform: AppPlatform, checkedAt: Date? = nil,
        @ViewBuilder accessory: () -> Accessory = { EmptyView() }
    ) {
        self.title = title
        self.keyword = keyword
        self.country = country
        self.platform = platform
        self.checkedAt = checkedAt
        self.accessory = accessory()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(title)
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                accessory
            }
            HStack(spacing: 12) {
                Text(keyword)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                    .textSelection(.enabled)
                    .help(keyword)
                CountryLabel(code: country)
                    .fixedSize()
                Label(platform.displayName, systemImage: platform.systemImage)
                    .fixedSize()
                if let checkedAt {
                    CheckedAgeText(date: checkedAt)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
            }
        }
    }
}

/// Bottom row of a sheet: a hint or links on the left, the buttons on the right.
struct SheetFooter<Leading: View, Buttons: View>: View {
    private let leading: Leading
    private let buttons: Buttons

    init(@ViewBuilder buttons: () -> Buttons, @ViewBuilder leading: () -> Leading = { EmptyView() }) {
        self.leading = leading()
        self.buttons = buttons()
    }

    var body: some View {
        HStack(spacing: 12) {
            leading
            Spacer(minLength: 0)
            buttons
        }
    }
}

/// Closes a sheet that only shows something. Escape does the same.
struct CloseButton: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Button("Close") { dismiss() }
            .keyboardShortcut(.cancelAction)
    }
}

/// Closes a sheet without its changes. Escape does the same.
struct CancelButton: View {
    @Environment(\.dismiss) private var dismiss
    @State private var question: DiscardQuestion?
    @State private var isAsking = false

    private let makeQuestion: () -> DiscardQuestion?

    /// - Parameter question: Asked first if there is one. It has to read the typed text itself, because Escape can
    ///   run an older copy of this button. The sheet needs `interactiveDismissDisabled()` as well.
    init(question: @escaping () -> DiscardQuestion? = { nil }) {
        makeQuestion = question
    }

    var body: some View {
        Button("Cancel", role: .cancel) {
            question = makeQuestion()
            if question == nil { dismiss() } else { isAsking = true }
        }
        .keyboardShortcut(.cancelAction)
        .confirmationDialog(question?.title ?? "", isPresented: $isAsking, presenting: question) { question in
            Button(question.discardTitle, role: .destructive) { dismiss() }
            Button("Keep Editing", role: .cancel) {}
        } message: { question in
            Text(question.message)
        }
    }
}

/// Asked before somebody loses what they typed.
struct DiscardQuestion {
    var title = "Discard your changes?"
    var discardTitle = "Discard Changes"
    let message: String

    /// Nil when there are so few that they are quickly typed again.
    static func keywords(_ count: Int) -> Self? {
        guard count > 3 else { return nil }
        return Self(
            title: "Discard these keywords?", discardTitle: "Discard Keywords",
            message: "The \(DisplayText.count(count, "keyword")) you typed won't be added."
        )
    }

    /// Nil while the notes are the saved ones.
    static func notes(_ notes: String, saved: String) -> Self? {
        let saved = saved.trimmingCharacters(in: .whitespacesAndNewlines)
        guard notes.trimmingCharacters(in: .whitespacesAndNewlines) != saved else { return nil }
        return Self(message: saved.isEmpty ? "The text you wrote will be lost." : "What you saved before stays as it is.")
    }
}

#Preview("Keyword Sheet") {
    VStack(alignment: .leading, spacing: 20) {
        KeywordSheetHeader("Ranking History", keyword: "meeting notes", country: "us", platform: .iphone) {
            Picker("Period", selection: .constant(30)) {
                Text("Last 30 Days").tag(30)
            }
            .fixedSize()
        }
        Spacer()
        SheetFooter {
            CloseButton()
        } leading: {
            Text("Found in 20 of 30 checks").captionText()
        }
    }
    .padding(20)
    .frame(width: 640, height: 320)
}
