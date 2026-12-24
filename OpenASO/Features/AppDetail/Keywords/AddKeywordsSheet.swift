import SwiftUI

/// Tracks many keywords at once, for one device and any number of countries.
struct AddKeywordsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppServices.self) private var services
    @Environment(AppDetailOptions.self) private var options: AppDetailOptions?

    /// Only the first one counts: another app can open behind the sheet.
    @State private var model: AddKeywordsModel
    @State private var asksToDiscard = false
    @FocusState private var isTyping: Bool

    let refresh: AppDetailRefreshModel
    let didAdd: () -> Void

    init(
        app: AppDetailRefreshAppSnapshot,
        workspace: KeywordWorkspaceModel,
        refresh: AppDetailRefreshModel,
        initialKeywords: [String] = [],
        initialStorefrontCode: String? = nil,
        didAdd: @escaping () -> Void = {}
    ) {
        self.refresh = refresh
        self.didAdd = didAdd
        _model = State(initialValue: AddKeywordsModel(
            app: app, workspace: workspace, refresh: refresh, keywords: initialKeywords, country: initialStorefrontCode
        ))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            AddKeywordsHeader(app: model.app)

            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    DevicePicker(selection: $model.platform)
                        .frame(height: 28)
                    KeywordListEditor(text: $model.text)
                        .focused($isTyping)
                    AddKeywordsSuggestions(model: model)
                        .padding(.top, 4)
                }
                AddKeywordsCountries(model: model)
            }

            AddKeywordsStatus(model: model, refresh: refresh)
            AddKeywordsFooter(model: model, cancel: cancel, add: add)
        }
        .padding(20)
        .frame(width: 750, height: 640)
        .disabled(model.isSaving)
        .interactiveDismissDisabled()
        .onAppear { isTyping = true }
        .onChange(of: model.workspace.rows) { _, rows in model.update(rows: rows) }
        .confirmationDialog("Discard these keywords?", isPresented: $asksToDiscard) {
            Button("Discard Keywords", role: .destructive) { dismiss() }
            Button("Keep Editing", role: .cancel) {}
        } message: {
            Text("The \(DisplayText.count(model.plan.keywords.count, "keyword")) you typed won't be added.")
        }
    }

    private func cancel() {
        if model.asksBeforeClosing {
            asksToDiscard = true
        } else {
            dismiss()
        }
    }

    private func add() {
        Task {
            guard let added = await model.add(services: services) else { return }
            options?.show(added, ofApp: model.app.appStoreID)
            didAdd()
            dismiss()
        }
    }
}

extension AppDetailOptions {
    /// Makes sure that new keywords can be seen: the table selects them and scrolls to the first one.
    func show(_ added: [KeywordTrackSnapshot], ofApp appStoreID: Int64) {
        workspaceView = .keywords
        if let storefrontCode, !added.contains(where: { $0.storefront == storefrontCode }) {
            self.storefrontCode = nil
        }
        clearKeywordFilters()
        let table = keywordTable(for: appStoreID)
        table.selection = Set(added.map(\.identityKey))
        table.revealsSelection = true
    }
}

// MARK: - Parts

private struct AddKeywordsHeader: View {
    let app: AppDetailRefreshAppSnapshot

    var body: some View {
        HStack(spacing: 12) {
            AppIconView(appStoreID: app.appStoreID, size: 40)
            SheetHeader(
                "Add Keywords to \(DisplayText.shortAppName(app.name))",
                subtitle: "One keyword per line, or separated by commas. Each one is tracked in every country you select.",
                titleLineLimit: 1
            )
            .help(app.name)
        }
    }
}

private struct AddKeywordsSuggestions: View {
    let model: AddKeywordsModel

    var body: some View {
        let typedKeywords = model.plan.typedKeywords
        KeywordSuggestionsView(
            app: model.app, countries: model.plan.countries, platform: model.platform,
            isListed: { suggestion, _ in typedKeywords.contains(suggestion.id) }
        ) {
            model.text = KeywordList.adding($0, to: model.text)
        }
    }
}

private struct AddKeywordsCountries: View {
    @Bindable var model: AddKeywordsModel

    var body: some View {
        CountryChecklist(
            selection: $model.countries,
            counts: CountryCounts(title: "Keywords", values: model.tracked.counts(on: model.platform)),
            device: model.platform
        )
    }
}

/// Says what the button will do, or why nothing can be added.
private struct AddKeywordsStatus: View {
    @Environment(AppServices.self) private var services

    let model: AddKeywordsModel
    let refresh: AppDetailRefreshModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let failure = model.failure {
                MessageRow(error: failure)
            }
            if let problem = model.plan.lengthProblem {
                MessageRow(.needsYou, problem)
            } else {
                Text(text)
                    .monospacedDigit()
                    .foregroundStyle(model.plan.totalCount == 0 ? .secondary : .primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(minHeight: 34, alignment: .topLeading)
        .task(id: text) {
            // VoiceOver reads the line once the typing pauses.
            guard (try? await Task.sleep(for: .seconds(1))) != nil else { return }
            AccessibilityNotification.Announcement(text).post()
        }
    }

    private var text: String {
        guard model.plan.canAdd, refresh.isBusy(services) else { return model.plan.summary }
        return "\(model.plan.summary). Ranks are checked after the current refresh."
    }
}

private struct AddKeywordsFooter: View {
    let model: AddKeywordsModel
    let cancel: () -> Void
    let add: () -> Void

    var body: some View {
        SheetFooter {
            CancelButton(action: cancel)
            Button(model.plan.addTitle, action: add)
                .buttonStyle(.borderedProminent)
                // Return alone starts a new line in the editor.
                .keyboardShortcut(.return, modifiers: .command)
                .help("Add Keywords (⌘Return)")
                .disabled(!model.plan.canAdd)
        } leading: {
            if model.isSaving {
                DelayedProgressView(title: "Saving \(DisplayText.count(model.plan.newCount, "keyword"))…")
            }
        }
    }
}
