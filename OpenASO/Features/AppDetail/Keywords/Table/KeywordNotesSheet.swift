import SwiftUI

struct KeywordNotesSheet: View {
    @Environment(\.dismiss) private var dismiss

    let row: KeywordWorkspaceRow
    let save: (String) -> Void

    @State private var notes: String
    @State private var savedNotes: String

    init(row: KeywordWorkspaceRow, save: @escaping (String) -> Void) {
        self.row = row
        self.save = save
        _notes = State(initialValue: row.track.notes)
        _savedNotes = State(initialValue: row.track.notes)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(row.track.term)
                    .font(.title3.weight(.semibold))
                Text(row.track.storefront.uppercased())
                    .font(.subheadline.monospaced())
                    .foregroundStyle(.secondary)
            }

            TextEditor(text: $notes)
                .font(.body)
                .frame(minWidth: 460, minHeight: 220)
                .scrollContentBackground(.hidden)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))

            HStack {
                Spacer()
                Button("Done") {
                    saveChanges()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 540)
        // The Escape key closes the sheet as well, and keeps the notes too.
        .onDisappear(perform: saveChanges)
    }

    private func saveChanges() {
        guard notes != savedNotes else { return }
        savedNotes = notes
        save(notes)
    }
}

#Preview("Notes Sheet") {
    KeywordTableNotesPreview()
}
