import SwiftUI

/// Room for a person to write down what they did for a keyword.
struct KeywordNotesSheet: View {
    let row: KeywordWorkspaceRow
    /// Throws when the notes could not be saved. The sheet then stays open with the text.
    let save: (String) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var notes: String
    @State private var isSaving = false
    @State private var error: ErrorText?
    @FocusState private var isEditing: Bool

    init(row: KeywordWorkspaceRow, save: @escaping (String) async throws -> Void) {
        self.row = row
        self.save = save
        _notes = State(initialValue: row.track.notes)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            KeywordSheetHeader(
                "Notes", keyword: row.track.term, country: row.track.storefront, platform: row.track.platform
            )

            TextBox("Notes", prompt: "What did you change, and when?", text: $notes)
                .focused($isEditing)
                .frame(height: 220)
                .disabled(isSaving)

            if let error {
                MessageRow(.failed, "Your notes were not saved. Try again.", details: error.details ?? error.message)
            }

            SheetFooter {
                CancelButton { .notes(notes, saved: row.track.notes) }
                Button("Save", action: submit)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .disabled(isSaving)
            .background {
                // Return starts a new line in the text box.
                Button("Save", action: submit)
                    .keyboardShortcut(.return, modifiers: .command)
                    .hidden()
            }
        }
        .padding(20)
        .frame(width: 540)
        .interactiveDismissDisabled()
        .onAppear { isEditing = true }
    }

    private func submit() {
        guard !isSaving else { return }
        let text = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text != row.track.notes else {
            dismiss()
            return
        }
        isSaving = true
        error = nil
        Task {
            do {
                try await save(text)
                dismiss()
            } catch {
                self.error = ErrorText(error)
                isSaving = false
                isEditing = true
            }
        }
    }
}

#Preview("Notes Sheet") {
    KeywordTableNotesPreview()
}
