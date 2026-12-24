import Foundation
import Testing
@testable import OpenASO

@MainActor
struct AppleAdsCampaignsModelTests {
    private let api = FakeAppleAdsPageAPI()
    private let model: AppleAdsCampaignsModel

    init() throws {
        let store = try makeAppleAdsCredentialStore()
        try store.saveAPICredentials(.sample)
        model = AppleAdsCampaignsModel(api: api, credentialStore: store)
        api.setCampaigns((0..<240).map(Self.campaign))
    }

    /// The first one was changed last.
    private static func campaign(_ index: Int) -> AppleAdsPlatformCampaignSummary {
        AppleAdsPlatformCampaignSummary(
            id: Int64(index),
            name: index == 199 ? "Meeting notes" : "Brand \(index)",
            status: nil,
            displayStatus: index == 150 ? "PAUSED" : "RUNNING",
            promotedObjectID: nil,
            modifiedAt: Date(timeIntervalSince1970: 1_800_000_000 - Double(index))
        )
    }

    @Test
    func campaignsComeInPages() async throws {
        model.loadIfNeeded()
        try await eventually { model.list != nil }
        #expect(model.rows.count == 100)
        #expect(model.list?.totalCount == 240)
        #expect(model.loadedAt != nil)

        model.loadMore()
        try await eventually { model.rows.count == 200 }
        model.loadMore()
        try await eventually { model.rows.count == 240 }
        model.loadMore()

        #expect(model.list?.isComplete == true)
        #expect(model.request == .idle)
        #expect(api.requests == ["campaigns 0", "campaigns 100", "campaigns 200"])
    }

    @Test
    func aSearchLooksAtTheWholeAccount() async throws {
        model.loadIfNeeded()
        try await eventually { model.list != nil }

        model.searchText = "meeting"
        #expect(model.rows.isEmpty)
        #expect(model.request == .running)
        try await eventually { model.request == .idle }

        #expect(model.rows.map(\.id) == [199])
        #expect(api.requests == ["campaigns 0", "campaigns 100"])

        model.searchText = ""
        model.status = .paused
        #expect(model.rows.map(\.id) == [150])
        model.showAll()
        #expect(model.rows.count == 240)
        #expect(!model.isFiltered)
        #expect(api.requests.count == 2)
    }

    @Test
    func aSearchThatFailsSaysNothingAboutTheMissingCampaigns() async throws {
        model.loadIfNeeded()
        try await eventually { model.list != nil }
        #expect(!model.isSearchUnfinished)

        api.fail("campaigns", with: OpenASOError.rateLimited)
        model.searchText = "meeting"
        try await eventually { model.request.failure != nil }
        #expect(model.isSearchUnfinished)

        // More letters don't send more requests that would fail as well.
        model.searchText = "meeting notes"
        #expect(api.requests == ["campaigns 0", "campaigns 100"])

        api.succeed("campaigns")
        model.tryAgain()
        try await eventually { model.rows.map(\.id) == [199] }
        #expect(!model.isSearchUnfinished)
    }

    @Test
    func aSearchThatStartsWhileTheListLoadsIsFinishedAfterIt() async throws {
        api.hold("campaigns")
        model.loadIfNeeded()
        model.searchText = "meeting"
        api.release("campaigns")
        try await eventually { model.list?.isComplete == true }

        #expect(model.rows.map(\.id) == [199])
    }

    @Test
    func sortingByNameNeedsAllCampaigns() async throws {
        model.loadIfNeeded()
        try await eventually { model.list != nil }

        model.sortOrder = [KeyPathComparator(\.name, comparator: .localizedStandard, order: .reverse)]
        try await eventually { model.list?.isComplete == true }

        #expect(model.rows.first?.name == "Meeting notes")
    }

    @Test
    func aFailureIsNotAnEmptyAccount() async throws {
        api.fail("campaigns", with: OpenASOError.networkUnavailable)
        model.loadIfNeeded()
        try await eventually { model.request.failure != nil }
        #expect(model.list == nil)

        // Opening the tab again does not ask again by itself.
        model.loadIfNeeded()
        #expect(api.requests.count == 1)

        api.succeed("campaigns")
        model.tryAgain()
        try await eventually { model.list != nil }
        #expect(model.request == .idle)
    }

    @Test
    func oldCampaignsStayWhenMoreCannotBeLoaded() async throws {
        model.loadIfNeeded()
        try await eventually { model.list != nil }

        api.fail("campaigns", with: OpenASOError.rateLimited)
        model.loadMore()
        try await eventually { model.request.failure != nil }
        #expect(model.rows.count == 100)

        api.succeed("campaigns")
        model.tryAgain()
        try await eventually { model.rows.count == 200 }
    }

    @Test
    func refreshKeepsHowManyCampaignsThereAre() async throws {
        model.loadIfNeeded()
        try await eventually { model.list != nil }
        model.loadMore()
        try await eventually { model.rows.count == 200 }

        model.selection = [0, 150]
        api.setCampaigns(Array(api.campaigns.dropFirst(100)))
        model.load()
        try await eventually { model.request == .idle }

        #expect(model.rows.count == 140)
        #expect(model.selection == [150])
        #expect(api.requests.last == "campaigns 0")
    }

    @Test
    func anEmptyAccountIsKnownToBeEmpty() async throws {
        api.setCampaigns([])
        model.loadIfNeeded()
        try await eventually { model.list != nil }

        #expect(model.list?.campaigns.isEmpty == true)
        #expect(model.list?.isComplete == true)
        #expect(model.request == .idle)
    }
}
