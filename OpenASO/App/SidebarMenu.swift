import AppKit
import SwiftUI

/// An entry of a right-click menu in the sidebar.
@MainActor
indirect enum SidebarMenuItem {
    /// - Parameter isOn: Draws a tick in front of the title.
    case action(String, folderColor: SidebarFolderColor? = nil, isOn: Bool = false, isEnabled: Bool = true, perform: () -> Void)
    case submenu(String, [SidebarMenuItem])
    case separator

    var menuItem: NSMenuItem {
        switch self {
        case .action(let title, let folderColor, let isOn, let isEnabled, let perform):
            let item = SidebarActionMenuItem(title: title, perform: perform)
            item.image = folderColor.flatMap(Self.folderImage)
            item.state = isOn ? .on : .off
            item.isEnabled = isEnabled
            return item
        case .submenu(let title, let items):
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            menu.autoenablesItems = false
            menu.items = items.map(\.menuItem)
            item.submenu = menu
            return item
        case .separator:
            return .separator()
        }
    }

    private static func folderImage(_ color: SidebarFolderColor) -> NSImage? {
        let image = NSImage(systemSymbolName: "folder.fill", accessibilityDescription: color.name)?
            .withSymbolConfiguration(.init(paletteColors: [NSColor(color.color)]))
        image?.isTemplate = false
        return image
    }
}

private final class SidebarActionMenuItem: NSMenuItem {
    private let perform: () -> Void

    init(title: String, perform: @escaping () -> Void) {
        self.perform = perform
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func run() {
        perform()
    }
}
