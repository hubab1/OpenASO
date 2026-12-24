import AppKit
import SwiftUI

extension View {
    /// Runs the action once the view was on the screen for a second. A window that is hidden, minimized or
    /// completely covered does not count.
    func onSeen(perform action: @escaping () -> Void) -> some View {
        background(SeenObserver(action: action))
    }
}

private struct SeenObserver: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> SeenObserverView {
        SeenObserverView(action: action)
    }

    func updateNSView(_ view: SeenObserverView, context: Context) {
        view.action = action
    }
}

final class SeenObserverView: NSView {
    var action: () -> Void
    private let duration: Duration
    private var countdown: Task<Void, Never>?

    init(duration: Duration = .seconds(1), action: @escaping () -> Void) {
        self.duration = duration
        self.action = action
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        let name = NSWindow.didChangeOcclusionStateNotification
        center.removeObserver(self, name: name, object: nil)
        if let window {
            center.addObserver(self, selector: #selector(restartCountdown), name: name, object: window)
        }
        restartCountdown()
    }

    @objc private func restartCountdown() {
        countdown?.cancel()
        guard let window, window.occlusionState.contains(.visible) else { return }
        countdown = Task { [weak self, duration] in
            try? await Task.sleep(for: duration)
            if !Task.isCancelled { self?.action() }
        }
    }
}
