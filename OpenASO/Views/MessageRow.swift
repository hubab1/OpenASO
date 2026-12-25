import SwiftUI

extension EnvironmentValues {
    /// False for a message that VoiceOver has read already, because it shows in another place, too.
    @Entry var announcesFailures = true
}

/// Tells what happened and offers what to do about it. All pages use this row
/// for errors and hints. It stays until the person closes it or solves the problem.
struct MessageRow: View {
    enum Kind {
        /// Something did not work.
        case failed
        /// Works again once a person does something.
        case needsYou
        case done
        case info
    }

    struct Action {
        let title: String
        let isEnabled: Bool
        let perform: () -> Void

        init(_ title: String, isEnabled: Bool = true, perform: @escaping () -> Void) {
            self.title = title
            self.isEnabled = isEnabled
            self.perform = perform
        }

        static func tryAgain(isEnabled: Bool = true, _ perform: @escaping () -> Void) -> Action {
            Action("Try Again", isEnabled: isEnabled, perform: perform)
        }
    }

    private let kind: Kind
    private let text: ErrorText
    private let note: String?
    private let action: Action?
    private let otherAction: Action?
    private let closeTitle: String
    private let close: (() -> Void)?

    @Environment(\.announcesFailures) private var announcesFailures
    @State private var showsDetails = false

    /// - Parameters:
    ///   - note: A sentence in grey behind the message that says why it is so.
    ///   - closeTitle: What closing the row means, when it does more than that.
    init(
        _ kind: Kind, _ message: String, note: String? = nil, details: String? = nil,
        action: Action? = nil, otherAction: Action? = nil,
        closeTitle: String = "Close", close: (() -> Void)? = nil
    ) {
        self.kind = kind
        text = ErrorText(message, details: details)
        self.note = note
        self.action = action
        self.otherAction = otherAction
        self.closeTitle = closeTitle
        self.close = close
    }

    init(
        _ kind: Kind = .failed, error: ErrorText, action: Action? = nil,
        closeTitle: String = "Close", close: (() -> Void)? = nil
    ) {
        self.init(kind, error.message, details: error.details, action: action, closeTitle: closeTitle, close: close)
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: kind.systemImage)
                .foregroundStyle(kind.style)
                .frame(width: 16)
                .accessibilityLabel(kind.accessibilityLabel ?? "")
                .accessibilityHidden(kind.accessibilityLabel == nil)

            VStack(alignment: .leading, spacing: 2) {
                message
                if showsDetails, let details = text.details {
                    Text(details).captionText()
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            // Without it the smallest size of a page has one letter in each line, and the window grows to that height.
            .frame(minWidth: 200, maxWidth: .infinity, alignment: .leading)

            if text.details != nil {
                Button(showsDetails ? "Hide Details" : "Details") { showsDetails.toggle() }
                    .buttonStyle(.link)
            }
            if let otherAction {
                Button(otherAction.title, action: otherAction.perform)
                    .controlSize(.small)
                    .disabled(!otherAction.isEnabled)
            }
            if let action {
                Button(action.title, action: action.perform)
                    .controlSize(.small)
                    .disabled(!action.isEnabled)
            }
            if let close {
                Button(closeTitle, systemImage: "xmark", action: close)
                    .labelStyle(.iconOnly)
                    .imageScale(.small)
                    .foregroundStyle(.secondary)
                    .iconHitArea()
                    .buttonStyle(.plain)
                    .help(closeTitle)
            }
        }
        .accessibilityElement(children: .contain)
        .onChange(of: text, initial: true) {
            if kind == .failed, announcesFailures {
                AccessibilityNotification.Announcement(text.message).post()
            }
        }
    }

    private var message: Text {
        guard let note else { return Text(text.message) }
        return Text("\(text.message)  \(Text(note).foregroundStyle(.secondary))")
    }
}

private extension MessageRow.Kind {
    var systemImage: String {
        switch self {
        case .failed, .needsYou: "exclamationmark.triangle.fill"
        case .done: "checkmark.circle.fill"
        case .info: "info.circle"
        }
    }

    var style: StatusStyle {
        switch self {
        case .failed: .negative
        case .needsYou: .attention
        case .done: .positive
        case .info: .caption
        }
    }

    /// Nil for a symbol that says nothing more than the message.
    var accessibilityLabel: String? {
        switch self {
        case .failed: "Failed"
        case .needsYou: "Needs attention"
        case .done: "Done"
        case .info: nil
        }
    }
}

#Preview("Message Row") {
    VStack(spacing: 12) {
        MessageRow(
            .failed, "The App Store didn't send results.", details: "HTTP 503 from apps.apple.com",
            action: .tryAgain {}, close: {}
        )
        MessageRow(.needsYou, "Your Apple Ads sign-in has expired.", action: .init("Sign In Again…") {})
        MessageRow(.done, "38 screenshots saved", action: .init("Show in Finder") {}, close: {})
        MessageRow(.info, "Connect Apple Ads to see popularity.", action: .init("Connect…") {}, close: {})
    }
    .padding()
    .frame(width: 560)
}
