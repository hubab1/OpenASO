import Foundation

/// What the card about App Store information says.
struct AppMetadataRefreshTexts: Equatable {
    let title: String
    let text: String?
    var reasons: [String] = []
    /// One line per country, when they do not all have the same reason.
    var details: String?

    init(
        batch: AppMetadataRefreshProgressStore.Batch, status: AppMetadataRefreshProgressStore.Status, appName: String
    ) {
        let name = DisplayText.shortAppName(appName)
        let total = batch.storefronts.count
        let progress = "\(batch.completedStorefrontCount.formatted()) of \(DisplayText.count(total, "country", "countries"))"

        guard !status.isRunning else {
            title = batch.presentationScope == .trackedApp
                ? "Refreshing App Store Information" : "Refreshing Competitor Information"
            text = status == .cancelling ? "Stopping" : total == 0 ? name : "\(name): \(progress)"
            return
        }
        title = name
        switch status {
        case .cancelled:
            text = total == 0 ? "Stopped." : "Stopped. App Store information of \(progress) updated."
        case .partial, .failed:
            text = Self.summary(of: batch)
            let failures = Self.failures(in: batch)
            let messages = [batch.error?.message].compactMap(\.self) + failures.map(\.reason.message)
            reasons = messages.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
            details = Self.details(batch: batch, failures: failures)
        default:
            text = "App Store information updated"
        }
    }

    private static func summary(of batch: AppMetadataRefreshProgressStore.Batch) -> String {
        let total = batch.storefronts.count
        let open = batch.openStorefronts.count
        let hasNothing = !batch.storefronts.contains {
            $0.state == .completed(.succeeded) || $0.state == .completed(.partial)
        }
        if hasNothing { return "App Store information could not be updated" }
        let isAll = open == total
        return total == 1
            ? "App Store information is not complete"
            : "App Store information is not complete in \(isAll ? "" : "\(open.formatted()) of ")\(DisplayText.count(total, "country", "countries"))"
    }

    private struct Failure {
        let country: String
        let reason: ErrorText
    }

    /// The first reason of each country.
    private static func failures(in batch: AppMetadataRefreshProgressStore.Batch) -> [Failure] {
        batch.storefronts.compactMap { row in
            row.providers.lazy.compactMap { provider -> ErrorText? in
                if case .failed(let failure) = provider.state { ErrorText(failure.error) } else { nil }
            }.first.map { Failure(country: StorefrontCatalog.country(row.storefront).name, reason: $0) }
        }
    }

    private static func details(
        batch: AppMetadataRefreshProgressStore.Batch, failures: [Failure]
    ) -> String? {
        let lines = failures.map { failure in
            "\(failure.country): \([failure.reason.message, failure.reason.details].compactMap(\.self).joined(separator: " "))"
        } + [batch.error?.details].compactMap(\.self)
        // With one country the reason says it all.
        guard batch.storefronts.count > 1 || failures.contains(where: { $0.reason.details != nil }) || failures.isEmpty else {
            return nil
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }
}

extension AppMetadataRefreshProgressStore {
    /// Whether another try would help.
    var hasProblem: Bool { status == .partial || status == .failed }

    /// For the sign in the sidebar. Nil when the information of this app is up to date.
    func problemText(ofApp appStoreID: Int64) -> String? {
        guard hasProblem, let batch, batch.request.appStoreID == appStoreID else { return nil }
        let texts = AppMetadataRefreshTexts(batch: batch, status: status, appName: "")
        return ([texts.text].compactMap(\.self) + texts.reasons).joinedSentences
    }
}
