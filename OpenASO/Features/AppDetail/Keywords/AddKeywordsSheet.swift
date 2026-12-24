import SwiftUI

struct AddKeywordsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppServices.self) private var services

    let app: AppDetailRefreshAppSnapshot
    let workspace: KeywordWorkspaceModel
    let refresh: AppDetailRefreshModel

    @State private var keywordInput = ""
    @State private var selectedPlatform: AppPlatform
    @State private var selectedStorefrontCodes: Set<String>
    @State private var errorMessage: String?
    @State private var isSubmitting = false

    init(
        app: AppDetailRefreshAppSnapshot,
        workspace: KeywordWorkspaceModel,
        refresh: AppDetailRefreshModel,
        initialStorefront: StorefrontFilter = .all
    ) {
        self.app = app
        self.workspace = workspace
        self.refresh = refresh
        _selectedPlatform = State(initialValue: app.defaultPlatform)
        _selectedStorefrontCodes = State(initialValue: [Self.storefrontCode(for: initialStorefront)])
    }

    var body: some View {
        let isRefreshInProgress = refresh.isBusy(services)

        VStack(alignment: .leading, spacing: 18) {
            Text("Add Keywords")
                .font(.title2)
                .bold()

            Text("Paste one keyword per line or separate them with commas. Each keyword will be tracked for every selected country.")
                .foregroundStyle(.secondary)

            Picker("Device", selection: $selectedPlatform) {
                ForEach(AppPlatform.allCases) { platform in
                    Label(platform.displayName, systemImage: platform.keywordSheetSystemImage)
                        .tag(platform)
                }
            }
            .pickerStyle(.segmented)
            .disabled(isSubmitting)

            TextEditor(text: $keywordInput)
                .font(.body.monospaced())
                .frame(idealHeight: 180)
                .disabled(isSubmitting)
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.secondary.opacity(0.2))
                }

            Text("Countries")
                .font(.headline)

            AddKeywordsStorefrontList(
                workspace: workspace, platform: selectedPlatform, selection: $selectedStorefrontCodes
            )
            .disabled(isSubmitting)

            if let errorMessage {
                Text(errorMessage)
                    .foregroundStyle(.red)
            } else if isRefreshInProgress {
                Text("A refresh is running. Add Tracks will queue this change in the background and close this sheet.")
                    .foregroundStyle(.secondary)
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .disabled(isSubmitting)
                Button(isRefreshInProgress ? "Queue Add Tracks" : "Add Tracks", action: addTracks)
                    .disabled(isSubmitting)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(minWidth: 720, idealHeight: 720)
        .presentationSizing(.fitted)
        // Closing it would not stop the keywords from being added.
        .interactiveDismissDisabled(isSubmitting)
    }

    private func addTracks() {
        guard !isSubmitting else { return }
        let keywords = parsedKeywords
        guard !keywords.isEmpty else {
            errorMessage = "Enter at least one keyword."
            return
        }
        guard !selectedStorefrontCodes.isEmpty else {
            errorMessage = "Select at least one country."
            return
        }

        let request = KeywordAddRequest(
            app: app, keywords: keywords, storefrontCodes: selectedStorefrontCodes, platform: selectedPlatform
        )
        guard !refresh.isBusy(services) else {
            refresh.queue(request, services: services)
            dismiss()
            return
        }

        isSubmitting = true
        errorMessage = nil
        Task {
            do {
                if try await refresh.add(request, services: services) { return dismiss() }
                errorMessage = "All of those keyword and country combinations already exist."
            } catch {
                errorMessage = OpenASOError.map(error).localizedDescription
            }
            isSubmitting = false
        }
    }

    private var parsedKeywords: [String] {
        let separators = CharacterSet(charactersIn: ",\n")
        let parts = keywordInput
            .components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var seen = Set<String>()
        return parts.filter { keyword in
            let normalized = keyword.lowercased()
            let inserted = seen.insert(normalized).inserted
            return inserted
        }
    }

    private static func storefrontCode(for filter: StorefrontFilter) -> String {
        guard case .storefront(let code, _) = filter else { return "us" }
        let normalized = code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized.isEmpty ? "us" : normalized
    }
}

/// The countries with the most keywords on the chosen device come first.
private struct AddKeywordsStorefrontList: View {
    let workspace: KeywordWorkspaceModel
    let platform: AppPlatform
    @Binding var selection: Set<String>

    @State private var searchText = ""

    private var storefronts: [AddKeywordsStorefrontProjection.Candidate] {
        AddKeywordsStorefrontProjection.candidates(
            storefronts: StorefrontCatalog.definitions.map { ($0.code, $0.name, $0.title) },
            trackedStorefrontCodes: (workspace.rows ?? []).compactMap { row in
                row.track.platform == platform ? row.track.storefront : nil
            },
            searchText: searchText
        )
    }

    var body: some View {
        AddKeywordsStorefrontSearchField(storefrontSearchText: $searchText)

        List(storefronts) { storefront in
            AddKeywordsStorefrontRow(storefront: storefront, isSelected: $selection[contains: storefront.code])
        }
        .frame(idealHeight: 220)
    }
}

private struct AddKeywordsStorefrontRow: View {
    let storefront: AddKeywordsStorefrontProjection.Candidate
    @Binding var isSelected: Bool

    var body: some View {
        Toggle(isOn: $isSelected) {
            HStack {
                Text(storefront.title)
                Spacer()
                Text(storefront.keywordCount.formatted())
                    .font(.body.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private extension Set {
    subscript(contains element: Element) -> Bool {
        get { contains(element) }
        set {
            if newValue {
                insert(element)
            } else {
                remove(element)
            }
        }
    }
}

private extension AppPlatform {
    var keywordSheetSystemImage: String {
        switch self {
        case .iphone:
            return "iphone"
        case .ipad:
            return "ipad"
        case .mac:
            return "macbook"
        }
    }
}

private struct AddKeywordsStorefrontSearchField: View {
    @Binding var storefrontSearchText: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)

            TextField("Search countries", text: $storefrontSearchText)
                .textFieldStyle(.plain)

            if !storefrontSearchText.isEmpty {
                Button(action: clearSearch) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear Country Search")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(NSColor.controlBackgroundColor))
        }
    }

    private func clearSearch() {
        storefrontSearchText = ""
    }
}
