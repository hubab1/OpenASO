import SwiftUI

/// The search field of all pages, lists and popovers.
struct SearchField: View {
    let prompt: String
    let label: String
    @Binding var text: String
    let maximumLines: Int
    var isFocused: FocusState<Bool>.Binding?
    private var answersFind = false

    @FocusState private var ownFocus: Bool
    @Environment(\.isEnabled) private var isEnabled

    /// - Parameters:
    ///   - label: What VoiceOver calls the field, for a prompt that is only an example.
    ///   - maximumLines: How tall the field can get for a long text. With more than one line
    ///     it keeps the line breaks of a pasted list.
    init(
        _ prompt: String,
        label: String? = nil,
        text: Binding<String>,
        maximumLines: Int = 1,
        isFocused: FocusState<Bool>.Binding? = nil
    ) {
        self.prompt = prompt
        self.label = label ?? prompt
        _text = text
        self.maximumLines = maximumLines
        self.isFocused = isFocused
    }

    /// The command "Find" in the menu bar puts the cursor into this field.
    func answeringFind() -> SearchField {
        var field = self
        field.answersFind = true
        return field
    }

    private var allowsLines: Bool { maximumLines > 1 }
    private var focus: FocusState<Bool>.Binding { isFocused ?? $ownFocus }

    var body: some View {
        HStack(alignment: allowsLines ? .firstTextBaseline : .center, spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            TextField(prompt, text: $text, axis: allowsLines ? .vertical : .horizontal)
                .lineLimit(1 ... maximumLines)
                .textFieldStyle(.plain)
                .focused(focus)
                .onKeyPress(.escape) {
                    // With an empty field, Escape closes the popover or sheet around it.
                    guard !text.isEmpty else { return .ignored }
                    text = ""
                    return .handled
                }
                .accessibilityLabel(label)
                // A text that is too long would show the end of a hidden line above the others.
                // At the sides there has to be room, because macOS 15 draws the text a little wider while people type.
                .padding(.horizontal, 6)
                .clipped()
                .padding(.horizontal, -6)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { _ in prepareLines() }
                .onChange(of: focus.wrappedValue) { prepareLines(placesCursor: true) }

            if !text.isEmpty {
                Button("Clear Search", systemImage: "xmark.circle.fill") {
                    text = ""
                    // The next letters belong in the field, like in the search fields of macOS.
                    focus.wrappedValue = true
                }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.secondary)
                    .buttonStyle(.plain)
                    .help("Clear Search")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, allowsLines ? 6 : 0)
        .frame(height: allowsLines ? nil : 28)
        .inputBox()
        .opacity(isEnabled ? 1 : 0.5)
        .contentShape(.rect)
        .onTapGesture { focus.wrappedValue = true }
        .background {
            if answersFind, isEnabled {
                Color.clear.focusedSceneValue(\.findAction, FindAction { focus.wrappedValue = true })
            }
        }
    }

    /// Corrects the text view that AppKit lays over a field with several lines while people type in it.
    private func prepareLines(placesCursor: Bool = false) {
        guard allowsLines, focus.wrappedValue else { return }
        // It is there after this layout.
        Task {
            guard let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.isFieldEditor else { return }
            // All of the text is selected at first, also after a menu or popover was open. The next letter would
            // replace a long list.
            let length = editor.string.utf16.count
            if placesCursor, editor.selectedRange().length == length {
                editor.setSelectedRange(NSRange(location: length, length: 0))
            }
            // Before macOS 27 the lines keep the length they had when the field was wider or narrower.
            if #unavailable(macOS 27.0) {
                editor.textContainer?.size.width = editor.frame.width
            }
        }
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
