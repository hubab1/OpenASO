import AppKit
import SwiftUI

/// A command or a piece of a settings file, with a button that copies it.
struct MCPCopyBox: View {
    /// What VoiceOver calls the button.
    let copyName: String
    let text: String
    /// Is copying this the main action of the sheet?
    var isMain = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(text)
                .font(.system(size: 12, design: .monospaced))
                .lineSpacing(3)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 4)
            if isMain {
                CopyButton(name: copyName, text: text)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    // Return can run an older copy of this button, so another text needs another button.
                    .id(text)
            } else {
                CopyButton(name: copyName, text: text)
            }
        }
        .padding(.leading, 12)
        .padding([.vertical, .trailing], 8)
        .background(Color.primary.opacity(0.045), in: .rect(cornerRadius: 8))
    }
}

/// Copies a text and says "Copied" for a moment.
struct CopyButton: View {
    /// What VoiceOver calls the button, because there can be several on a page.
    let name: String
    let text: String

    @State private var copiedText: String?

    private var isCopied: Bool { copiedText == text }

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copiedText = text
            AccessibilityNotification.Announcement("Copied").post()
        } label: {
            // The longer word always takes its space, so that the button keeps its width.
            Text("Copied")
                .hidden()
                .overlay { Text(isCopied ? "Copied" : "Copy") }
        }
        .accessibilityLabel(isCopied ? "Copied" : name)
        .task(id: copiedText) {
            guard copiedText != nil else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { copiedText = nil }
        }
    }
}
