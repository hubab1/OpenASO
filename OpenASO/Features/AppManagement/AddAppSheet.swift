import SwiftData
import SwiftUI

/// Finds an app in the App Store and adds it to the sidebar.
struct AddAppSheet: View {
    @Environment(AppServices.self) private var services

    var body: some View {
        AddAppContent(services: services)
    }
}

private struct AddAppContent: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(MainNavigation.self) private var navigation

    private let services: AppServices
    private let trackedApps: TrackedAppsReader

    @State private var model: AppSearchModel
    @State private var keywordCounts: CountryCounts?
    @State private var isAdding = false
    @State private var failure: AddFailure?
    @FocusState private var isSearchFocused: Bool

    /// An app that could not be saved, and the search that found it.
    private struct AddFailure {
        let app: ResolvedApp
        let search: AppSearch
        let error: ErrorText
    }

    init(services: AppServices) {
        self.services = services
        let trackedApps = TrackedAppsReader(store: services.backgroundModelStore)
        self.trackedApps = trackedApps
        _model = State(initialValue: AppSearchModel(resolver: services.appResolver, trackedIDs: trackedApps.appStoreIDs))
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                SheetHeader("Add App")
                searchControls
            }
            .padding([.horizontal, .top], AddAppLayout.margin)
            .padding(.bottom, 20)

            Divider()
            if let failure {
                MessageRow(error: failure.error, action: .tryAgain { add(failure.app, foundBy: failure.search) }) {
                    self.failure = nil
                }
                .padding(.horizontal, AddAppLayout.margin)
                .padding(.vertical, 12)
                Divider()
            }
            AddAppResultsView(model: model, add: add, show: show)
                .frame(maxHeight: .infinity)
            Divider()

            SheetFooter {
                AddAppButton("Close", shortcut: .cancelAction) { dismiss() }
            } leading: {
                if model.status == .finished, let results = model.results, !results.apps.isEmpty {
                    Text(results.summary).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, AddAppLayout.margin)
            .frame(height: 60)
        }
        .frame(width: AddAppLayout.width, height: 540)
        .task { keywordCounts = await trackedApps.keywordCounts() }
        .onAppear { isSearchFocused = true }
        .onDisappear { model.cancel() }
        .onChange(of: model.status) { announce(statusText) }
        .onChange(of: model.highlightedID) { announce(model.highlightedApp?.name) }
    }

    private var searchControls: some View {
        VStack(spacing: 12) {
            HStack {
                DevicePicker(selection: $model.device)
                Spacer()
                CountryPicker(selection: $model.countryCode, counts: keywordCounts)
            }

            HStack(spacing: 8) {
                SearchField("App name or App Store link", text: $model.text, isFocused: $isSearchFocused)
                    .onKeyPress(.downArrow) { move(model.highlightNext) }
                    .onKeyPress(.upArrow) { move(model.highlightPrevious) }
                    .onSubmit(submit)
                AddAppButton(
                    "Search", shortcut: model.highlightedID == nil ? .defaultAction : nil, isBesideField: true,
                    action: model.search
                )
                .disabled(!model.canSearch)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func move(_ highlight: () -> Bool) -> KeyPress.Result {
        // Input methods, such as the Japanese one, need the arrow keys while a word is being typed.
        let editor = NSApp.keyWindow?.firstResponder as? NSTextView
        return editor?.hasMarkedText() != true && highlight() ? .handled : .ignored
    }

    /// Return presses the purple button. When the highlighted app is scrolled out of view, the list
    /// has no button for it, and Return ends up here.
    private func submit() {
        if let app = model.highlightedApp, let search = model.results?.search {
            // An app that is in the sidebar already is only shown.
            add(app, foundBy: search)
        } else {
            model.search()
        }
    }

    private func add(_ app: ResolvedApp, foundBy search: AppSearch) {
        guard !isAdding else { return }
        isAdding = true
        Task {
            defer { isAdding = false }
            do {
                try await AppAdder(services: services).add(
                    app, storefrontCode: search.countryCode, device: search.device(of: app), source: search.source
                )
                show(app)
            } catch {
                failure = AddFailure(
                    app: app,
                    search: search,
                    error: ErrorText("“\(app.name)” wasn't added. Try again.", details: error.localizedDescription)
                )
            }
        }
    }

    private func show(_ app: ResolvedApp) {
        navigation.openApp(withID: app.appStoreID)
        dismiss()
    }

    /// What VoiceOver says about a search. An error row speaks for itself.
    private var statusText: String? {
        switch model.status {
        case .searching: "Searching"
        case .finished: model.results.map { $0.apps.isEmpty ? NoAppsText($0.search).title : $0.summary }
        case .unsupported(let link): link.message
        case .idle, .failed: nil
        }
    }

    /// Tells VoiceOver what changes in the list, because the focus stays in the search field.
    private func announce(_ text: String?) {
        if let text {
            AccessibilityNotification.Announcement(text).post()
        }
    }
}

enum AddAppLayout {
    static let width: CGFloat = 720
    static let margin: CGFloat = 24
    static let iconSize: CGFloat = 40
    static let iconSpacing: CGFloat = 12
}

/// The buttons of the sheet stand below each other and have the same width. The one that
/// Return presses is purple: "Search", or the button of the app that the arrow keys lead to.
struct AddAppButton: View {
    private let title: String
    private let shortcut: KeyboardShortcut?
    private let isBesideField: Bool
    private let action: () -> Void

    /// - Parameter isBesideField: Makes the button as high as the search field.
    init(
        _ title: String, shortcut: KeyboardShortcut? = nil, isBesideField: Bool = false, action: @escaping () -> Void
    ) {
        self.title = title
        self.shortcut = shortcut
        self.isBesideField = isBesideField
        self.action = action
    }

    var body: some View {
        let button = Button(action: action) {
            Text(title).frame(minWidth: 47, maxHeight: isBesideField ? .infinity : nil)
        }
        .keyboardShortcut(shortcut)
        .controlSize(isBesideField ? sizeBesideField : .regular)
        if shortcut == .defaultAction {
            button.buttonStyle(.borderedProminent)
        } else {
            button.buttonStyle(.bordered)
        }
    }

    /// Before macOS 26 the control size alone decides how high a button is.
    private var sizeBesideField: ControlSize {
        if #available(macOS 26, *) { .regular } else { .large }
    }
}

#Preview("Add App") {
    AddAppSheet()
        .openASOPreviewEnvironment(OpenASOPreviewContainer { _ in })
}
