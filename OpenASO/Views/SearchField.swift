import SwiftUI

/// The search field of all pages, lists and popovers.
struct SearchField: View {
    let prompt: String
    @Binding var text: String
    var isFocused: FocusState<Bool>.Binding?

    @FocusState private var ownFocus: Bool

    init(_ prompt: String, text: Binding<String>, isFocused: FocusState<Bool>.Binding? = nil) {
        self.prompt = prompt
        _text = text
        self.isFocused = isFocused
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .focused(isFocused ?? $ownFocus)
                .onKeyPress(.escape) {
                    // With an empty field, Escape closes the popover or sheet around it.
                    guard !text.isEmpty else { return .ignored }
                    text = ""
                    return .handled
                }

            if !text.isEmpty {
                Button("Clear Search", systemImage: "xmark.circle.fill") { text = "" }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.secondary)
                    .buttonStyle(.plain)
                    .help("Clear Search")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .inputBox()
        .contentShape(.rect)
        .onTapGesture { (isFocused ?? $ownFocus).wrappedValue = true }
    }
}

extension View {
    /// The background and edge of everything people type in.
    func inputBox() -> some View {
        background(Color(nsColor: .textBackgroundColor))
            .clipShape(.rect(cornerRadius: 6))
            .inputEdge()
    }

    /// Only the edge, for a text field of the system. Its own edge can hardly be seen on white.
    nonisolated func inputEdge() -> some View {
        overlay {
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(Color(nsColor: .tertiaryLabelColor))
                .allowsHitTesting(false)
        }
    }
}
