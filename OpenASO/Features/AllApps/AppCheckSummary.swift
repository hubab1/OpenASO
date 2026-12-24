import Foundation

/// What the last check of an app's keywords found, for its row in the sidebar.
/// It counts the same as "Since Last Check" on the page of the app.
struct AppCheckSummary: Equatable, Sendable {
    var keywordCount = 0
    /// How many keywords did what. Those without two checks are missing.
    var changes: [KeywordChange: Int] = [:]
    var lastCheckedAt: Date?

    mutating func add(_ keyword: TrackedKeywordChecks) {
        keywordCount += 1
        let lastChecks = keyword.checks.suffix(2)
        if let date = lastChecks.last?.searchedAt { lastCheckedAt = max(date, lastCheckedAt ?? date) }
        if lastChecks.count == 2 { changes[KeywordChange(lastChecks), default: 0] += 1 }
    }

    static func summaries(of keywords: [TrackedKeywordChecks]) -> [Int64: AppCheckSummary] {
        keywords.reduce(into: [:]) { $0[$1.appStoreID, default: AppCheckSummary()].add($1) }
    }
}

extension AppCheckSummary {
    /// "2 dropped out, 3 up", "No change", "36 keywords" or "No keywords yet".
    var text: String {
        if keywordCount == 0 { return "No keywords yet" }
        let facts = facts
        if !facts.isEmpty {
            // The two worst ones, in their usual order.
            let shown = Set(KeywordChange.worstFirst.filter { facts[$0] != nil }.prefix(2))
            return Self.text(for: facts.filter { shown.contains($0.key) })
        }
        // Ranks from different lists can't be compared.
        return changes[.same] == nil ? keywordCountText : "No change"
    }

    /// "36 keywords, checked today at 05:12", and above it everything that did
    /// not fit into the row.
    func help(now: Date = .now) -> String {
        let facts = facts
        let allFacts = facts.count > 2 ? Self.text(for: facts) : nil
        let checked = lastCheckedAt.map { ", checked \(DisplayText.dayAndTime($0, now: now))" } ?? ""
        return [allFacts, keywordCount == 0 ? nil : keywordCountText + checked]
            .compactMap { $0 }
            .joined(separator: "\n")
    }

    private var keywordCountText: String { DisplayText.count(keywordCount, "keyword") }

    private var facts: [KeywordChange: Int] {
        changes.filter { KeywordChange.worstFirst.contains($0.key) }
    }

    private static func text(for facts: [KeywordChange: Int]) -> String {
        KeywordChange.moves
            .compactMap { change in facts[change].map { "\($0.formatted()) \(change.moveTitle.lowercased())" } }
            .joined(separator: ", ")
    }
}

extension KeywordChange {
    /// The changes worth a look, in the order in which they are listed.
    static let moves: [KeywordChange] = [.droppedOut, .up, .down, .new]
    fileprivate static let worstFirst: [KeywordChange] = [.droppedOut, .down, .up, .new]

    var moveTitle: String {
        switch self {
        case .up: "Up"
        case .down: "Down"
        case .droppedOut: "Dropped out"
        case .new: "New"
        case .same: "No Change"
        case .unknown: "Unknown"
        }
    }
}
