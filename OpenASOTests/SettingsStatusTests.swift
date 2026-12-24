import Foundation
import Testing
@testable import OpenASO

struct SettingsStatusTests {
    private static let calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        return calendar
    }()
    private static let locale = Locale(identifier: "en_GB")
    /// 24 December 2026, 09:00.
    private static let now = Date(timeIntervalSince1970: 1_798_102_800)
    private let fiveDaysAgo = now.addingTimeInterval(-5 * 86_400)

    // MARK: Keys

    @Test
    func aKeyThatWasNeverCheckedDoesNotClaimToBeConnected() {
        let status = savedKey(nil)

        #expect(status.kind == .off)
        #expect(status.title == "Not checked yet")
    }

    @Test
    func anAcceptedKeyShowsWhenItWasChecked() {
        #expect(savedKey(SavedKeyCheck(date: fiveDaysAgo)) == SettingsStatus(
            .ready, "Connected", detail: "Checked 19 Dec at 09:00."
        ))
    }

    @Test
    func aRefusedKeyShowsTheReasonAndHidesTheTechnicalText() {
        let status = savedKey(SavedKeyCheck(date: fiveDaysAgo, problem: "Apple didn't accept this key.", details: "HTTP 401"))

        #expect(status == SettingsStatus(
            .failed, "The key doesn't work",
            detail: "Apple didn't accept this key. Checked 19 Dec at 09:00.", technicalDetails: "HTTP 401"
        ))
    }

    @Test
    func aRunningCheckComesBeforeOldResults() {
        #expect(savedKey(SavedKeyCheck(date: fiveDaysAgo), isChecking: true).kind == .busy)
    }

    // MARK: Apple Ads

    @Test
    func theKeyIsTheMainWayAndTheSignInOnlyWithoutOne() {
        #expect(AppleAdsSettingsStatus.source(hasKey: true, hasSession: true) == .key)
        #expect(AppleAdsSettingsStatus.source(hasKey: false, hasSession: true) == .webAccess)
        #expect(AppleAdsSettingsStatus.source(hasKey: false, hasSession: false) == .none)
    }

    @Test
    func aConnectedKeyNamesTheAccountAndTheSource() {
        #expect(appleAdsKey(account: "Example Ltd", usesWebAccess: false) == SettingsStatus(
            .ready, "Connected to Example Ltd",
            detail: "Checked 19 Dec at 09:00. Popularity comes from the Platform API."
        ))
        #expect(appleAdsKey(account: nil, usesWebAccess: true) == SettingsStatus(
            .ready, "Connected",
            detail: "Checked 19 Dec at 09:00. Popularity comes from the Platform API and Web Access."
        ))
    }

    @Test
    func thePaymentNoteMentionsMissingValuesOnlyForAConnection() {
        let detail = AppleAdsSettingsStatus.paymentNote(isConnected: true).detail

        #expect(detail?.contains("None of your keywords has a popularity value yet.") == true)
        #expect(AppleAdsSettingsStatus.paymentNote(isConnected: false).detail?.contains("your keywords") == false)
    }

    @Test
    func anExpiredSignInOnlyAsksToSignInAgain() {
        let status = webAccess(.expiredSession)

        #expect(status.kind == .needsYou)
        #expect(status.title == "Your sign-in has expired")
        #expect(!AppleAdsConnectionState.expiredSession.asksForApp)
    }

    @Test(arguments: [AppleAdsConnectionState.notConnected, .expiredSession])
    func aSavedLoginIsMentionedBeforeTheSignInStarts(state: AppleAdsConnectionState) {
        let help = "OpenASO fills in your saved login."

        #expect(webAccess(state, hasSavedLogin: true).detail?.hasSuffix(help) == true)
        #expect(webAccess(state).detail?.contains(help) == false)
    }

    @Test
    func aMissingAppDoesNotAskForACampaign() {
        let status = webAccess(.noLinkedApps)

        #expect(status.title == "Choose your app")
        #expect(status.detail == "OpenASO couldn't find your app by itself. Pick one of your own apps. "
            + "You don't need an ad campaign.")
        #expect(AppleAdsConnectionState.noLinkedApps.asksForApp)
    }

    @Test
    func theSignInShowsWhenItWasChecked() {
        #expect(webAccess(.connected(checkedAt: fiveDaysAgo)).detail
            == "Checked 19 Dec at 09:00. Popularity comes from Web Access.")
        #expect(webAccess(.connected(checkedAt: fiveDaysAgo), hasKey: true).detail == "Checked 19 Dec at 09:00.")
        #expect(webAccess(.notChecked).title == "Not checked yet")
    }

    // MARK: Errors

    @Test
    func anErrorWithoutATechnicalTextShowsItsSentenceAsDetails() {
        #expect(ErrorText.technicalDetails(of: OpenASOError.providerUnavailable("HTTP 503")) == "HTTP 503")
        #expect(!ErrorText.technicalDetails(of: OpenASOError.rateLimited).isEmpty)
    }

    // MARK: HTTP server

    @Test
    func aFailedServerSaysWhatToDo() {
        let status = HTTPServerStatus.status(for: .failed("Address already in use"))

        #expect(status.kind == .failed)
        #expect(status.detail == "Another app may be using its port. Choose another port and try again.")
        #expect(status.technicalDetails == "Address already in use")
    }

    // MARK: Places

    @Test
    func everyPlaceBelongsToATab() {
        #expect(AppleAdsSettingsFocusSection.dailyRefresh.tab == .general)
        #expect(AppleAdsSettingsFocusSection.analytics.tab == .general)
        #expect(AppleAdsSettingsFocusSection.appleAds.tab == .appleAds)
        #expect(AppleAdsSettingsFocusSection.platformAPI.tab == .appleAds)
        #expect(AppleAdsSettingsFocusSection.webSession.tab == .appleAds)
        #expect(AppleAdsSettingsFocusSection.appStoreConnect.tab == .appStoreConnect)
        #expect(AppleAdsSettingsFocusSection.mcpServer.tab == .mcpServer)
    }

    private func savedKey(_ check: SavedKeyCheck?, isChecking: Bool = false) -> SettingsStatus {
        .savedKey(check, isChecking: isChecking, now: Self.now, calendar: Self.calendar, locale: Self.locale)
    }

    private func appleAdsKey(account: String?, usesWebAccess: Bool) -> SettingsStatus {
        AppleAdsSettingsStatus.key(
            check: SavedKeyCheck(date: fiveDaysAgo), isChecking: false, accountName: account,
            usesWebAccess: usesWebAccess, now: Self.now, calendar: Self.calendar, locale: Self.locale
        )
    }

    private func webAccess(
        _ state: AppleAdsConnectionState, hasKey: Bool = false, hasSavedLogin: Bool = false
    ) -> SettingsStatus {
        AppleAdsSettingsStatus.webAccess(
            state, hasKey: hasKey, hasSavedLogin: hasSavedLogin,
            now: Self.now, calendar: Self.calendar, locale: Self.locale
        )
    }
}
