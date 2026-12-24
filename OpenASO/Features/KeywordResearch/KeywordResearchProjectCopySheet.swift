import SwiftUI

struct KeywordResearchCopyContext: Identifiable {
    let project: KeywordResearchProjectSnapshot

    var id: KeywordResearchProjectRevision { project.revision }
}

/// Copies keywords of a research project to an app in the sidebar. The project keeps them.
struct KeywordResearchProjectCopySheet: View {
    @State private var model: KeywordResearchProjectCopyModel

    private let reconcileProject: @MainActor (KeywordResearchProjectSnapshot) -> Bool

    init(
        model: KeywordResearchProjectCopyModel,
        reconcileProject: @escaping @MainActor (
            KeywordResearchProjectSnapshot
        ) -> Bool
    ) {
        _model = State(initialValue: model)
        self.reconcileProject = reconcileProject
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let result = model.result {
                CopiedKeywordsView(model: model, result: result)
            } else {
                CopyKeywordsView(model: model)
            }
        }
        .padding(20)
        .frame(width: 680, height: 560)
        .task(id: model.selectedAppStoreID) { await model.load() }
        .onChange(of: model.project) { _, project in
            _ = reconcileProject(project)
        }
        .interactiveDismissDisabled(model.isCopying)
    }
}

/// Which app gets the keywords, and which keywords it gets.
private struct CopyKeywordsView: View {
    @Bindable var model: KeywordResearchProjectCopyModel

    @State private var asksToConfirm = false
    @State private var isAddingApp = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let app = model.selectedApp {
                AppIconView(appStoreID: app.appStoreID, preferredIconURLString: app.iconURLString)
                    .accessibilityHidden(true)
            }
            SheetHeader(
                model.selectedApp.map { "Copy Keywords to \($0.shortName)" } ?? "Copy Keywords",
                subtitle: "From “\(model.project.name)”. The project keeps its keywords."
            )
        }

        if let apps = model.apps, apps.count > 1 {
            FormField("App") {
                AppMenu(apps: apps, selection: $model.selectedAppStoreID)
            }
            .disabled(model.isCopying)
        }

        message

        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        SheetFooter {
            if showsCopyButton {
                CancelButton()
                    .disabled(model.isCopying)
                Button(copyTitle) {
                    if model.otherAppName == nil {
                        copy()
                    } else {
                        asksToConfirm = true
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!model.canCopy)
            } else {
                CloseButton()
            }
        } leading: {
            if showsCopyButton, !model.newKeywords.isEmpty {
                Text("\(model.tickedCount.formatted()) of \(model.newKeywords.count.formatted()) selected")
                    .captionText()
            }
        }
        .confirmationDialog(
            "\(copyTitle) to \(model.selectedApp?.shortName ?? "")?",
            isPresented: $asksToConfirm
        ) {
            Button(copyTitle, action: copy)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(otherAppText)
        }
        .sheet(isPresented: $isAddingApp) {
            Task { await model.reloadApps() }
        } content: {
            // A new app opens in the main window. With a navigation of its own,
            // the sheet stays on this page, where the app is needed.
            AddAppSheet().environment(MainNavigation())
        }
    }

    // MARK: Messages

    @ViewBuilder
    private var message: some View {
        switch model.problem {
        case .appRemoved(let name):
            MessageRow(.needsYou, "\(name) was deleted from the sidebar in the meantime.")
        case .changedMeanwhile:
            MessageRow(.needsYou, "The project or the app changed in the meantime. Check the list, then copy again.")
        case .copyingFailed(let error):
            MessageRow(.failed, "The keywords couldn't be copied. Try again.", details: error.details ?? error.message)
        case .loadingFailed, .projectDeleted, nil:
            EmptyView()
        }
        if model.otherAppName != nil {
            MessageRow(.needsYou, otherAppText)
        }
        if model.hasOnlyExistingSelection, !model.newKeywords.isEmpty, let app = model.selectedApp {
            MessageRow(.info, "\(app.shortName) already has the keywords you selected in the project.")
        }
    }

    private var otherAppText: String {
        "This project belongs to another app: \(model.otherAppName ?? "")."
    }

    // MARK: List

    @ViewBuilder
    private var content: some View {
        if model.problem == .projectDeleted {
            ContentUnavailableView(
                "Project Deleted", systemImage: "trash",
                description: Text("“\(model.project.name)” was deleted in the meantime.")
            )
        } else if case .loadingFailed(let error) = model.problem {
            ContentUnavailableView {
                Label("Keywords Couldn't Be Loaded", systemImage: "exclamationmark.triangle")
            } description: {
                Text("Try again. If that doesn't help, quit OpenASO and open it again.")
                Text(error.details ?? error.message).captionText()
            } actions: {
                Button("Try Again") { Task { await model.load() } }
            }
        } else if let apps = model.apps, model.selectedApp == nil {
            if apps.isEmpty {
                ContentUnavailableView {
                    Label("No Apps Yet", systemImage: "square.stack.3d.up")
                } description: {
                    Text("Add your app first, then copy keywords to it.")
                } actions: {
                    Button("Add App") { isAddingApp = true }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
            } else {
                ContentUnavailableView(
                    "Choose an App", systemImage: "square.stack.3d.up",
                    description: Text("Then select the keywords to copy.")
                )
            }
        } else if let preview = model.preview, let app = model.selectedApp {
            if preview.items.isEmpty {
                ContentUnavailableView(
                    "No Keywords", systemImage: "character.magnify",
                    description: Text("This project has no keywords yet.")
                )
            } else if model.newKeywords.isEmpty {
                let keywords = preview.items.count == 1 ? "the keyword" : "all \(preview.items.count.formatted()) keywords"
                ContentUnavailableView(
                    "Nothing to Copy", systemImage: "checkmark.circle",
                    description: Text("\(app.shortName) already has \(keywords) of this project.")
                )
            } else {
                KeywordResearchCopyKeywordList(model: model, appName: app.shortName)
            }
        } else {
            DelayedProgressView(title: "Loading keywords…")
        }
    }

    // MARK: Copying

    /// Without anything to copy, now or after another choice, there is only "Close".
    private var showsCopyButton: Bool {
        if model.problem == .projectDeleted || model.apps?.isEmpty == true { return false }
        return model.preview == nil || !model.newKeywords.isEmpty
    }

    private var copyTitle: String {
        model.tickedCount == 0 ? "Copy Keywords" : "Copy \(DisplayText.count(model.tickedCount, "Keyword"))"
    }

    private func copy() {
        Task { await model.copy() }
    }
}

/// All apps in the sidebar as a pop-up menu.
private struct AppMenu: View {
    let apps: [KeywordResearchCopyTargetSnapshot]
    @Binding var selection: Int64?

    var body: some View {
        Picker("App", selection: $selection) {
            if selection == nil {
                Text("Choose an App").tag(Int64?.none)
            }
            ForEach(apps) { app in
                Text(title(of: app)).tag(Int64?.some(app.appStoreID))
            }
        }
        .fixedSize()
    }

    /// The same app for iPhone and Mac can be there twice with the same name.
    private func title(of app: KeywordResearchCopyTargetSnapshot) -> String {
        let isUnique = apps.count { $0.name == app.name } == 1
        return isUnique ? app.name : "\(app.name) (\(app.defaultPlatform.displayName))"
    }
}

/// Says what was copied while the ranks of these keywords load.
private struct CopiedKeywordsView: View {
    let model: KeywordResearchProjectCopyModel
    let result: KeywordResearchProjectCopyResult

    @Environment(MainNavigation.self) private var navigation
    @Environment(\.dismiss) private var dismiss

    private var resultText: String {
        "\(DisplayText.count(result.totalKeywordCount, "keyword")) added to \(result.target.shortName)."
    }

    private var rankCheckText: String {
        switch model.rankCheck {
        case .running:
            return "Ranks are loading."
        case .finished:
            return "Ranks are loaded."
        case .failed(let count, let error):
            let ranks = count == result.totalKeywordCount
                ? "The ranks"
                : "\(count.formatted()) of \(DisplayText.count(result.totalKeywordCount, "rank"))"
            return "\(ranks) couldn't be loaded. \(error.message)"
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            AppIconView(
                appStoreID: result.target.appStoreID,
                preferredIconURLString: result.target.iconURLString,
                size: 64, cornerRadius: 14
            )
            .accessibilityHidden(true)
            Text(resultText)
                .font(.title2.bold())
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            // The height keeps the text in place when the ranks are loaded.
            VStack(spacing: 8) { rankCheck }
                .frame(minHeight: 40, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { announce("\(resultText) \(rankCheckText)") }
        .onChange(of: model.rankCheck) { announce(rankCheckText) }

        SheetFooter {
            CloseButton()
            Button("Show \(result.target.shortName)") {
                navigation.openApp(withID: result.target.appStoreID)
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
        }
    }

    @ViewBuilder
    private var rankCheck: some View {
        switch model.rankCheck {
        case .running:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(rankCheckText)
            }
            Text("You can close this window. The check goes on.").captionText()
        case .finished:
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.positive)
                    .accessibilityHidden(true)
                Text(rankCheckText)
            }
        case .failed(_, let error):
            MessageRow(.failed, rankCheckText, details: error.details, action: .tryAgain { model.checkRanks() })
                .frame(maxWidth: 440)
        }
    }

    private func announce(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }
}
