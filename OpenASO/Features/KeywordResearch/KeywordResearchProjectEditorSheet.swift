import SwiftUI

struct ProjectEditorContext: Identifiable {
    let id: UUID
    let project: KeywordResearchProjectSnapshot?
    let initialDraft: KeywordResearchProjectDraft

    static func create() -> Self {
        let draft = KeywordResearchProjectDraft()
        return Self(id: draft.id, project: nil, initialDraft: draft)
    }

    static func edit(_ project: KeywordResearchProjectSnapshot) -> Self {
        Self(
            id: project.id,
            project: project,
            initialDraft: KeywordResearchProjectDraft(project: project)
        )
    }
}

struct ProjectEditorOutcome: Sendable {
    let project: KeywordResearchProjectSnapshot?
    let error: KeywordResearchErrorPresentation?
}

/// Creates or changes a research project. Its app name and "Refresh daily" are
/// no part of the project in the database, so the form saves them by itself.
struct KeywordResearchProjectEditorSheet: View {
    private enum Field {
        case name
        case bundleID
        case notes
    }

    @Environment(AppServices.self) private var services
    @Environment(\.dismiss) private var dismiss

    private let context: ProjectEditorContext
    private let save: @MainActor (
        _ context: ProjectEditorContext,
        _ draft: KeywordResearchProjectDraft
    ) async -> ProjectEditorOutcome

    @State private var draft: KeywordResearchProjectDraft
    @State private var appName = ""
    @State private var refreshesDaily = false
    /// Fields show their errors after the first attempt to save.
    @State private var showsProblems = false
    @State private var isSaving = false
    @State private var error: KeywordResearchErrorPresentation?
    @FocusState private var focusedField: Field?

    init(
        context: ProjectEditorContext,
        storefronts _: [BundledStorefront] = [],
        save: @escaping @MainActor (
            _ context: ProjectEditorContext,
            _ draft: KeywordResearchProjectDraft
        ) async -> ProjectEditorOutcome
    ) {
        self.context = context
        self.save = save
        _draft = State(initialValue: context.initialDraft)
    }

    private var problems: KeywordResearchProjectFormProblems? {
        showsProblems ? KeywordResearchProjectFormProblems(draft) : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            SheetHeader(
                context.project == nil ? "New Project" : "Edit Project",
                subtitle: context.project == nil ? "Collect keywords and compare them before you track them." : nil
            )

            FormField("Name", error: problems?.name) {
                TextField("Name", text: $draft.name, prompt: Text("Next release"))
                    .focused($focusedField, equals: .name)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top, spacing: 20) {
                    FormField("App Name") {
                        TextField("App Name", text: $appName, prompt: Text("Granola"))
                    }
                    FormField("Bundle ID", error: problems?.bundleID) {
                        TextField("Bundle ID", text: $draft.bundleID, prompt: Text("com.example.app"))
                            .focused($focusedField, equals: .bundleID)
                    }
                }
                Text("Optional. This app is selected when you copy the keywords.")
                    .captionText()
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top, spacing: 20) {
                    FormField("Default Country") {
                        CountryPicker(selection: $draft.defaultStorefront)
                            .accessibilityLabel("Default Country")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    FormField("Device") {
                        DevicePicker(selection: $draft.defaultPlatform)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Text("New keywords start with this country and device.")
                    .captionText()
            }

            FormField("Notes", error: problems?.notes) {
                TextBox("Notes", prompt: "What the project is for", text: $draft.notes)
                    .focused($focusedField, equals: .notes)
                    .frame(height: 72)
            }

            RefreshDailySwitch(isOn: $refreshesDaily)

            if let error {
                MessageRow(.failed, [error.message, error.recoverySuggestion].compactMap(\.self).joined(separator: " "))
            }

            SheetFooter {
                CancelButton()
                Button(context.project == nil ? "Create Project" : "Save", action: submit)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .disabled(isSaving)
        }
        .padding(20)
        .frame(width: 520)
        .onAppear {
            appName = services.keywordResearchProjectSettings.appName(for: context.id)
            refreshesDaily = services.keywordResearchProjectSettings.dailyRefreshProjectIDs.contains(context.id)
            focusedField = .name
        }
        .interactiveDismissDisabled(isSaving)
    }

    private func submit() {
        guard !isSaving else { return }
        showsProblems = true
        error = nil
        if let problems, !problems.isEmpty {
            focusedField = problems.name != nil ? .name : problems.bundleID != nil ? .bundleID : .notes
            return
        }

        isSaving = true
        Task {
            let outcome = await save(context, draft)
            isSaving = false
            if let project = outcome.project {
                services.keywordResearchProjectSettings.setAppName(appName, for: project.id)
                services.keywordResearchProjectSettings.setRefreshesDaily(refreshesDaily, for: project.id)
                dismiss()
            } else {
                error = outcome.error ?? .presenting(OpenASOError.unexpectedResponse)
            }
        }
    }
}

/// Lets the daily refresh check the keywords of the project, too.
private struct RefreshDailySwitch: View {
    @Binding var isOn: Bool

    @Environment(AppServices.self) private var services
    @Environment(\.openSettings) private var openSettings

    private let help = "Checks the ranks and popularity of all its keywords once a day."

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: $isOn) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Refresh daily")
                        .fontWeight(.medium)
                    Text(help)
                        .captionText()
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHidden(true)
            }
            .toggleStyle(.switch)
            .accessibilityLabel("Refresh daily")
            .accessibilityHint(help)

            if isOn, !services.settingsStore.isAutomaticRefreshEnabled {
                MessageRow(.needsYou, "The daily refresh is off in Settings.", action: .init("Open Settings…") {
                    services.settingsStore.requestSettingsFocus(.dailyRefresh)
                    openSettings()
                })
            }
        }
    }
}
