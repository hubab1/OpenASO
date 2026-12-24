import SwiftUI

/// The line above the pages of an app: what the last refresh could not update,
/// or what is missing. It shows the most important message of the page.
struct AppDetailProblemRow: View {
    @Environment(AppServices.self) private var services
    @Environment(\.openSettings) private var openSettings

    /// The newest failure of each app whose line a person closed.
    @CodableAppStorage("closedKeywordFailuresByApp", defaultValue: [:], store: .openASOShared)
    private var closedFailures: [String: Date]
    @AppStorage("hasClosedAppleAdsHint", store: .openASOShared)
    private var hasClosedAppleAdsHint = false

    let app: AppDetailRefreshAppSnapshot
    let workspace: KeywordWorkspaceModel
    let options: AppDetailOptions
    let refresh: AppDetailRefreshModel

    var body: some View {
        VStack(spacing: 0) {
            if let message {
                row(for: message)
                    .environment(\.announcesFailures, !message.isInSidebar)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 9)
                Divider()
            }
        }
        .onChange(of: workspace.failedChecks.isEmpty) { _, isEmpty in
            // The list would be empty once these keywords were updated.
            if isEmpty, options.keywordState.showsOnlyFailedChecks {
                options.keywordState.showsOnlyFailedChecks = false
            }
        }
    }

    private var message: AppDetailMessage? {
        let problem = refresh.problems[app.appStoreID]
        return switch options.workspaceView {
        case .keywords:
            .forKeywords(
                problem: problem,
                // Without any keywords the page itself says this.
                loadError: workspace.rows == nil ? nil : workspace.loadError,
                failures: openFailures,
                appleAds: services.appleAdsPopularityAccess,
                offersAppleAds: !hasClosedAppleAdsHint && workspace.isMissingPopularity
            )
        case .ratings:
            .forRatings(problem: problem)
        }
    }

    /// Nil when a person closed their line, and no other keyword failed since then.
    private var openFailures: KeywordFailures? {
        guard let failures = KeywordFailures(
            workspace.failedChecks, in: options.storefront, countryCounts: workspace.countryCounts
        ) else { return nil }
        let closedFailure = closedFailures["\(app.appStoreID)"] ?? .distantPast
        return failures.lastFailedAt > closedFailure ? failures : nil
    }

    @ViewBuilder
    private func row(for message: AppDetailMessage) -> some View {
        switch message {
        case .refreshFailed(let error):
            MessageRow(error: error, action: tryFailedPartsAgain, close: closeProblem)
        case .readingFailed(let error):
            MessageRow(error: error, action: .tryAgain { Task { await workspace.reload() } })
        case .keywordsNotRefreshed(let failures):
            MessageRow(
                .failed, failures.text.message, details: failures.text.details,
                action: tryAgain { start(.keywords(failures.keywordIDs)) },
                otherAction: showAction(for: failures)
            ) {
                closedFailures["\(app.appStoreID)"] = failures.lastFailedAt
                closeProblem()
            }
        case .appleAdsExpired:
            MessageRow(
                .needsYou, "Your Apple Ads sign-in has expired, so popularity can't be updated.",
                action: .init("Sign In Again…") { openAppleAdsSettings(.webSession) }
            )
        case .appleAdsRefused:
            MessageRow(
                .failed, "Apple Ads doesn't accept your key, so popularity can't be updated.",
                action: .init("Open Settings…") { openAppleAdsSettings(.platformAPI) }
            )
        case .popularityNotRefreshed(let error):
            MessageRow(
                .failed, "Popularity could not be updated.", details: error.fullText,
                action: tryFailedPartsAgain, close: closeProblem
            )
        case .informationNotRefreshed(let error):
            MessageRow(
                .failed, "App Store information could not be updated.", details: error.fullText,
                action: tryFailedPartsAgain, close: closeProblem
            )
        case .appleAdsMissing:
            MessageRow(
                .info, "Connect Apple Ads to see popularity.",
                action: .init("Connect…") { openAppleAdsSettings(.appleAds) }
            ) {
                hasClosedAppleAdsHint = true
            }
        case .ratingsNotRefreshed(let error):
            MessageRow(
                .failed, "Some ratings or reviews could not be updated.", details: error.fullText,
                action: tryFailedPartsAgain, close: closeProblem
            )
        }
    }

    // MARK: - Actions

    /// Only one refresh runs at a time.
    private func tryAgain(_ action: @escaping () -> Void) -> MessageRow.Action {
        .tryAgain(isEnabled: !refresh.isRefreshing, action)
    }

    private var tryFailedPartsAgain: MessageRow.Action {
        tryAgain { refresh.tryAgain([app.appStoreID], services: services) }
    }

    private func start(_ scope: AppDetailManualRefreshScope) {
        refresh.start(scope, appStoreID: app.appStoreID, workspace: options.workspaceView, services: services)
    }

    /// Nil when the list has only these keywords already.
    private func showAction(for failures: KeywordFailures) -> MessageRow.Action? {
        guard !options.keywordState.showsOnlyFailedChecks, failures.keywordIDs.count < failures.keywordCount else {
            return nil
        }
        return .init("Show") { options.showFailedChecks() }
    }

    private func closeProblem() {
        refresh.closeProblem(ofApp: app.appStoreID, on: options.workspaceView)
    }

    private func openAppleAdsSettings(_ section: AppleAdsSettingsFocusSection) {
        services.settingsStore.requestSettingsFocus(section)
        openSettings()
    }
}

private extension AppServices {
    var appleAdsPopularityAccess: AppleAdsPopularityAccess {
        // A Keychain that could not be read yet is no reason to ask for a sign-in.
        if keywordPopularityAccess == .refused {
            .refused
        } else if hasAppleAdsPopularityConnection || appleAdsWebSessionStore.hasPendingTransientReadRecovery {
            .connected
        } else if appleAdsWebSessionStore.hasSession {
            .expired
        } else {
            .missing
        }
    }
}

private extension KeywordWorkspaceModel {
    /// The app has keywords, and none of them has a popularity.
    var isMissingPopularity: Bool { !(rows ?? []).isEmpty && !hasPopularity }
}

private extension ErrorText {
    var fullText: String {
        [message, details].compactMap(\.self).joined(separator: "\n")
    }
}
