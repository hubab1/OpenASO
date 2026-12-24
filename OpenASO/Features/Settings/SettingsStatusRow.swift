import SwiftUI

/// The state of a connection or a task: a coloured icon, what is the case, and since when.
struct SettingsStatusRow<Actions: View>: View {
    private let status: SettingsStatus
    private let alignsWithPlainRows: Bool
    private let actions: Actions

    @State private var showsDetails = false

    /// - Parameter alignsWithPlainRows: Puts the icon in front of the grey line, so that the title starts
    ///   where the titles of rows without an icon start.
    init(_ status: SettingsStatus, alignsWithPlainRows: Bool = false, @ViewBuilder actions: () -> Actions) {
        self.status = status
        self.alignsWithPlainRows = alignsWithPlainRows
        self.actions = actions()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: alignsWithPlainRows ? .firstTextBaseline : .center, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if !alignsWithPlainRows {
                        SettingsStatusIcon(kind: status.kind)
                            .frame(width: 16)
                    }
                    texts
                }
                .accessibilityElement(children: .contain)
                Spacer(minLength: 0)
                actions
            }
            if showsDetails, let details = status.technicalDetails {
                CaptionLines(details)
                    .padding(.leading, alignsWithPlainRows ? SettingsDisclosureStyle.indent : 24)
            }
        }
        .onChange(of: status) { _, status in
            guard status.kind != .busy else { return }
            AccessibilityNotification.Announcement(
                [status.title, status.detail].compactMap(\.self).joined(separator: ". ")
            ).post()
        }
    }

    private var texts: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(status.title)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if let detail = status.detail {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    if alignsWithPlainRows {
                        SettingsStatusIcon(kind: status.kind)
                            .imageScale(.small)
                            .frame(width: SettingsDisclosureStyle.indent, alignment: .leading)
                    }
                    CaptionLines(detail)
                }
            }
            if status.technicalDetails != nil {
                Button(showsDetails ? "Hide Details" : "Details") { showsDetails.toggle() }
                    .buttonStyle(.link)
                    .font(.subheadline)
                    .padding(.leading, alignsWithPlainRows ? SettingsDisclosureStyle.indent : 0)
            }
        }
    }
}

extension SettingsStatusRow where Actions == EmptyView {
    init(_ status: SettingsStatus, alignsWithPlainRows: Bool = false) {
        self.init(status, alignsWithPlainRows: alignsWithPlainRows) { EmptyView() }
    }
}

/// Small print in which each line is a text of its own. One text for all lines would be drawn taller than it is
/// measured, which cuts off its last line.
private struct CaptionLines: View {
    private let lines: [String]

    init(_ text: String) {
        lines = text.components(separatedBy: .newlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(lines.indices, id: \.self) { index in
                Text(lines[index])
                    .captionText()
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .textSelection(.enabled)
    }
}

private struct SettingsStatusIcon: View {
    let kind: SettingsStatus.Kind

    var body: some View {
        switch kind {
        case .off:
            Image(systemName: "circle.dashed")
                .foregroundStyle(.caption)
                .accessibilityHidden(true)
        case .note(let systemImage):
            Image(systemName: systemImage)
                .foregroundStyle(.caption)
                .accessibilityHidden(true)
        case .ready:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.positive)
                .accessibilityLabel("OK")
        case .needsYou:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.attention)
                .accessibilityLabel("Needs attention")
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.negative)
                .accessibilityLabel("Failed")
        case .busy:
            ProgressView()
                .controlSize(.small)
                .scaleEffect(0.8)
                .accessibilityLabel("In progress")
        }
    }
}

#Preview("Status Rows") {
    Form {
        SettingsStatusRow(SettingsStatus(.off, "Not connected", detail: "Connect Apple Ads to see popularity."))
        SettingsStatusRow(SettingsStatus(.note(systemImage: "creditcard"), "Apple needs payment details first"))
        SettingsStatusRow(SettingsStatus(.ready, "Connected to Example Ltd", detail: "Checked 23 Dec at 22:04.")) {
            Button("Check Again") {}
        }
        SettingsStatusRow(SettingsStatus(.needsYou, "Your sign-in has expired")) {
            Button("Sign In Again…") {}
        }
        SettingsStatusRow(SettingsStatus(
            .failed, "Apple refused the key", detail: "Check that the IDs belong together.", technicalDetails: "HTTP 401"
        ))
        SettingsStatusRow(SettingsStatus(.busy, "Checking the key with Apple"))
    }
    .formStyle(.grouped)
    .frame(width: 600)
}
