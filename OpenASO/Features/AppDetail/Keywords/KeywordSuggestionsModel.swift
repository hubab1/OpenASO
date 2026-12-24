import Foundation
import Observation

/// Collects keywords that a person could add to an app: at once those that
/// OpenASO knows, later those that Apple Ads suggests.
@Observable
@MainActor
final class KeywordSuggestionsModel {
    typealias Load = @Sendable (KeywordMarket) async throws -> [KeywordSuggestion]

    /// The most suggestions on screen.
    static let limit = 20
    /// Apple needs some seconds. Until then only a few suggestions show, so that
    /// Apple's can follow them on the first lines.
    private static let limitWhileWaiting = 6

    private(set) var market: KeywordMarket?
    /// The keywords the app has already.
    private var tracked = TrackedKeywordIndex()
    private var stored: [KeywordMarket: [KeywordSuggestion]] = [:]
    /// By country, because Apple does not distinguish devices. Empty after a failure.
    private var fromApple: [String: [KeywordSuggestion]] = [:]
    private var waitsForApple = false

    @ObservationIgnored private var requests: [String: Task<Void, Never>] = [:]

    /// Whether more suggestions may follow.
    var isLooking: Bool {
        guard let market else { return false }
        return stored[market] == nil || (waitsForApple && fromApple[market.country] == nil)
    }

    /// The best suggestions that the app does not track yet.
    ///
    /// - Parameter isListed: Whether the person has the keyword already.
    func suggestions(without isListed: (KeywordSuggestion, KeywordMarket) -> Bool) -> [KeywordSuggestion] {
        guard let market, let stored = stored[market]?.filter({ !isTracked($0, in: market) }) else { return [] }
        let first = stored.prefix(Self.limitWhileWaiting)
        let all = isLooking ? Array(first) : first + (fromApple[market.country] ?? []) + stored.dropFirst(first.count)
        var seen: Set<String> = []
        let new = all.filter { suggestion in
            seen.insert(suggestion.id).inserted && !isTracked(suggestion, in: market) && !isListed(suggestion, market)
        }
        return Array(new.prefix(Self.limit))
    }

    private func isTracked(_ suggestion: KeywordSuggestion, in market: KeywordMarket) -> Bool {
        tracked.contains(suggestion.keyword, country: market.country, platform: market.platform)
    }

    func update(rows: [KeywordWorkspaceRow]?) {
        tracked = TrackedKeywordIndex((rows ?? []).lazy.map(\.track))
    }

    /// Chooses the country. It stays as long as it is ticked, so that the
    /// suggestions don't change while a person ticks more countries.
    func choose(from countries: [String], appStoreID: Int64, platform: AppPlatform) {
        let country = countries.first { $0 == market?.country } ?? countries.first
        market = country.map { KeywordMarket(appStoreID: appStoreID, country: $0, platform: platform) }
    }

    /// Gets the suggestions for the chosen country and device.
    ///
    /// - Parameter askApple: Runs at most once for each country. Nil when Apple Ads is not connected.
    func load(stored loadStored: Load, askApple: Load?, delay: Duration = .milliseconds(500)) async {
        guard let market else { return }
        waitsForApple = askApple != nil
        if stored[market] == nil {
            let suggestions = (try? await loadStored(market)) ?? []
            guard !Task.isCancelled else { return }
            stored[market] = suggestions
        }
        guard let askApple, requests[market.country] == nil else { return }
        // Nobody waits for the countries that a person only passes.
        guard (try? await Task.sleep(for: delay)) != nil else { return }
        requests[market.country] = Task {
            let suggestions = try? await askApple(market)
            if !Task.isCancelled { fromApple[market.country] = suggestions ?? [] }
        }
    }

    func stop() {
        requests.values.forEach { $0.cancel() }
    }
}
