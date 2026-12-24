import SwiftUI

/// The apps that search terms can be added to as keywords.
struct AppleAdsKeywordTargets {
    /// The app that was open last. Nil when there are no apps yet.
    let main: TrackedApp?
    /// All other apps from A to Z.
    let others: [TrackedApp]
    let add: ([String], TrackedApp) -> Void
    let addApp: () -> Void

    @MainActor
    init(
        apps: [TrackedApp],
        openApp: TrackedApp?,
        add: @escaping ([String], TrackedApp) -> Void,
        addApp: @escaping () -> Void
    ) {
        let apps = apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let main = apps.first { $0.appStoreID == openApp?.appStoreID } ?? apps.first
        self.main = main
        others = apps.filter { $0.appStoreID != main?.appStoreID }
        self.add = add
        self.addApp = addApp
    }

    /// The items of the menu that opens with a right-click on search terms.
    @MainActor
    func menuItems(for terms: [String]) -> [RowTableMenuItem] {
        guard let main else {
            return [.action("Add App", perform: addApp)]
        }
        let title = terms.count == 1 ? "Add Keyword" : "Add \(terms.count.formatted()) Keywords"
        let addToMain = RowTableMenuItem.action("\(title) to \(DisplayText.shortAppName(main.name))…") { add(terms, main) }
        guard !others.isEmpty else { return [addToMain] }
        return [
            addToMain,
            .submenu("\(title) to Another App") {
                others.map { app in .action("\(app.name)…") { add(terms, app) } }
            }
        ]
    }
}

/// Adds the selected search terms to an app, below the list.
struct AppleAdsAddKeywordsBar: View {
    let model: AppleAdsPopularityModel
    let targets: AppleAdsKeywordTargets

    var body: some View {
        HStack(spacing: 12) {
            Text(selectionText)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Spacer(minLength: 0)
            if let app = targets.main {
                addButton(for: app)
                    .disabled(model.selection.isEmpty)
                    .help("Adds the selected search terms to \(app.name)")
            } else {
                Text("To add keywords, you need an app.")
                    .foregroundStyle(.secondary)
                Button("Add App", action: targets.addApp)
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 48)
    }

    private var selectionText: String {
        model.selection.isEmpty
            ? "Select search terms to add them as keywords"
            : "\(model.selection.count.formatted()) of \(model.rows.count.formatted()) selected"
    }

    @ViewBuilder
    private func addButton(for app: TrackedApp) -> some View {
        if targets.others.isEmpty {
            Button("Add Keywords…") { add(to: app) }
        } else {
            Menu("Add Keywords…") {
                Section("Add to") {
                    ForEach([app] + targets.others) { app in
                        Button("\(app.name)…") { add(to: app) }
                    }
                }
            } primaryAction: {
                add(to: app)
            }
            .menuStyle(.button)
            .fixedSize()
            .accessibilityLabel("Add Keywords")
        }
    }

    private func add(to app: TrackedApp) {
        targets.add(model.selectedRows.map(\.term), app)
    }
}
