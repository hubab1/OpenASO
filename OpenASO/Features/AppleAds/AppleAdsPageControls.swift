import SwiftUI

/// The tabs, the ad account and "Refresh" in the toolbar of the window.
struct AppleAdsToolbar: ToolbarContent {
    let model: AppleAdsPlatformWorkspaceModel
    /// Whether only the tabs fit. The page has an `AppleAdsAccountRow` then.
    let isNarrow: Bool

    var body: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            AppleAdsTabPicker(model: model)
        }
        if !isNarrow {
            if !model.accounts.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    AppleAdsAccountPicker(model: model)
                        .frame(maxWidth: 220, alignment: .trailing)
                }
                AppleAdsToolbarSpacer()
            }
            ToolbarItem(placement: .primaryAction) {
                AppleAdsRefreshButton(model: model)
            }
        }
    }
}

/// The ad account, the week and "Refresh" at the top of a page whose toolbar has no room for them.
struct AppleAdsAccountRow: View {
    let model: AppleAdsPlatformWorkspaceModel
    let weekText: String

    var body: some View {
        HStack(spacing: 8) {
            Text("Ad Account")
                .fixedSize()
                .accessibilityHidden(!model.accounts.isEmpty)
            account
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(weekText)
                .captionText()
                .fixedSize()
            AppleAdsRefreshButton(model: model)
                .labelStyle(.iconOnly)
        }
        .frame(height: 28)
        .padding(.horizontal, 20)
        .padding(.top, 12)
    }

    @ViewBuilder
    private var account: some View {
        if model.accounts.isEmpty {
            Text(model.accountsRequest == .running ? "Loading…" : DisplayText.missing)
                .foregroundStyle(.secondary)
        } else {
            // Before macOS 26 a menu fills the row, however short the name is.
            ViewThatFits(in: .horizontal) {
                AppleAdsAccountPicker(model: model).fixedSize()
                AppleAdsAccountPicker(model: model)
            }
            .labelsHidden()
        }
    }
}

/// Keeps two buttons apart. Before macOS 26 they always are.
private struct AppleAdsToolbarSpacer: ToolbarContent {
    var body: some ToolbarContent {
        if #available(macOS 26.0, *) {
            ToolbarSpacer(.fixed, placement: .primaryAction)
        }
    }
}

private struct AppleAdsTabPicker: View {
    @Bindable var model: AppleAdsPlatformWorkspaceModel

    var body: some View {
        Picker("View", selection: $model.tab) {
            ForEach(AppleAdsPlatformWorkspaceModel.Tab.allCases) { tab in
                Text(tab.rawValue).tag(tab)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }
}

/// The ad account whose campaigns and apps the page shows.
private struct AppleAdsAccountPicker: View {
    let model: AppleAdsPlatformWorkspaceModel

    var body: some View {
        Picker("Ad Account", selection: selection) {
            ForEach(model.accounts) { account in
                Text(verbatim: "\(account.name) · \(account.id)").tag(account.id as AppleAdsPlatformAccount.ID?)
            }
        }
        .pickerStyle(.menu)
        .accessibilityLabel("Ad Account")
        .help(help)
    }

    private var selection: Binding<AppleAdsPlatformAccount.ID?> {
        Binding {
            model.selectedAccountID
        } set: { id in
            if let id { model.selectAccount(id) }
        }
    }

    /// A long name does not fit into the button.
    private var help: String {
        let account = model.accounts.first { $0.id == model.selectedAccountID }
        return account.map { "Ad Account: \($0.name) · \(String($0.id))" } ?? "Ad Account"
    }
}

private struct AppleAdsRefreshButton: View {
    let model: AppleAdsPlatformWorkspaceModel

    var body: some View {
        Button(action: model.refresh) {
            Label("Refresh", systemImage: "arrow.clockwise")
                .opacity(model.isLoading ? 0 : 1)
                .overlay {
                    if model.isLoading { ProgressView().controlSize(.small) }
                }
        }
        .disabled(!model.canRefresh)
        .help(help)
    }

    private var help: String {
        switch model.tab {
        case .popularity: "Get the Last Search Again"
        case .campaigns: "Load the Campaigns Again"
        case .apps: "Load the Apps Again"
        }
    }
}
