import Foundation
import SwiftData
import Testing
@testable import OpenASO

@Suite(.timeLimit(.minutes(1)))
@MainActor
struct OwnReviewDownloadTests {
    @Test
    func theReviewsOfAllOwnAppsInTheSidebarAreLoaded() async throws {
        let account = FakeAppStoreConnect(
            apps: ["1": "com.example.one", "3": "com.example.three", "9": "com.example.nine"],
            reviews: [.init(id: "a", appID: "1"), .init(id: "b", appID: "3", title: "Fine"), .init(id: "c", appID: "9")]
        )
        // Nothing is known about the bundle ID of the third one, but its number says enough.
        let fixture = try OwnReviewFixture(
            account: account, apps: [(1, "com.example.one"), (2, "com.other.two"), (3, nil)]
        )

        let state = try await fixture.download()

        #expect(state == .finished(appNames: ["App 1", "App 3"]))
        #expect(Set(try fixture.reviews().map(\.reviewID)) == ["a", "b"])
        // Nobody asks the public App Store, nor for the apps of others.
        let requests = await account.requests
        #expect(requests.allSatisfy { !$0.contains("rss") && !$0.contains("com.other.two") })
        #expect(requests.count == 3)
    }

    @Test
    func anAccountWithoutTheseAppsIsNoFailure() async throws {
        let account = FakeAppStoreConnect(apps: ["9": "com.example.nine"])
        let fixture = try OwnReviewFixture(account: account)

        #expect(try await fixture.download() == .noOwnApps)
        #expect(await account.requests.count == 1)
    }

    @Test
    func aRefusedKeySaysSo() async throws {
        let account = FakeAppStoreConnect()
        await account.fail("/v1/apps", status: 401)
        let fixture = try OwnReviewFixture(account: account)

        guard case .failed(let error) = try await fixture.download() else {
            Issue.record("The download should fail.")
            return
        }
        #expect(error.message == "App Store Connect didn't accept your key. Check it in Settings.")
    }

    @Test
    func oneFailedAppDoesNotStopTheOthers() async throws {
        let account = FakeAppStoreConnect(
            apps: ["1": "com.example.one", "2": "com.example.two"], reviews: [.init(id: "b", appID: "2")]
        )
        await account.fail("/apps/1/customerReviews", status: 403)
        let fixture = try OwnReviewFixture(account: account, apps: [(1, "com.example.one"), (2, "com.example.two")])

        guard case .failed(let error) = try await fixture.download() else {
            Issue.record("The download should fail.")
            return
        }
        #expect(error.message.contains("isn't allowed to read reviews"))
        #expect(try fixture.reviews().map(\.reviewID) == ["b"])
    }

    @Test
    func removingTheKeyStopsTheDownloadAndKeepsTheReviews() async throws {
        let fixture = try OwnReviewFixture(account: FakeAppStoreConnect(reviews: [.init(id: "a")]))
        _ = try await fixture.download()

        let download = fixture.services.ownReviewDownload
        download.start()
        #expect(download.state == .findingApps)
        fixture.services.appStoreConnectCredentialStore.clear()
        while download.state != .idle { try await Task.sleep(for: .milliseconds(5)) }

        #expect(try fixture.reviews().count == 1)
    }

    @Test
    func withoutAKeyNothingStarts() async throws {
        let account = FakeAppStoreConnect()
        let fixture = try OwnReviewFixture(account: account)

        fixture.services.ownReviewDownload.start()

        #expect(fixture.services.ownReviewDownload.state == .idle)
        #expect(await account.requests.isEmpty)
    }

    @Test
    func theProgressNamesTheAppsThatAreLeft() {
        #expect(OwnReviewDownload.State.loading(number: 1, count: 3).progressText == "Loading your reviews: 1 of 3 apps")
        #expect(OwnReviewDownload.State.loading(number: 1, count: 1).progressText == "Loading your reviews…")
    }
}

private extension OwnReviewFixture {
    /// Connects and waits for the end.
    func download() async throws -> OwnReviewDownload.State {
        try services.appStoreConnectCredentialStore.save(Self.credentials)
        services.ownReviewDownload.start()
        while services.ownReviewDownload.state.isRunning { try await Task.sleep(for: .milliseconds(5)) }
        return services.ownReviewDownload.state
    }
}
