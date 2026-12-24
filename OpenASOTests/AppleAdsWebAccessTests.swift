import Foundation
import SwiftData
import Testing
import WebKit
@testable import OpenASO

/// Signing in to Apple Ads without a key: checking the sign-in, choosing the app and signing out.
@MainActor
struct AppleAdsWebAccessTests {
    private let checkedAt = Date(timeIntervalSince1970: 1_766_134_800)

    // MARK: Saved sign-in

    @Test
    func withoutASignInNothingIsConnected() {
        let access = AppleAdsWebAccess()

        access.load(from: makeServices { Self.answer($0, 500) })

        #expect(access.state == .notConnected)
    }

    @Test
    func aSignInOfAnOlderVersionIsNotCheckedYet() throws {
        let services = makeServices { Self.answer($0, 500) }
        try saveSession(in: services, appStoreID: 6_608_976_383)
        let access = AppleAdsWebAccess()

        access.load(from: services)

        #expect(access.state == .notChecked)
    }

    @Test
    func theDateOfTheLastCheckIsShownAfterARestart() throws {
        let services = makeServices { Self.answer($0, 500) }
        try saveSession(in: services, appStoreID: 6_608_976_383)
        services.appleAdsWebSessionStore.recordCheck(at: checkedAt)
        let access = AppleAdsWebAccess()

        access.load(from: services)

        #expect(access.state == .connected(checkedAt: checkedAt))
    }

    // MARK: Check

    @Test
    func aSuccessfulCheckIsConnectedAndKeepsItsDate() async throws {
        let services = makeServices { Self.popularity($0) }
        try saveSession(in: services, appStoreID: 6_608_976_383)
        let access = AppleAdsWebAccess()

        await access.check(using: services)

        #expect(access.state.isConnected)
        #expect(services.appleAdsWebSessionStore.lastCheckedAt != nil)
    }

    @Test
    func aRefusedSignInHasExpiredAndTheAppIsKept() async throws {
        let services = makeServices { Self.answer($0, 401) }
        try saveSession(in: services, appStoreID: 6_608_976_383)
        let access = AppleAdsWebAccess()

        await access.check(using: services)

        #expect(access.state == .expiredSession)
        #expect(services.settingsStore.popularityContextAppStoreID == 6_608_976_383)
    }

    @Test
    func anAccountThatGetsNoPopularityIsRemindedOfItsPaymentDetails() async throws {
        let services = makeServices { Self.answer($0, 200, #"{"status":"success","data":[]}"#) }
        try saveSession(in: services, appStoreID: 6_608_976_383)
        let access = AppleAdsWebAccess()

        await access.check(using: services)

        guard case .apiIssue(let text) = access.state else {
            Issue.record("Expected a problem with Apple Ads")
            return
        }
        #expect(text.message.contains("payment or tax details"))
        #expect(text.details == "Apple Ads has no popularity for “workout”.")
    }

    @Test
    func withoutInternetTheLastResultStays() async throws {
        let services = makeServices { _ in throw URLError(.notConnectedToInternet) }
        try saveSession(in: services, appStoreID: 6_608_976_383)
        services.appleAdsWebSessionStore.recordCheck(at: checkedAt)
        let access = AppleAdsWebAccess()

        await access.check(using: services)

        #expect(access.state == .connected(checkedAt: checkedAt))
        #expect(access.problem?.message.contains("can't reach Apple") == true)
    }

    // MARK: Your own app

    @Test
    func theAppOfTheAccountIsFoundByItself() async throws {
        let services = makeServices { request in
            guard request.url?.path == "/reporting/graphql" else { return Self.popularity(request) }
            let row = #"{"metadata":{"countriesOrRegions":["GB"],"app":{"adamId":"6608976383","appName":"Atten"}}}"#
            return Self.answer(
                request, 200, #"{"data":{"reportingV5":{"getReportsByCampaign":{"row":[\#(row)]}}}}"#
            )
        }
        try saveSession(in: services, appStoreID: nil)
        let access = AppleAdsWebAccess()

        await access.check(using: services)

        #expect(access.state.isConnected)
        #expect(services.settingsStore.popularityContextAppStoreID == 6_608_976_383)
    }

    @Test
    func anAccountWithoutCampaignsAsksForTheApp() async throws {
        let services = makeServices { Self.answer($0, 200, "{}") }
        try saveSession(in: services, appStoreID: nil)
        let access = AppleAdsWebAccess()

        await access.check(using: services)

        #expect(access.state == .noLinkedApps)
        #expect(access.state.asksForApp)
    }

    @Test
    func withoutInternetTheAppIsNotReportedAsMissing() async throws {
        var requestCount = 0
        let services = makeServices { _ in
            requestCount += 1
            throw URLError(.notConnectedToInternet)
        }
        try saveSession(in: services, appStoreID: nil)
        let access = AppleAdsWebAccess()

        await access.check(using: services)

        #expect(access.problem?.message.contains("can't reach Apple") == true)
        #expect(requestCount == 1)
    }

    @Test
    func theChosenAppIsUsedForPopularity() async throws {
        var askedApps: [String] = []
        let services = makeServices { request in
            let query = URLComponents(url: try #require(request.url), resolvingAgainstBaseURL: false)?.queryItems
            askedApps += query?.filter { $0.name == "adamId" }.compactMap(\.value) ?? []
            return Self.popularity(request)
        }
        try saveSession(in: services, appStoreID: nil)
        let access = AppleAdsWebAccess()

        await access.use(appStoreID: 6_608_976_383, using: services)

        #expect(askedApps == ["6608976383"])
        #expect(access.state.isConnected)
        #expect(services.settingsStore.popularityContextAppStoreID == 6_608_976_383)
    }

    @Test
    func anAppThatAppleAdsRefusesCanBeReplacedByAnotherOne() async throws {
        let services = makeServices { Self.answer($0, 500) }
        try saveSession(in: services, appStoreID: nil)
        let access = AppleAdsWebAccess()

        await access.use(appStoreID: 6_608_976_383, using: services)

        #expect(access.state.asksForApp)
        #expect(services.settingsStore.popularityContextAppStoreID == nil)
    }

    @Test
    func anAppStoreIDIsReadFromANumberOrALink() {
        #expect(AppleAdsOwnApp.id(in: " 6608976383 ") == 6_608_976_383)
        #expect(AppleAdsOwnApp.id(in: "https://apps.apple.com/gb/app/atten/id6608976383?platform=mac") == 6_608_976_383)
        #expect(AppleAdsOwnApp.id(in: "atten") == nil)
        #expect(AppleAdsOwnApp.id(in: "0") == nil)
        #expect(AppleAdsOwnApp.id(in: "") == nil)
    }

    @Test
    func theAppsAreListedInTheOrderOfTheSidebar() throws {
        let context = ModelContext(try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true))
        context.insert(TrackedApp(
            appStoreID: 1, bundleID: nil, name: "Notion", sellerName: nil, defaultPlatform: .iphone, sidebarSortOrder: 2
        ))
        context.insert(TrackedApp(
            appStoreID: 2, bundleID: nil, name: "Bear", sellerName: nil, defaultPlatform: .iphone, sidebarSortOrder: 1
        ))
        try context.save()

        #expect(try AppleAdsOwnApp.all(in: context).map(\.name) == ["Bear", "Notion"])
    }

    // MARK: Copied sign-in

    @Test
    func aCopiedSignInConnects() async throws {
        let services = makeServices { Self.popularity($0) }
        services.settingsStore.savePopularityContext(appStoreID: 6_608_976_383, storefrontCode: nil)
        let access = AppleAdsWebAccess()
        let copiedText = "\(AppleAdsSessionCookies.session)=session; \(AppleAdsSessionCookies.xsrfToken)=token"

        #expect(await access.connect(withPastedText: copiedText, using: services))
        #expect(access.state.isConnected)
    }

    @Test
    func aTextWithoutASignInIsExplainedAndNotUsed() async {
        let services = makeServices { Self.answer($0, 500) }
        let access = AppleAdsWebAccess()

        #expect(await access.connect(withPastedText: "copy(document.cookie)", using: services) == false)
        #expect(access.state == .notConnected)
        #expect(access.problem?.message.hasPrefix("This text contains no Apple Ads sign-in.") == true)
    }

    // MARK: Sign out

    @Test
    func signingOutForgetsTheSignInTheAppAndTheWebsiteData() async throws {
        let services = makeServices { Self.answer($0, 500) }
        try saveSession(in: services, appStoreID: 6_608_976_383)
        services.appleAdsWebSessionStore.recordCheck(at: checkedAt)
        let access = AppleAdsWebAccess()
        access.load(from: services)
        var removedWebsiteData = false

        await access.signOut(using: services) { removedWebsiteData = true }

        #expect(access.state == .notConnected)
        #expect(!services.appleAdsWebSessionStore.hasSession)
        #expect(services.appleAdsWebSessionStore.lastCheckedAt == nil)
        #expect(services.settingsStore.popularityContextAppStoreID == nil)
        #expect(removedWebsiteData)
    }

    @Test
    func removingWebsiteDataSignsTheAppleAccountOutOfTheSignInWindow() async throws {
        let dataStore = WKWebsiteDataStore.nonPersistent()
        for domain in ["idmsa.apple.com", ".app-ads.apple.com"] {
            let cookie = try #require(HTTPCookie(properties: [
                .domain: domain, .path: "/", .name: "account", .value: "signed-in", .secure: "TRUE"
            ]))
            await dataStore.httpCookieStore.setCookie(cookie)
        }

        await AppleAdsWebLoginController.removeWebsiteData(from: dataStore)

        #expect(await dataStore.httpCookieStore.allCookies().isEmpty)
    }

    // MARK: Helpers

    private func makeServices(
        _ answer: @escaping (URLRequest) throws -> (Data, URLResponse)
    ) -> AppServices {
        AppServices.mocked(httpClient: MockHTTPClient(handler: answer))
    }

    private func saveSession(in services: AppServices, appStoreID: Int64?) throws {
        try services.appleAdsWebSessionStore.save(
            AppleAdsWebSession(cookieHeader: "searchads.soid=session", xsrfToken: "token", updatedAt: checkedAt)
        )
        if let appStoreID {
            services.settingsStore.savePopularityContext(appStoreID: appStoreID, storefrontCode: nil)
        }
    }

    private static func answer(
        _ request: URLRequest, _ statusCode: Int, _ body: String = ""
    ) -> (Data, URLResponse) {
        (Data(body.utf8), makeHTTPURLResponse(url: request.url!, statusCode: statusCode))
    }

    private static func popularity(_ request: URLRequest) -> (Data, URLResponse) {
        answer(request, 200, #"{"status":"success","data":[{"name":"workout","popularity":64}]}"#)
    }
}
