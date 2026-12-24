import AppKit
import SwiftUI

extension View {
    /// Whether a sheet covers the window of this view, also one that another view shows.
    func readsWindowSheet(into hasSheet: Binding<Bool>) -> some View {
        background(WindowSheetReader { hasSheet.wrappedValue = $0 }.accessibilityHidden(true))
    }
}

private struct WindowSheetReader: NSViewRepresentable {
    let change: (Bool) -> Void

    func makeNSView(context: Context) -> WindowSheetReaderView { WindowSheetReaderView() }

    func updateNSView(_ view: WindowSheetReaderView, context: Context) {
        view.change = change
    }
}

private final class WindowSheetReaderView: NSView {
    var change: ((Bool) -> Void)?

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        let center = NotificationCenter.default
        center.removeObserver(self)
        guard let newWindow else { return }
        center.addObserver(
            self, selector: #selector(sheetBegins), name: NSWindow.willBeginSheetNotification, object: newWindow
        )
        center.addObserver(
            self, selector: #selector(sheetEnded), name: NSWindow.didEndSheetNotification, object: newWindow
        )
    }

    @objc private func sheetBegins() { change?(true) }

    @objc private func sheetEnded() { change?(false) }
}
