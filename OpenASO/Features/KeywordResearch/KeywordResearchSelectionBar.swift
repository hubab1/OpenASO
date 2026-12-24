import SwiftUI

/// Below the table: what to do with the ticked keywords.
struct KeywordResearchSelectionBar: View {
    static let height: CGFloat = 52

    let model: KeywordResearchProjectDetailModel
    /// The app that was open last comes first.
    let apps: [KeywordResearchCopyApp]
    let perform: (KeywordResearchCommand) -> Void

    private var hasTicks: Bool { !model.tickedIDs.isEmpty }

    var body: some View {
        HStack(spacing: 8) {
            tickAllBox
                // Below the boxes of the table, and the text below its keywords.
                .padding(.leading, -4)
                .padding(.trailing, 11)
            Text(text)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                // The Space bar changes ticks without moving to them, so nothing else would tell.
                .onChange(of: model.tickedIDs.count) { AccessibilityNotification.Announcement(text).post() }
            Spacer(minLength: 8)
            Button("Remove") { perform(.removeKeywords(model.tickedIDs)) }
                .disabled(!hasTicks)
            copyButton
        }
        .padding(.horizontal, 20)
        .frame(height: Self.height)
    }

    private var tickAllBox: some View {
        // The box shows a dash when its sources differ.
        let hasSomeTicks = Binding { model.areAllRowsTicked != false } set: { model.tickAllRows($0) }
        let hasAllTicks = Binding { model.areAllRowsTicked == true } set: { model.tickAllRows($0) }
        return Toggle("Select All", sources: [hasSomeTicks, hasAllTicks], isOn: \.self)
            .toggleStyle(.checkbox)
            .labelsHidden()
            .help("Select All")
            .disabled(model.rows.isEmpty)
    }

    private var text: String {
        let missingApp = "Add an app to copy keywords to it"
        guard hasTicks else { return apps.isEmpty ? missingApp : "Select keywords to copy them to an app" }
        let selected = "\(model.tickedIDs.count.formatted()) of \(model.keywords.count.formatted()) selected"
        let hiddenCount = model.tickedIDs.count - model.rows.count { model.tickedIDs.contains($0.id) }
        let text = hiddenCount == 0 ? selected : "\(selected), \(hiddenCount.formatted()) not shown"
        return apps.isEmpty ? "\(text). \(missingApp)." : text
    }

    @ViewBuilder
    private var copyButton: some View {
        if let app = apps.first {
            KeywordResearchCopyButton(app: app, otherApps: Array(apps.dropFirst()), isMainAction: hasTicks) { app in
                perform(.copyKeywords(model.tickedIDs, appStoreID: app.appStoreID))
            }
            .disabled(!hasTicks)
        } else {
            // The window that opens helps to add an app and goes on with it.
            let button = Button("Copy to App…") { perform(.copyKeywords(model.tickedIDs, appStoreID: nil)) }
                .disabled(!hasTicks)
            if hasTicks {
                button.buttonStyle(.borderedProminent)
            } else {
                button
            }
        }
    }
}

/// Copies to the app that was open last. The menu next to it has all others.
private struct KeywordResearchCopyButton: View {
    @Environment(\.isEnabled) private var isEnabled

    let app: KeywordResearchCopyApp
    let otherApps: [KeywordResearchCopyApp]
    let isMainAction: Bool
    let copy: (KeywordResearchCopyApp) -> Void

    var body: some View {
        HStack(spacing: 4) {
            if isMainAction {
                button.buttonStyle(.borderedProminent)
            } else {
                button
            }
            if !otherApps.isEmpty { otherAppsMenu }
        }
    }

    private var button: some View {
        Button("Copy to \(app.shortName)…") { copy(app) }
            .help("Copy to \(app.name)")
    }

    private var otherAppsMenu: some View {
        Menu {
            ForEach(otherApps) { app in
                Button("\(app.name)…") { copy(app) }
            }
        } label: {
            // A text gives it the height of the button next to it, but macOS 15
            // does not dim it by itself.
            Text(Image(systemName: "chevron.down"))
                .foregroundStyle(isEnabled ? .primary : .tertiary)
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Copy to Another App")
        .help("Copy to Another App")
    }
}
