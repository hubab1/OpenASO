import SwiftUI

/// A form field with its name on top and, if needed, a line of help below.
///
/// The control keeps its own label for VoiceOver:
///
///     FormField("Issuer ID") {
///         TextField("Issuer ID", text: $issuerID, prompt: Text("57246542-96fe-…"))
///     }
struct FormField<Content: View>: View {
    private let name: String
    private let help: String?
    private let content: Content

    init(_ name: String, help: String? = nil, @ViewBuilder content: () -> Content) {
        self.name = name
        self.help = help
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name)
                .fontWeight(.medium)
                .accessibilityHidden(true)
            content
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel(name)
            if let help {
                Text(help)
                    .captionText()
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A box for several lines of text, with a grey example while it is empty.
struct TextBox: View {
    let name: String
    let prompt: String
    @Binding var text: String

    /// - Parameter name: What VoiceOver calls the box.
    init(_ name: String, prompt: String = "", text: Binding<String>) {
        self.name = name
        self.prompt = prompt
        _text = text
    }

    var body: some View {
        TextEditor(text: $text)
            .font(.body)
            .scrollContentBackground(.hidden)
            .padding(.horizontal, 4)
            .padding(.vertical, 8)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(prompt)
                        .foregroundStyle(.placeholder)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .inputBox()
            .accessibilityLabel(name)
            .onKeyPress(keys: [.tab, KeyEquivalent("\u{19}")]) { press in
                // Tab goes to the next field, as in all other fields of a form.
                if press.modifiers.contains(.shift) {
                    NSApp.keyWindow?.selectPreviousKeyView(nil)
                } else {
                    NSApp.keyWindow?.selectNextKeyView(nil)
                }
                return .handled
            }
    }
}
