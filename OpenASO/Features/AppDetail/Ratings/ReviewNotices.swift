import SwiftUI

/// What stands between the filters and the reviews. Most of the time that is nothing.
struct ReviewNotices: View {
    let list: ReviewListModel
    let appStoreID: Int64
    /// Nil for all countries.
    let storefrontCode: String?
    let appStoreConnectStatus: RatingsAppStoreConnectStatus
    let checkAppStoreConnect: () -> Void
    let translateShownReviews: () -> Void
    /// The title of a review that was just answered and left the list for that reason.
    @Binding var answeredTitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // App Store Connect sends all reviews at once.
            if appStoreConnectStatus != .owned {
                ReviewCoverageRow(appStoreID: appStoreID, storefrontCode: storefrontCode)
            }

            VStack(alignment: .leading, spacing: 10) {
                AppStoreConnectNotice(
                    appStoreID: appStoreID,
                    status: appStoreConnectStatus,
                    hasOnlyPublicReviews: list.summary.totalCount > 0 && !list.summary.hasAppStoreConnectReviews,
                    checkAgain: checkAppStoreConnect
                )
                .id(appStoreID)

                if let answeredTitle {
                    MessageRow(.done, "Your reply to “\(answeredTitle)” was sent. It can take up to 24 hours to appear.") {
                        self.answeredTitle = nil
                    }
                }

                ReviewTranslationNotice(list: list, translateShownReviews: translateShownReviews)
            }
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Offers to connect App Store Connect, or says why replies don't work.
/// An app that is connected needs no line, because its reviews have reply buttons.
private struct AppStoreConnectNotice: View {
    @Environment(AppServices.self) private var services
    @Environment(\.openSettings) private var openSettings

    let appStoreID: Int64
    let status: RatingsAppStoreConnectStatus
    let hasOnlyPublicReviews: Bool
    let checkAgain: () -> Void

    @CodableAppStorage("appsOfOtherDevelopers", defaultValue: [], store: .openASOShared)
    private var appsOfOthers: Set<Int64>

    /// Whether the person asked for the check, so that its line shows at once.
    @State private var isTryingAgain = false

    var body: some View {
        switch status {
        case .notConnected where !appsOfOthers.contains(appStoreID):
            MessageRow(
                .info, "Is this your app? Connect App Store Connect to reply.",
                action: .init("Connect…", perform: openAppStoreConnectSettings),
                closeTitle: "Not My App", close: hide
            )
        case .checking where !appsOfOthers.contains(appStoreID):
            AppStoreConnectCheckLine(delay: isTryingAgain ? .zero : .seconds(1))
        case .failed(let failure) where !appsOfOthers.contains(appStoreID):
            AppStoreConnectFailureRow(failure: failure, closeTitle: "Not My App", close: hide) {
                isTryingAgain = true
                checkAgain()
            }
        case .owned where hasOnlyPublicReviews:
            PublicReviewsNotice(appStoreID: appStoreID)
        case .notConnected, .checking, .failed, .owned, .otherAccount:
            EmptyView()
        }
    }

    private func hide() {
        appsOfOthers.insert(appStoreID)
    }

    private func openAppStoreConnectSettings() {
        services.settingsStore.requestSettingsFocus(.appStoreConnect)
        openSettings()
    }
}

/// Appears only when the check takes longer than a moment.
private struct AppStoreConnectCheckLine: View {
    let delay: Duration
    @State private var isVisible = false

    var body: some View {
        // The stack stays when it is empty, which keeps the task running.
        ZStack {
            if isVisible {
                ProgressLine(text: "Checking App Store Connect…")
            }
        }
        .task {
            try? await Task.sleep(for: delay)
            isVisible = !Task.isCancelled
        }
    }
}

/// A small spinner with what is going on.
private struct ProgressLine: View {
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(text).captionText()
        }
        .frame(minHeight: 20)
    }
}

/// An own app of which only the public reviews are stored. They cannot be answered.
private struct PublicReviewsNotice: View {
    @Environment(AppServices.self) private var services
    @Environment(AppDetailRefreshModel.self) private var refresh

    let appStoreID: Int64

    var body: some View {
        // This changes many times during a refresh, so nothing else reads it.
        if services.ownReviewDownload.waitingAppIDs.contains(appStoreID) {
            ProgressLine(text: services.ownReviewDownload.state.progressText)
        } else if ReviewLoading(services.refreshProgressStore.activeRefresh, appStoreID: appStoreID) != nil {
            ProgressLine(text: "Loading your reviews from App Store Connect…")
        } else {
            HStack(alignment: .firstTextBaseline) {
                MessageRow(.info, "This is your app. Refresh to load its reviews from App Store Connect, then you can reply.")
                Button("Refresh") {
                    refresh.start(.app, appStoreID: appStoreID, workspace: .ratings, services: services)
                }
                .controlSize(.small)
                .disabled(refresh.isBusy(services))
            }
        }
    }
}

/// Why App Store Connect refused something, with the button that helps.
struct AppStoreConnectFailureRow: View {
    @Environment(AppServices.self) private var services
    @Environment(\.openSettings) private var openSettings

    let failure: AppStoreConnectFailure
    var closeTitle = "Close"
    var close: (() -> Void)?
    let tryAgain: () -> Void

    var body: some View {
        MessageRow(error: failure.text, action: action, closeTitle: closeTitle, close: close)
    }

    private var action: MessageRow.Action {
        guard failure.isAboutKey else { return .tryAgain(tryAgain) }
        return .init("Open Settings…") {
            services.settingsStore.requestSettingsFocus(.appStoreConnect)
            openSettings()
        }
    }
}

/// The end of Apple's public list, and the button that translates all reviews in the list.
private struct ReviewTranslationNotice: View {
    let list: ReviewListModel
    let translateShownReviews: () -> Void

    @AppStorage("hidesTranslationRequirements", store: .openASOShared) private var hidesRequirements = false

    var body: some View {
        let translator = list.translator
        let canTranslateSeveral = translator.untranslated(list.reviews).count > 1

        if list.summary.reachesPublicLimit || canTranslateSeveral || translator.batch != nil {
            HStack(spacing: 12) {
                if list.summary.reachesPublicLimit {
                    Text("Apple shares only the newest 500 public reviews per country.")
                        .captionText()
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if case .running(let number, let count) = translator.batch {
                    ProgressLine(text: "Translating \(number.formatted()) of \(DisplayText.count(count, "review"))…")
                    Button("Stop", action: translator.stop)
                } else if canTranslateSeveral {
                    Button("Translate Shown Reviews", action: translateShownReviews)
                }
            }
            .controlSize(.small)
        }

        if case .failed(let error) = translator.batch {
            MessageRow(error: error, action: .tryAgain(translateShownReviews), close: translator.stop)
        }

        if !translator.isAvailable, !hidesRequirements, list.reviews.contains(where: { translator.language.isForeign($0) == true }) {
            MessageRow(.info, "Translation needs macOS 26 and Apple Intelligence.") { hidesRequirements = true }
        }
    }
}
