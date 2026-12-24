import AppKit

/// Brings the menu bar up to date before a shortcut is looked up in it.
///
/// SwiftUI does that only when a menu opens. Until then the items of the page
/// on screen are disabled, or still act on the page that was open last time.
@MainActor
enum MenuBarShortcuts {
    private static var monitor: Any?

    static func keepUpToDate() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.modifierFlags.contains(.command) { updateMenus() }
            return event
        }
    }

    static func updateMenus() {
        for item in NSApp.mainMenu?.items ?? [] {
            guard let menu = item.submenu else { continue }
            menu.delegate?.menuNeedsUpdate?(menu)
        }
    }
}
