import SwiftUI

/// Lets people take back a deletion for ten seconds, with the button or with ⌘Z.
@MainActor
@Observable
final class UndoOffer {
    private(set) var message: String?

    @ObservationIgnored private var restore: (() -> Void)?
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
        close()
        self.message = message
        self.restore = restore
        self.undoManager = undoManager
        undoManager?.registerUndo(withTarget: self) { offer in
            MainActor.assumeIsolated { offer.undo() }
        }
        expiry = Task { [weak self] in
            try? await Task.sleep(for: duration)
            if !Task.isCancelled { self?.close() }
        }
    }

    func undo() {
        let restore = restore
        close()
        restore?()
    }

    func close() {
        expiry?.cancel()
        expiry = nil
        undoManager?.removeAllActions(withTarget: self)
        undoManager = nil
        restore = nil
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
                    Button("Undo", action: offer.undo)
                        .controlSize(.small)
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
                .onChange(of: message, initial: true) {
                    AccessibilityNotification.Announcement("\(message). Undo is available for ten seconds.").post()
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
