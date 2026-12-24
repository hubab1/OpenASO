import Foundation

/// The campaigns loaded so far, those that changed last first.
struct AppleAdsCampaignList: Equatable, Sendable {
    private(set) var campaigns: [AppleAdsPlatformCampaignSummary] = []
    /// How many campaigns the ad account has. Nil when Apple did not say it.
    private(set) var totalCount: Int?
    private(set) var isComplete = false
    /// Where the next page starts.
    private(set) var nextOffset = 0

    /// - Parameter limit: How many campaigns were asked for.
    mutating func append(_ page: AppleAdsPlatformCampaignPage, limit: Int) {
        // Campaigns move to the next page when others change in between.
        let knownIDs = Set(campaigns.map(\.id))
        campaigns += page.campaigns.filter { !knownIDs.contains($0.id) }
        nextOffset += page.campaigns.count
        totalCount = page.totalCount ?? totalCount
        isComplete = page.campaigns.isEmpty
            || (totalCount.map { nextOffset >= $0 } ?? (page.campaigns.count < limit))
    }

    /// - Parameter status: Nil for all campaigns.
    func campaigns(matching searchText: String, status: AppleAdsCampaignStatus?) -> [AppleAdsPlatformCampaignSummary] {
        let searchText = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return campaigns.filter { campaign in
            (status == nil || campaign.knownStatus == status)
                && (searchText.isEmpty
                    || campaign.name.localizedStandardContains(searchText)
                    || String(campaign.id).hasPrefix(searchText))
        }
    }

    /// The statuses in the menu above the list. Apple only sends deleted campaigns now and then.
    var statuses: [AppleAdsCampaignStatus] {
        AppleAdsCampaignStatus.allCases.filter { status in
            status != .deleted || campaigns.contains { $0.knownStatus == .deleted }
        }
    }

    /// "240 campaigns" or, after a search, "12 of 240 campaigns". While some are missing it is
    /// "Showing 100 of 240 campaigns" and "12 found in 100 of 240 campaigns".
    func countText(matching count: Int, isFiltered: Bool) -> String {
        let loaded = DisplayText.count(campaigns.count, "campaign")
        guard !isComplete else { return isFiltered ? "\(count.formatted()) of \(loaded)" : loaded }

        let part = totalCount.map { total in
            "\(campaigns.count.formatted()) of \(DisplayText.count(max(total, campaigns.count), "campaign"))"
        } ?? "the first \(loaded)"
        return isFiltered ? "\(count.formatted()) found in \(part)" : "Showing \(part)"
    }

    /// Name, status, last change and ID for a spreadsheet.
    static func text(for campaigns: [AppleAdsPlatformCampaignSummary]) -> String {
        campaigns.map { campaign in
            [
                campaign.name,
                campaign.statusTitle,
                campaign.modifiedAt?.formatted(.iso8601.year().month().day()) ?? "",
                String(campaign.id)
            ].joined(separator: "\t")
        }.joined(separator: "\n")
    }
}

/// What a campaign is doing, in the order of the menu above the list.
enum AppleAdsCampaignStatus: String, CaseIterable, Sendable {
    case running = "RUNNING"
    case onHold = "ON_HOLD"
    case limited = "LIMITED"
    case processing = "PROCESSING"
    case paused = "PAUSED"
    case deleted = "DELETED"

    var title: String {
        switch self {
        case .running: "Running"
        case .onHold: "On hold"
        case .limited: "Limited"
        case .processing: "Processing"
        case .paused: "Paused"
        case .deleted: "Deleted"
        }
    }

    var explanation: String {
        switch self {
        case .running: "Ads are being shown."
        case .onHold: "Ads aren't being shown. Open the campaign in Apple Ads to see why."
        case .limited: "Ads are being shown, but not as often as possible. Open the campaign in Apple Ads to see why."
        case .processing: "Apple is still preparing the campaign."
        case .paused: "The campaign was paused in Apple Ads."
        case .deleted: "The campaign was deleted in Apple Ads."
        }
    }
}

extension AppleAdsPlatformCampaignSummary {
    var knownStatus: AppleAdsCampaignStatus? {
        (displayStatus ?? status).flatMap(AppleAdsCampaignStatus.init)
    }

    /// Codes the app doesn't know become readable, such as "Under review" for "UNDER_REVIEW".
    var statusTitle: String {
        if let knownStatus { return knownStatus.title }
        guard let code = displayStatus ?? status, !code.isEmpty else { return DisplayText.missing }
        let words = code.replacing("_", with: " ").lowercased()
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    var changedSortValue: Date { modifiedAt ?? .distantPast }
}
