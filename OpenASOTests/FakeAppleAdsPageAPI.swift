import Foundation
import Synchronization
import Testing
@testable import OpenASO

extension AppleAdsCredentials {
    static let sample = AppleAdsCredentials(
        clientID: "client", teamID: "team", keyID: "key", privateKey: "private", orgID: "10", adAccountID: "1"
    )
}

@MainActor
func makeAppleAdsCredentialStore() throws -> AppleAdsCredentialStore {
    let suiteName = "AppleAdsPageTests-\(UUID().uuidString)"
    return AppleAdsCredentialStore(
        defaults: try #require(UserDefaults(suiteName: suiteName)),
        keychain: InMemoryKeychainService(),
        namespace: AppNamespace(bundleIdentifier: suiteName),
        loadsEnvironmentCredentials: false
    )
}

@MainActor
final class FakeAppResolver: AppResolver {
    var error: (any Error)?

    func resolve(appStoreID: Int64, storefrontCode: String) async throws -> ResolvedApp {
        if let error { throw error }
        return ResolvedApp(
            appStoreID: appStoreID, bundleID: nil, name: "App \(appStoreID)", sellerName: nil, defaultPlatform: .iphone
        )
    }

    func searchApps(named query: String, storefrontCode: String, limit: Int) async throws -> [ResolvedApp] { [] }
}

/// Answers from memory. Tests can hold an answer back or let it fail.
final class FakeAppleAdsPageAPI: AppleAdsPlatformAPI {
    private struct State {
        var requests: [String] = []
        var held: Set<String> = []
        var errors: [String: any Error] = [:]
        var campaigns = (0..<3).map { index in
            AppleAdsPlatformCampaignSummary(
                id: Int64(index), name: "Brand \(index)", status: nil, displayStatus: "RUNNING",
                promotedObjectID: nil, modifiedAt: nil
            )
        }
    }

    let coverage = AppleAdsPlatformCoverage.current
    private let state = Mutex(State())

    var requests: [String] { state.withLock { $0.requests } }
    var campaigns: [AppleAdsPlatformCampaignSummary] { state.withLock { $0.campaigns } }

    func setCampaigns(_ campaigns: [AppleAdsPlatformCampaignSummary]) { state.withLock { $0.campaigns = campaigns } }
    func hold(_ kind: String) { state.withLock { _ = $0.held.insert(kind) } }
    func release(_ kind: String) { state.withLock { _ = $0.held.remove(kind) } }
    func fail(_ kind: String, with error: any Error) { state.withLock { $0.errors[kind] = error } }
    func succeed(_ kind: String) { state.withLock { $0.errors[kind] = nil } }

    private func answer(_ kind: String, _ details: String = "") async throws {
        state.withLock { $0.requests.append(kind + details) }
        while state.withLock({ $0.held.contains(kind) }) {
            try await Task.sleep(for: .milliseconds(5))
        }
        if let error = state.withLock({ $0.errors[kind] }) { throw error }
    }

    func verify(credentials: AppleAdsCredentials) async throws -> AppleAdsPlatformConnection {
        try await answer("accounts")
        let accounts = [(1, "First"), (2, "Second")].map { id, name in
            AppleAdsPlatformAccount(id: id, name: name, orgID: 10, roles: [])
        }
        let selected = accounts.first { String($0.id) == credentials.adAccountID } ?? accounts[0]
        return AppleAdsPlatformConnection(userID: 1, orgID: 10, accounts: accounts, selectedAdAccountID: selected.id)
    }

    func searchOwnedApps(
        named query: String?, using credentials: AppleAdsCredentials, limit: Int
    ) async throws -> [AppleAdsPromotedApp] {
        try await answer("apps")
        return [
            AppleAdsPromotedApp(
                adamId: 6_739_429_409, appName: "Granola", developerName: "Granola inc", countryOrRegionCodes: ["US"]
            ),
            AppleAdsPromotedApp(
                adamId: 1_444_383_602, appName: "Goodnotes", developerName: "Goodnotes Limited", countryOrRegionCodes: ["US"]
            )
        ]
    }

    func listCampaigns(
        using credentials: AppleAdsCredentials, limit: Int
    ) async throws -> [AppleAdsPlatformCampaignSummary] {
        Array(campaigns.prefix(limit))
    }

    func campaignPage(
        using credentials: AppleAdsCredentials, offset: Int, limit: Int
    ) async throws -> AppleAdsPlatformCampaignPage {
        try await answer("campaigns", " \(offset)")
        let campaigns = campaigns
        return AppleAdsPlatformCampaignPage(
            campaigns: Array(campaigns.dropFirst(offset).prefix(limit)), totalCount: campaigns.count
        )
    }

    /// The popularity is the number of letters. Apple has no data for "standup notes".
    func searchTermPopularity(
        for searchTerms: [String], countryOrRegion: String, window: AppleAdsSearchTermPopularityWindow,
        using credentials: AppleAdsCredentials
    ) async throws -> [AppleAdsSearchTermPopularity] {
        try await answer(
            "popularity",
            " \(searchTerms.joined(separator: ", ")) in \(countryOrRegion) from \(window.start) to \(window.end)"
        )
        return searchTerms.filter { $0 != "standup notes" }.map { term in
            AppleAdsSearchTermPopularity(
                searchTerm: term, countryOrRegion: countryOrRegion, genre: "PRODUCTIVITY", week: "2026-12-13", month: nil,
                rankInGenre: 1, popularityInGenre: nil, popularity1to100: term.count, popularity1to5: nil
            )
        }
    }

    func keywordSuggestions(
        appStoreID: Int64, countryOrRegion: String, seedKeyword: String?, limit: Int, offset: Int,
        using credentials: AppleAdsCredentials
    ) async throws -> [AppleAdsKeywordSuggestion] { [] }
}
