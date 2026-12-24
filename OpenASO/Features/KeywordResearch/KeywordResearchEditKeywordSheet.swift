import SwiftUI

/// Changes one keyword of a project.
struct KeywordResearchEditKeywordSheet: View {
    @Environment(\.dismiss) private var dismiss

    let keyword: KeywordResearchKeywordSnapshot
    let model: KeywordResearchProjectDetailModel

    @State private var draft: KeywordResearchKeywordDraft
    @State private var isSaving = false
    @State private var error: ErrorText?

    init(keyword: KeywordResearchKeywordSnapshot, model: KeywordResearchProjectDetailModel) {
        self.keyword = keyword
        self.model = model
        _draft = State(initialValue: KeywordResearchKeywordDraft(
            term: keyword.term, storefront: keyword.storefront, platform: keyword.platform, notes: keyword.notes
        ))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetHeader("Edit Keyword")

            FormField("Keyword") {
                TextField("Keyword", text: $draft.term, prompt: Text("meeting notes"))
            }
            HStack(alignment: .top, spacing: 20) {
                FormField("Country") {
                    CountryPicker(selection: $draft.storefront)
                }
                FormField("Device") {
                    DevicePicker(selection: $draft.platform)
                }
            }
            FormField("Note") {
                TextBox("Note", prompt: "Why this keyword could work", text: $draft.notes)
                    .frame(height: 88)
            }

            message

            SheetFooter {
                CancelButton()
                Button("Save", action: save)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
        }
        .padding(20)
        .frame(width: 440)
        .disabled(isSaving)
        .interactiveDismissDisabled(isSaving)
    }

    @ViewBuilder
    private var message: some View {
        if let error {
            MessageRow(error: error)
        } else if isDuplicate {
            MessageRow(.needsYou, "This keyword is already in the project for the same country and device.")
        }
    }

    private var isDuplicate: Bool {
        let queryKey = draft.queryKey
        return queryKey != keyword.queryKey && model.keywords.contains { $0.queryKey == queryKey }
    }

    private var canSave: Bool {
        !draft.term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isDuplicate
    }

    private func save() {
        isSaving = true
        error = nil
        Task {
            do {
                try await model.update(keyword, to: draft)
                dismiss()
            } catch {
                self.error = .research(error)
            }
            isSaving = false
        }
    }
}
