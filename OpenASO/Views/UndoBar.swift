import SwiftUI

/// Lets people take back a deletion for ten seconds, with the button or with ⌘Z.
@MainActor
@Observable
final class UndoOffer {
    private(set) var message: String?
    /// The button next to the message. Nil when there is only a message.
    private(set) var actionTitle: String?
    /// Grows with every message, because the same one can come twice.
    private(set) var count = 0

    @ObservationIgnored private var action: (() -> Void)?
    @ObservationIgnored private weak var undoManager: UndoManager?
    @ObservationIgnored private var expiry: Task<Void, Never>?

    /// - Parameters:
    ///   - message: What was deleted, such as "3 keywords deleted".
    ///   - restore: Brings it back.
    func show(
        _ message: String,
        for duration: Duration = .seconds(10),
        undoManager: UndoManager?,
        restore: @escaping () -> Void
    ) {
        tell(message, for: duration, actionTitle: "Undo", action: restore)
        self.undoManager = undoManager
        undoManager?.registerUndo(withTarget: self) { offer in
            MainActor.assumeIsolated { offer.undo() }
        }
    }

    /// Tells at the same place what was just done, when nobody needs to undo it.
    /// - Parameter action: Leads to it, for example with a button "Show".
    func tell(
        _ message: String,
        for duration: Duration = .seconds(10),
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) {
        close()
        self.message = message
        count += 1
        self.actionTitle = actionTitle
        self.action = action
        // This keeps the offer alive while it stands. The undo manager doesn't, and ⌘Z would crash without it.
        expiry = Task {
            try? await Task.sleep(for: duration)
            if !Task.isCancelled { close() }
        }
    }

    /// For VoiceOver: "3 keywords deleted. Undo is available for ten seconds."
    var spokenText: String? {
        guard let message, let actionTitle else { return message }
        let end = message.hasSuffix(".") ? "" : "."
        return "\(message)\(end) \(actionTitle) is available for ten seconds."
    }

    /// What the button does.
    func undo() {
        let action = action
        close()
        action?()
    }

    func close() {
        expiry?.cancel()
        expiry = nil
        undoManager?.removeAllActions(withTarget: self)
        undoManager = nil
        action = nil
        actionTitle = nil
        message = nil
    }
}

private struct UndoBar: ViewModifier {
    let offer: UndoOffer

    func body(content: Content) -> some View {
        content.overlayPreferenceValue(UndoBarInset.self, alignment: .bottom) { inset in
            if let message = offer.message {
                HStack(spacing: 12) {
                    Text(message)
                    if let actionTitle = offer.actionTitle {
                        Button(actionTitle, action: offer.undo)
                            .controlSize(.small)
                    }
                    Button("Close", systemImage: "xmark", action: offer.close)
                        .labelStyle(.iconOnly)
                        .imageScale(.small)
                        .foregroundStyle(.secondary)
                        .iconHitArea()
                        .buttonStyle(.plain)
                }
                .padding(.leading, 14)
                .padding(.trailing, 6)
                .padding(.vertical, 6)
                .background(.regularMaterial, in: .rect(cornerRadius: 10))
                .overlay {
                    RoundedRectangle(cornerRadius: 10).strokeBorder(.separator)
                }
                .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
                .padding(.bottom, 16 + inset)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .onChange(of: offer.count, initial: true) {
                    AccessibilityNotification.Announcement(offer.spokenText ?? message).post()
                }
            }
        }
        .animation(.easeOut(duration: 0.2), value: offer.message)
    }
}

private struct UndoBarInset: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

extension View {
    /// Shows at the bottom what was just deleted, with a button that brings it back.
    func undoBar(_ offer: UndoOffer) -> some View {
        modifier(UndoBar(offer: offer))
    }

    /// Keeps the undo bar above buttons at the bottom of a page.
    func undoBarInset(_ height: CGFloat) -> some View {
        preference(key: UndoBarInset.self, value: height)
    }
}
