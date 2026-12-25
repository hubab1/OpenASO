import AppKit
import SwiftData
import SwiftUI

/// The apps that belong to the ad account, with a way to follow them in OpenASO.
struct AppleAdsOwnedAppsView: View {
    @Environment(AppServices.self) private var services
    @Environment(MainNavigation.self) private var navigation
    @Query private var trackedApps: [TrackedApp]

    @Bindable var model: AppleAdsOwnedAppsModel

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                SearchField("Search apps by name, developer or ID", text: $model.searchText)
                    .answeringFind()
                    .disabled(model.apps?.isEmpty ?? true)
                messages
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if let apps = model.apps, !apps.isEmpty {
                Divider()
                footer(for: apps)
            }
        }
    }

    @ViewBuilder
    private var messages: some View {
        if model.apps != nil, let failure = model.request.failure {
            AppleAdsFailureRow(failure: failure, tryAgain: model.load)
        }
        if let failedApp = model.failedApp {
            MessageRow(
                error: failedApp.text, action: .tryAgain { open(failedApp.app) }, close: model.closeFailedApp
            )
        }
    }

    @ViewBuilder
    private var content: some View {
        if let apps = model.apps {
            if apps.isEmpty {
                ContentUnavailableView {
                    Label("No Apps", systemImage: "app.dashed")
                } description: {
                    Text("Apps that belong to this ad account appear here.")
                }
            } else if model.rows.isEmpty {
                ContentUnavailableView {
                    Label("No Matching Apps", systemImage: "magnifyingglass")
                } description: {
                    Text("No app matches “\(model.searchText)”.")
                } actions: {
                    Button("Show All Apps") { model.searchText = "" }
                }
            } else {
                AppleAdsOwnedAppsTable(
                    model: model, trackedIDs: Set(trackedApps.map(\.appStoreID)), open: open
                )
            }
        } else if let failure = model.request.failure {
            AppleAdsFailureView(title: "Your Apps Could Not Be Loaded", failure: failure, tryAgain: model.load)
        } else {
            DelayedProgressView(title: "Loading your apps…")
        }
    }

    private func footer(for apps: [AppleAdsPromotedApp]) -> some View {
        HStack(spacing: 12) {
            Text(model.countText)
                .monospacedDigit()
            Spacer(minLength: 0)
            CheckedAgeText(date: model.loadedAt)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 20)
        .frame(height: 48)
    }

    /// Opens an app that is in the sidebar already. Any other one is added first.
    private func open(_ app: AppleAdsPromotedApp) {
        if trackedApps.contains(where: { $0.appStoreID == app.adamId }) {
            navigation.openApp(withID: app.adamId)
            return
        }
        model.add(app) { resolvedApp, countryCode in
            try await AppAdder(services: services)
                .add(resolvedApp, storefrontCode: countryCode, source: "apple_ads")
            // The person may have gone to another page in the meantime.
            if navigation.page == .appleAds { navigation.openApp(withID: app.adamId) }
        }
    }
}

private struct AppleAdsOwnedAppsTable: View {
    @Environment(AppServices.self) private var services
    @Environment(\.modelContext) private var modelContext

    @Bindable var model: AppleAdsOwnedAppsModel
    let trackedIDs: Set<Int64>
    let open: (AppleAdsPromotedApp) -> Void

    private struct CellState: Equatable {
        let trackedIDs: Set<Int64>
        let addingIDs: Set<Int64>
    }

    var body: some View {
        let state = CellState(trackedIDs: trackedIDs, addingIDs: model.addingIDs)

        RowTable(
            model.rows,
            columns: Self.columns,
            selection: $model.selection,
            sortOrder: $model.sortOrder,
            rowHeight: 52,
            cellState: state,
            menu: menuItems,
            perform: open
        ) { app, open in
            AppleAdsOwnedAppLabel(app: app)
                // Cells don't inherit these, and the icon needs them.
                .environment(services)
                .environment(\.modelContext, modelContext)
            Text(verbatim: String(app.adamId))
                .monospacedDigit()
            AppleAdsOwnedAppButton(
                app: app,
                isTracked: state.trackedIDs.contains(app.adamId),
                isAdding: state.addingIDs.contains(app.adamId)
            ) { open(app) }
        }
        .onOpen { apps in
            if let app = apps.first, apps.count == 1 { open(app) }
        }
        .copying { apps in
            apps.map { "\($0.appName)\t\($0.developerName)\t\($0.adamId)" }.joined(separator: "\n")
        }
        .named("Apps")
        .rowLabel { "\($0.appName), \(trackedIDs.contains($0.adamId) ? "in OpenASO" : "not in OpenASO")" }
    }

    /// The ideal widths fit into the smallest window. The table only makes columns wider by itself.
    private static let columns = [
        RowTableColumn<AppleAdsPromotedApp>(
            "App", sortedBy: KeyPathComparator(\.appName, comparator: .localizedStandard), min: 220, ideal: 340
        ),
        RowTableColumn("App Store ID", sortedBy: KeyPathComparator(\.adamId), min: 100, ideal: 100, max: 180),
        RowTableColumn("", min: 90, ideal: 100, max: 100, alignment: .trailing, help: "Open or add")
    ]

    private func menuItems(for apps: [AppleAdsPromotedApp]) -> [RowTableMenuItem] {
        guard let app = apps.first else { return [] }
        let ids = apps.map { String($0.adamId) }.joined(separator: "\n")
        guard apps.count == 1 else {
            return [.action("Copy App Store IDs") { NSPasteboard.general.copy(text: ids) }]
        }
        return [
            .action(trackedIDs.contains(app.adamId) ? "Open" : "Add App") { open(app) },
            .separator,
            .action("Copy App Store ID") { NSPasteboard.general.copy(text: ids) }
        ]
    }
}

private struct AppleAdsOwnedAppLabel: View {
    let app: AppleAdsPromotedApp

    var body: some View {
        HStack(spacing: 10) {
            AppIconView(appStoreID: app.adamId, storefrontCode: app.lookupCountryCode, size: 36, cornerRadius: 8)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.appName)
                Text(app.developerName).captionText()
            }
            .lineLimit(1)
        }
        .help("\(app.appName)\n\(app.developerName)")
    }
}

private struct AppleAdsOwnedAppButton: View {
    @Environment(\.backgroundProminence) private var backgroundProminence

    let app: AppleAdsPromotedApp
    let isTracked: Bool
    let isAdding: Bool
    let perform: () -> Void

    var body: some View {
        Button(isTracked ? "Open" : "Add App", action: perform)
            .background {
                // Since macOS 26 the colour of a selected row shines through a button and makes its title hard to read.
                if backgroundProminence == .increased {
                    RoundedRectangle(cornerRadius: 6).fill(.background)
                }
            }
            .opacity(isAdding ? 0 : 1)
            .overlay {
                if isAdding { ProgressView().controlSize(.small) }
            }
            .disabled(isAdding)
            .accessibilityLabel("\(isTracked ? "Open" : "Add") \(app.appName)")
    }
}
