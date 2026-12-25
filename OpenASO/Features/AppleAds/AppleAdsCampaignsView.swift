import AppKit
import SwiftUI

/// The campaigns of the ad account.
struct AppleAdsCampaignsView: View {
    @Bindable var model: AppleAdsCampaignsModel

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    SearchField("Search campaigns by name or ID", text: $model.searchText)
                        .answeringFind()
                    statusPicker
                }
                .disabled(model.list?.campaigns.isEmpty ?? true)
                if model.list != nil, !model.isSearchUnfinished, let failure = model.request.failure {
                    AppleAdsFailureRow(failure: failure, tryAgain: model.tryAgain)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if let list = model.list, !list.campaigns.isEmpty {
                Divider()
                AppleAdsCampaignsFooter(model: model, list: list)
            }
        }
    }

    private var statusPicker: some View {
        Picker("Status", selection: $model.status) {
            Text("Any Status").tag(nil as AppleAdsCampaignStatus?)
            Divider()
            ForEach(model.list?.statuses ?? AppleAdsCampaignStatus.allCases, id: \.self) { status in
                Text(status.title).tag(status as AppleAdsCampaignStatus?)
            }
        }
        .labelsHidden()
        .fixedSize()
        .help("Status")
    }

    @ViewBuilder
    private var content: some View {
        if let list = model.list {
            if list.campaigns.isEmpty {
                ContentUnavailableView {
                    Label("No Campaigns", systemImage: "megaphone")
                } description: {
                    Text("This ad account has no campaigns yet. Campaigns you create in Apple Ads appear here.")
                }
            } else if !model.rows.isEmpty {
                AppleAdsCampaignsTable(model: model)
            } else if model.request == .running {
                DelayedProgressView(title: "Searching all campaigns…")
            } else if model.isSearchUnfinished, let failure = model.request.failure {
                AppleAdsFailureView(title: "The Campaigns Could Not Be Searched", failure: failure, tryAgain: model.tryAgain)
            } else {
                ContentUnavailableView {
                    Label("No Matching Campaigns", systemImage: "magnifyingglass")
                } description: {
                    Text("No campaign matches your search.")
                } actions: {
                    Button("Show All Campaigns", action: model.showAll)
                }
            }
        } else if let failure = model.request.failure {
            AppleAdsFailureView(title: "The Campaigns Could Not Be Loaded", failure: failure, tryAgain: model.tryAgain)
        } else {
            DelayedProgressView(title: "Loading campaigns…")
        }
    }
}

private struct AppleAdsCampaignsTable: View {
    @Bindable var model: AppleAdsCampaignsModel

    var body: some View {
        RowTable(
            model.rows,
            columns: Self.columns,
            selection: $model.selection,
            sortOrder: $model.sortOrder,
            rowHeight: 32,
            cellState: 0,
            menu: menuItems,
            perform: { (_: Never) in }
        ) { campaign, _ in
            Text(campaign.name)
                .lineLimit(1)
                .help(campaign.name)
            AppleAdsCampaignStatusLabel(campaign: campaign)
            Text(campaign.modifiedAt.map(DisplayText.day) ?? DisplayText.missing)
                .monospacedDigit()
            Text(verbatim: String(campaign.id))
                .monospacedDigit()
        }
        .copying(AppleAdsCampaignList.text)
        .named("Campaigns")
        .rowLabel { "\($0.name), \($0.statusTitle)" }
    }

    /// The ideal widths fit into the smallest window. The table only makes columns wider by itself.
    private static let columns = [
        RowTableColumn<AppleAdsPlatformCampaignSummary>(
            "Campaign", sortedBy: KeyPathComparator(\.name, comparator: .localizedStandard), min: 200, ideal: 250
        ),
        RowTableColumn("Status", sortedBy: KeyPathComparator(\.statusTitle), min: 100, ideal: 100, max: 180),
        RowTableColumn(
            "Last Changed", sortedBy: KeyPathComparator(\.modifiedAt, comparator: MissingLastComparator<Date>()),
            min: 105, ideal: 105, max: 180
        ),
        RowTableColumn("Campaign ID", sortedBy: KeyPathComparator(\.id), min: 100, ideal: 100, max: 180)
    ]

    private func menuItems(for campaigns: [AppleAdsPlatformCampaignSummary]) -> [RowTableMenuItem] {
        guard !campaigns.isEmpty else { return [] }
        return [
            .action("Copy") { NSPasteboard.general.copy(text: AppleAdsCampaignList.text(for: campaigns)) },
            .action(campaigns.count == 1 ? "Copy Campaign ID" : "Copy Campaign IDs") {
                NSPasteboard.general.copy(text: campaigns.map { String($0.id) }.joined(separator: "\n"))
            }
        ]
    }
}

private struct AppleAdsCampaignStatusLabel: View {
    let campaign: AppleAdsPlatformCampaignSummary

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(style)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            Text(campaign.statusTitle)
                .lineLimit(1)
        }
        .help(campaign.knownStatus?.explanation ?? "")
    }

    private var style: AnyShapeStyle {
        switch campaign.knownStatus {
        case .running: AnyShapeStyle(.positive)
        case .onHold, .limited: AnyShapeStyle(.attention)
        case .processing, .paused, .deleted, nil: AnyShapeStyle(.secondary)
        }
    }
}

/// How many campaigns there are, and the way to those that are not in the list yet.
private struct AppleAdsCampaignsFooter: View {
    let model: AppleAdsCampaignsModel
    let list: AppleAdsCampaignList

    var body: some View {
        HStack(spacing: 12) {
            Text(list.countText(matching: model.rows.count, isFiltered: model.isFiltered))
                .monospacedDigit()
            if model.request == .running, !list.isComplete {
                ProgressView().controlSize(.small)
            } else if !list.isComplete {
                Button("Load More", action: model.loadMore)
            }
            Spacer(minLength: 0)
            CheckedAgeText(date: model.loadedAt)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 20)
        .frame(height: 48)
    }
}
