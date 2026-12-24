import SwiftUI
import UniformTypeIdentifiers

/// One numbered step of "How to create your key".
struct KeyStep<Accessory: View>: View {
    private let number: Int
    private let text: String
    private let accessory: Accessory

    init(_ number: Int, _ text: String, @ViewBuilder accessory: () -> Accessory) {
        self.number = number
        self.text = text
        self.accessory = accessory()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(number.formatted())
                .fontWeight(.semibold)
                .foregroundStyle(.caption)
                .frame(width: SettingsDisclosureStyle.indent, alignment: .leading)
                .accessibilityLabel("Step \(number.formatted())")
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 0)
            accessory
                .padding(.leading, 12)
        }
    }
}

extension KeyStep where Accessory == EmptyView {
    init(_ number: Int, _ text: String) {
        self.init(number, text) { EmptyView() }
    }
}

/// Commands for Terminal, below the step that explains them.
struct CommandBox: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.subheadline.monospaced())
            .lineSpacing(3)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 6))
            .padding(.leading, SettingsDisclosureStyle.indent)
    }
}

/// Copies a text and says so for a moment.
struct CopyTextButton: View {
    let title: String
    let text: String

    @State private var hasCopied = false

    init(_ title: String, text: String) {
        self.title = title
        self.text = text
    }

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            AccessibilityNotification.Announcement("Copied").post()
            hasCopied = true
        } label: {
            // Both texts take part in the layout, so that the button keeps its width.
            ZStack {
                Text(title).opacity(hasCopied ? 0 : 1)
                Text("Copied").opacity(hasCopied ? 1 : 0)
            }
        }
        .accessibilityLabel(title)
        .task(id: hasCopied) {
            guard hasCopied else { return }
            try? await Task.sleep(for: .seconds(2))
            hasCopied = false
        }
    }
}

/// A text field with its name on top and a grey example inside.
struct SettingsTextField: View {
    private let name: String
    private let example: String
    private let help: String?
    private let isSecure: Bool
    @Binding private var text: String

    init(_ name: String, example: String, help: String? = nil, isSecure: Bool = false, text: Binding<String>) {
        self.name = name
        self.example = example
        self.help = help
        self.isSecure = isSecure
        _text = text
    }

    var body: some View {
        FormField(name, help: help) {
            // The title stays empty, because VoiceOver would read it in addition to the name from `FormField`.
            // The example is a plain string, because SwiftUI would turn an e-mail address into a blue link.
            if isSecure {
                SecureField("", text: $text, prompt: Text(verbatim: example))
            } else {
                TextField("", text: $text, prompt: Text(verbatim: example))
            }
        }
    }
}

/// Takes the text of a private key: pasted, dropped as a file or chosen in the Finder.
struct PrivateKeyField: View {
    let prompt: String
    @Binding var text: String
    /// Reports a file that contains no key, and nil once a file could be read.
    let showProblem: (ErrorText?) -> Void

    @State private var isChoosingFile = false
    @State private var isDropTarget = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text("Private Key")
                    .fontWeight(.medium)
                    .accessibilityHidden(true)
                Spacer()
                Button("Choose File…") { isChoosingFile = true }
                    .controlSize(.small)
            }
            TextBox("Private Key", prompt: prompt, text: $text)
                .frame(height: 57)
                .privacySensitive()
                .overlay {
                    if isDropTarget {
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(Color.accentColor, lineWidth: 2)
                    }
                }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            read(url)
            return true
        } isTargeted: {
            isDropTarget = $0
        }
        .fileImporter(isPresented: $isChoosingFile, allowedContentTypes: PrivateKeyFile.contentTypes) { result in
            if case .success(let url) = result { read(url) }
        }
        .onChange(of: text) { _, text in
            // A text box turns a dropped file into its path.
            if let url = PrivateKeyFile.url(from: text) { read(url) }
        }
    }

    private func read(_ url: URL) {
        do {
            text = try PrivateKeyFile.text(at: url)
            showProblem(nil)
        } catch {
            showProblem(PrivateKeyFile.problem(error, at: url))
        }
    }
}

/// The row of a key that is already saved. The key itself is never shown again.
struct SavedKeyRow: View {
    /// What happens when the key is removed.
    let removalTitle: String
    let removalMessage: String
    let isDisabled: Bool
    let replace: () -> Void
    let remove: () -> Void

    var body: some View {
        LabeledContent("Private key saved in Keychain") {
            HStack {
                Button("Replace…", action: replace)
                RemovalButton("Remove Key", question: removalTitle, message: removalMessage, remove: remove)
            }
        }
        .disabled(isDisabled)
    }
}

/// Removes something from the Keychain after a question.
struct RemovalButton: View {
    let title: String
    let question: String
    let message: String
    let remove: () -> Void

    @State private var asks = false

    init(_ title: String, question: String, message: String, remove: @escaping () -> Void) {
        self.title = title
        self.question = question
        self.message = message
        self.remove = remove
    }

    var body: some View {
        Button("\(title)…") { asks = true }
            .confirmationDialog(question, isPresented: $asks) {
                Button(title, role: .destructive, action: remove)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(message)
            }
    }
}

/// An ID that belongs to a saved key.
struct SavedIDRow: View {
    let name: String
    let value: String

    var body: some View {
        LabeledContent(name) {
            Text(value)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .help(value)
        }
    }
}

/// The end of a key form: what happens with the key, and the main button of the tab.
struct KeyFormButtons: View {
    let isChecking: Bool
    let canConnect: Bool
    /// Nil while there is no saved key to go back to.
    let cancel: (() -> Void)?
    let connect: () -> Void

    var body: some View {
        HStack {
            Text("Stays in your Keychain and is not shown again.")
                .captionText()
            Spacer()
            if isChecking {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Checking the key with Apple")
            }
            if let cancel {
                Button("Cancel", action: cancel)
                    .keyboardShortcut(.cancelAction)
                    .disabled(isChecking)
            }
            Button("Connect", action: connect)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(isChecking || !canConnect)
        }
    }
}
