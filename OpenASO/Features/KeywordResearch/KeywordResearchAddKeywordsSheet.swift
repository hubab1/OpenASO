import SwiftUI

/// Adds many keywords at once, for one device and any number of countries.
struct KeywordResearchAddKeywordsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppServices.self) private var services

    let model: KeywordResearchProjectDetailModel

    @State private var text = ""
    @State private var notes = ""
    @State private var platform: AppPlatform
    @State private var countries: Set<String>
    @State private var isSaving = false
    @State private var error: ErrorText?
    /// The app of the project when it is in the sidebar. Suggestions are for it.
    @State private var app: AppDetailRefreshAppSnapshot?
    @State private var hasLookedForApp: Bool
    @FocusState private var isTypingKeywords: Bool

    init(model: KeywordResearchProjectDetailModel) {
        self.model = model
        _platform = State(initialValue: model.project.defaultPlatform)
        _countries = State(initialValue: [model.project.defaultStorefront])
        _hasLookedForApp = State(initialValue: model.project.bundleID == nil)
    }

    var body: some View {
        let plan = KeywordResearchKeywordsPlan(
            text: text, countries: countries, platform: platform, notes: notes, projectKeywords: model.keywords
        )

        VStack(alignment: .leading, spacing: 16) {
            SheetHeader(
                "Add Keywords to “\(model.project.name)”",
                subtitle: "One keyword per line, or separated by commas. Each one is checked in every country you select."
            )

            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    DevicePicker(selection: $platform)
                        .frame(height: 28)
                    KeywordListEditor(text: $text)
                        .focused($isTypingKeywords)
                    if let app {
                        suggestions(for: app, typedKeywords: plan.typedKeywords)
                    }
                    FormField("Note", help: "Optional. Saved with each new keyword.") {
                        TextField("Note", text: $notes, prompt: Text("Why these keywords could work"))
                    }
                    .padding(.top, 4)
                }
                CountryChecklist(selection: $countries, counts: model.countryCounts)
            }

            VStack(alignment: .leading, spacing: 8) {
                if let error {
                    MessageRow(error: error)
                }
                if let problem = plan.problem {
                    MessageRow(.needsYou, problem)
                } else if let keyword = plan.onlyExistingKeyword {
                    MessageRow(.info, existingText(for: keyword))
                } else {
                    Text(plan.summary ?? " ")
                        .monospacedDigit()
                }
            }

            SheetFooter {
                CancelButton()
                    .disabled(isSaving)
                if let keyword = plan.onlyExistingKeyword, let replacement = plan.noteReplacement {
                    mainButton(keyword.notes.isEmpty ? "Add Note" : "Replace Note") {
                        try await model.update(keyword, to: replacement)
                    }
                } else {
                    mainButton(plan.addTitle) { try await model.add(plan.newKeywords) }
                        .disabled(!plan.canAdd)
                }
            }
        }
        .padding(20)
        .frame(width: 720, height: app == nil && hasLookedForApp ? 540 : 640)
        .disabled(isSaving)
        .interactiveDismissDisabled(isSaving)
        .onAppear { isTypingKeywords = true }
        .task {
            app = await services.trackedApp(withBundleID: model.project.bundleID)
            hasLookedForApp = true
        }
    }

    private func suggestions(for app: AppDetailRefreshAppSnapshot, typedKeywords: Set<String>) -> some View {
        let projectKeywords = Set(model.keywords.map(\.queryKey))
        return KeywordSuggestionsView(
            app: app, countries: CountrySections.sorted(countries, counts: model.countryCounts.values), platform: platform,
            isListed: { suggestion, market in
                typedKeywords.contains(suggestion.id) || projectKeywords.contains(
                    KeywordQuery.makeQueryKey(term: suggestion.keyword, storefront: market.country, platform: market.platform)
                )
            }
        ) {
            text = KeywordList.adding($0, to: text)
        }
        .padding(.top, 4)
    }

    private func existingText(for keyword: KeywordResearchKeywordSnapshot) -> String {
        let country = StorefrontCatalog.country(keyword.storefront).name
        let text = "“\(keyword.term)” is already in this project for \(country), \(keyword.platform.displayName)."
        return keyword.notes.isEmpty ? text : "\(text) Its note is “\(keyword.notes)”."
    }

    private func mainButton(_ title: String, save: @escaping @MainActor () async throws -> Void) -> some View {
        KeywordResearchSaveButton(title: title) {
            isSaving = true
            error = nil
            Task {
                do {
                    try await save()
                    dismiss()
                } catch {
                    self.error = .research(error)
                }
                isSaving = false
            }
        }
    }
}

/// The main button of a form with a text box.
struct KeywordResearchSaveButton: View {
    let title: String
    let save: () -> Void

    var body: some View {
        Button(title, action: save)
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .background {
                // Return alone starts a new line in the text box.
                Button(title, action: save)
                    .keyboardShortcut(.return, modifiers: .command)
                    .hidden()
            }
    }
}
