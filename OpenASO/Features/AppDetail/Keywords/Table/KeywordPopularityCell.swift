import SwiftUI

struct KeywordPopularityCell: View {
    let row: KeywordWorkspaceRow
    /// Why there is no popularity, or an old one.
    let note: KeywordPopularityNote?
    let canRefresh: Bool
    let perform: (KeywordPopularityNote.Action) -> Void

    @State private var showsNote = false

    var body: some View {
        let popularity = row.displayedPopularityScore

        HStack(spacing: 0) {
            PopularityBar(value: popularity, reason: note?.text ?? "")

            if let note, note.hasSign {
                Button(note.text, systemImage: popularity == nil ? "info.circle" : "clock") { showsNote.toggle() }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.secondary)
                    .iconHitArea()
                    .buttonStyle(.plain)
                    .help(note.text)
                    .popover(isPresented: $showsNote, arrowEdge: .bottom) {
                        KeywordPopularityPopover(note: note, canRefresh: canRefresh) { action in
                            showsNote = false
                            perform(action)
                        }
                    }
                    .padding(.trailing, -4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // The table uses its cells again for other keywords.
        .onChange(of: row.id) { showsNote = false }
    }
}

private struct KeywordPopularityPopover: View {
    let note: KeywordPopularityNote
    let canRefresh: Bool
    let perform: (KeywordPopularityNote.Action) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(note.text)
                .fixedSize(horizontal: false, vertical: true)

            if let action = note.action {
                Button(action.title) { perform(action) }
                    .disabled(action == .refresh && !canRefresh)
            }
        }
        .padding(16)
        .frame(width: 280, alignment: .leading)
    }
}
