import Foundation
import Testing
@testable import OpenASO

struct AppleAdsCampaignListTests {
    private func campaign(_ id: Int64, _ name: String = "Brand", status: String? = "RUNNING") -> AppleAdsPlatformCampaignSummary {
        AppleAdsPlatformCampaignSummary(
            id: id, name: name, status: nil, displayStatus: status, promotedObjectID: nil,
            modifiedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
    }

    private func list(_ campaigns: [AppleAdsPlatformCampaignSummary], total: Int?, limit: Int = 100) -> AppleAdsCampaignList {
        var list = AppleAdsCampaignList()
        list.append(AppleAdsPlatformCampaignPage(campaigns: campaigns, totalCount: total), limit: limit)
        return list
    }

    @Test
    func pagesAddUpUntilTheTotalIsReached() {
        var list = list([campaign(1), campaign(2)], total: 3, limit: 2)
        #expect(!list.isComplete)
        #expect(list.nextOffset == 2)
        #expect(list.countText(matching: 2, isFiltered: false) == "Showing 2 of 3 campaigns")
        #expect(list.countText(matching: 1, isFiltered: true) == "1 found in 2 of 3 campaigns")

        list.append(AppleAdsPlatformCampaignPage(campaigns: [campaign(3)], totalCount: 3), limit: 2)
        #expect(list.isComplete)
        #expect(list.campaigns.map(\.id) == [1, 2, 3])
        #expect(list.countText(matching: 3, isFiltered: false) == "3 campaigns")
        #expect(list.countText(matching: 1, isFiltered: true) == "1 of 3 campaigns")
    }

    @Test
    func aCampaignThatMovedToTheNextPageIsShownOnce() {
        var list = list([campaign(1), campaign(2)], total: 4, limit: 2)

        list.append(AppleAdsPlatformCampaignPage(campaigns: [campaign(2), campaign(3)], totalCount: 4), limit: 2)

        #expect(list.campaigns.map(\.id) == [1, 2, 3])
        #expect(list.isComplete)
        #expect(list.countText(matching: 3, isFiltered: false) == "3 campaigns")
    }

    @Test
    func withoutATotalAFullPageMeansThatThereCanBeMore() {
        let list = list([campaign(1), campaign(2)], total: nil, limit: 2)

        #expect(!list.isComplete)
        #expect(list.countText(matching: 2, isFiltered: false) == "Showing the first 2 campaigns")
        #expect(list.countText(matching: 0, isFiltered: true) == "0 found in the first 2 campaigns")
        #expect(self.list([campaign(1)], total: nil, limit: 2).isComplete)
        #expect(self.list([], total: nil, limit: 2).isComplete)
    }

    @Test
    func anEmptyPageEndsTheList() {
        #expect(list([], total: 5).isComplete)
    }

    @Test
    func searchLooksAtNamesAndIDs() {
        let list = list([campaign(1542, "Meeting notes"), campaign(1643, "Brand"), campaign(9154, "Ünique")], total: 3)

        #expect(list.campaigns(matching: " MEETING ", status: nil).map(\.id) == [1542])
        #expect(list.campaigns(matching: "154", status: nil).map(\.id) == [1542])
        #expect(list.campaigns(matching: "unique", status: nil).map(\.id) == [9154])
        #expect(list.campaigns(matching: "", status: nil).count == 3)
    }

    @Test
    func theStatusCanBeChosen() {
        let list = list([campaign(1, status: "RUNNING"), campaign(2, status: "PAUSED"), campaign(3, status: nil)], total: 3)

        #expect(list.campaigns(matching: "", status: .paused).map(\.id) == [2])
        #expect(list.campaigns(matching: "x", status: .paused).isEmpty)
        #expect(!list.statuses.contains(.deleted))
        #expect(self.list([campaign(1, status: "DELETED")], total: 1).statuses.contains(.deleted))
    }

    @Test(arguments: [
        ("RUNNING", "Running"), ("ON_HOLD", "On hold"), ("LIMITED", "Limited"), ("PROCESSING", "Processing"),
        ("PAUSED", "Paused"), ("DELETED", "Deleted"), ("UNDER_REVIEW", "Under review"), (nil, "–"), ("", "–")
    ])
    func everyStatusIsReadable(code: String?, title: String) {
        #expect(campaign(1, status: code).statusTitle == title)
    }

    @Test
    func theSettingOfTheCampaignIsUsedWithoutADisplayStatus() {
        let campaign = AppleAdsPlatformCampaignSummary(
            id: 1, name: "Brand", status: "PAUSED", displayStatus: nil, promotedObjectID: nil, modifiedAt: nil
        )

        #expect(campaign.statusTitle == "Paused")
        #expect(campaign.knownStatus == .paused)
    }

    @Test
    func copiedRowsFitIntoASpreadsheet() {
        let undated = AppleAdsPlatformCampaignSummary(
            id: 1_542_000_101, name: "Generic", status: nil, displayStatus: "ON_HOLD", promotedObjectID: nil, modifiedAt: nil
        )

        #expect(AppleAdsCampaignList.text(for: [campaign(1_542_000_100), undated]) == """
            Brand\tRunning\t2027-01-15\t1542000100
            Generic\tOn hold\t\t1542000101
            """)
    }
}
