import SwiftUI

enum ActivityCardKind {
    case running
    case done
    case stopped
    /// Something did not work. The card stays until a person closes it.
    case problem
}

/// A card above the button "Add App": work that runs, or what came of it. All kinds of work look the same.
struct ActivityCard<Content: View>: View {
    let kind: ActivityCardKind
    let title: String
    /// Everything that the card shows, for VoiceOver.
    let accessibilityLabel: String
    var close: (() -> Void)?
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: kind.systemImage)
                .foregroundStyle(kind.style)
                .frame(width: 16)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(title)
                        .fontWeight(.semibold)
                        .monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityHidden(true)
                    Spacer(minLength: 0)
                    if let close {
                        Button("Close", systemImage: "xmark", action: close)
                            .labelStyle(.iconOnly)
                            .imageScale(.small)
                            .foregroundStyle(.secondary)
                            .iconHitArea()
                            .buttonStyle(.plain)
                            .help("Close")
                            // The area for the pointer must not push the texts apart.
                            .padding(-6)
                    }
                }
                content
            }
            // Fits the narrowest sidebar. Without it the smallest size of the window has one letter in each line, and
            // the window grows to that height.
            .frame(minWidth: 200, maxWidth: .infinity, alignment: .leading)
        }
        .controlSize(.small)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: .rect(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12).strokeBorder(.separator)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel)
    }
}

private extension ActivityCardKind {
    var systemImage: String {
        switch self {
        case .running: "arrow.triangle.2.circlepath"
        case .done: "checkmark.circle.fill"
        case .stopped: "stop.circle"
        case .problem: "exclamationmark.triangle.fill"
        }
    }

    var style: StatusStyle {
        switch self {
        case .running, .stopped: .caption
        case .done: .positive
        case .problem: .attention
        }
    }
}

/// Work that runs, with a button that stops it.
struct RunningActivityCard: View {
    let title: String
    /// Nil while nobody knows how much there is to do.
    let fraction: Double?
    let detail: String
    /// What starts after it.
    var waiting: String?
    let isStopping: Bool
    let stop: () -> Void

    var body: some View {
        ActivityCard(
            kind: .running, title: title,
            accessibilityLabel: [title, detail, waiting].compactMap(\.self).joined(separator: ", ")
        ) {
            ProgressView(value: fraction)
                .progressViewStyle(.linear)
                .accessibilityHidden(true)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(detail)
                    if let waiting { Text(waiting) }
                }
                .monospacedDigit()
                .captionText()
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
                Spacer(minLength: 0)
                Button("Stop", action: stop)
                    .disabled(isStopping)
                    .accessibilityLabel("Stop \(title.prefix(1).lowercased())\(title.dropFirst())")
            }
        }
    }
}

/// What came of some work. One without problems disappears after a few seconds.
struct FinishedActivityCard: View {
    struct Action {
        let title: String
        var isEnabled = true
        let perform: () -> Void
    }

    let kind: ActivityCardKind
    let title: String
    let text: String?
    /// Full sentences in normal text colour.
    var reasons: [String] = []
    /// Behind a button, for people who want to know more.
    var details: String?
    var actions: [Action] = []
    let close: () -> Void

    @State private var showsDetails = false

    var body: some View {
        let shownReasons = ActivityCardReasons(reasons, details: details)

        ActivityCard(
            kind: kind, title: title,
            accessibilityLabel: ([title, text].compactMap(\.self) + shownReasons.shown).joinedSentences,
            close: close
        ) {
            if text != nil || !shownReasons.shown.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    if let text { Text(text) }
                    ForEach(shownReasons.shown, id: \.self) { Text($0) }
                }
                .font(.subheadline)
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
            }
            if showsDetails, let details = shownReasons.details {
                ActivityCardDetails(text: details)
            }
            if !actions.isEmpty || shownReasons.details != nil {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        actionButtons
                        if shownReasons.details != nil { detailsButton }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) { actionButtons }
                        if shownReasons.details != nil { detailsButton }
                    }
                }
                .padding(.top, 2)
            }
        }
    }

    private var actionButtons: some View {
        ForEach(actions, id: \.title) { action in
            Button(action.title, action: action.perform)
                .disabled(!action.isEnabled)
        }
    }

    private var detailsButton: some View {
        Button(showsDetails ? "Hide Details" : "Details") { showsDetails.toggle() }
            .buttonStyle(.link)
            .font(.subheadline)
    }
}

/// Scrolls when it is long, because the list of apps needs the space.
private struct ActivityCardDetails: View {
    let text: String

    @State private var textHeight: CGFloat = 0

    var body: some View {
        ScrollView {
            Text(text)
                .captionText()
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { textHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(textHeight, 140))
    }
}

/// Which reasons a narrow card shows at once, and what waits behind "Details".
struct ActivityCardReasons: Equatable {
    /// About three lines.
    static let maximumLength = 140

    let shown: [String]
    let details: String?

    init(_ reasons: [String], details: String?) {
        var length = 0
        let shown = reasons.prefix { reason in
            // Without its first reason a card would not say what is wrong.
            let isFirst = length == 0
            length += reason.count
            return isFirst || length <= Self.maximumLength
        }
        self.shown = Array(shown)
        let texts = reasons.dropFirst(shown.count) + [details].compactMap(\.self)
        self.details = texts.isEmpty ? nil : texts.joined(separator: "\n")
    }
}
