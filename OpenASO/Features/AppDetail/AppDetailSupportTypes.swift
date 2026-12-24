import Foundation
import SwiftData

struct KeywordWorkspaceState: Equatable {
    var period = Period.last7Days
    var selectedPlatformFilter = PlatformFilter.all
    var popularityFilterRange = MetricFilterRange.popularity.defaultRange
    var difficultyFilterRange = MetricFilterRange.difficulty.defaultRange
    var positionFilterRange = MetricFilterRange.position.defaultRange
    var changeFilterRange = MetricFilterRange.change.defaultRange
    var showsOnlyChangedKeywords = false

    var hasActiveFilters: Bool {
        selectedPlatformFilter != .all
            || !MetricFilterRange.popularity.isDefault(popularityFilterRange)
            || !MetricFilterRange.difficulty.isDefault(difficultyFilterRange)
            || !MetricFilterRange.position.isDefault(positionFilterRange)
            || !MetricFilterRange.change.isDefault(changeFilterRange)
            || showsOnlyChangedKeywords
    }

    mutating func resetFilters() {
        selectedPlatformFilter = .all
        popularityFilterRange = MetricFilterRange.popularity.defaultRange
        difficultyFilterRange = MetricFilterRange.difficulty.defaultRange
        positionFilterRange = MetricFilterRange.position.defaultRange
        changeFilterRange = MetricFilterRange.change.defaultRange
        showsOnlyChangedKeywords = false
    }
}

enum PlatformFilter: Identifiable, Equatable, Hashable, CaseIterable {
    case all
    case platform(AppPlatform)

    static var allCases: [PlatformFilter] {
        [.all] + AppPlatform.allCases.map(PlatformFilter.platform)
    }

    var id: String {
        switch self {
        case .all:
            return "all"
        case .platform(let platform):
            return platform.rawValue
        }
    }

    var title: String {
        switch self {
        case .all:
            return "All Devices"
        case .platform(let platform):
            return platform.displayName
        }
    }

    var systemImage: String {
        switch self {
        case .all:
            return "rectangle.stack"
        case .platform(let platform):
            return platform.systemImage
        }
    }

    func matches(_ platform: AppPlatform) -> Bool {
        switch self {
        case .all:
            return true
        case .platform(let selectedPlatform):
            return selectedPlatform == platform
        }
    }
}

enum MetricFilterRange {
    case popularity
    case difficulty
    case position
    case change

    var title: String {
        switch self {
        case .popularity:
            return "Popularity"
        case .difficulty:
            return "Difficulty"
        case .position:
            return "Position"
        case .change:
            return "Change"
        }
    }

    var bounds: ClosedRange<Double> {
        switch self {
        case .popularity, .difficulty:
            return 0...100
        case .position:
            return 1...300
        case .change:
            return -100...100
        }
    }

    var defaultRange: ClosedRange<Double> {
        bounds
    }

    var step: Double {
        1
    }

    func isDefault(_ range: ClosedRange<Double>) -> Bool {
        range.lowerBound <= defaultRange.lowerBound && range.upperBound >= defaultRange.upperBound
    }

    /// A missing value only passes a filter that was left alone.
    func matches(_ value: Int?, in range: ClosedRange<Double>) -> Bool {
        isDefault(range) || value.map { range.contains(Double($0)) } == true
    }
}

enum StorefrontFilter: Identifiable, Equatable {
    case all
    case storefront(code: String, title: String)

    var id: String {
        switch self {
        case .all:
            return "all"
        case .storefront(let code, _):
            return code
        }
    }

    var title: String {
        switch self {
        case .all:
            return "All Countries"
        case .storefront(_, let title):
            return title
        }
    }

    var shortTitle: String {
        switch self {
        case .all:
            return "All Countries"
        case .storefront(let code, let title):
            return title
                .replacingOccurrences(of: icon, with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .nilIfEmpty ?? code.uppercased()
        }
    }

    var icon: String {
        switch self {
        case .all:
            return "🌎"
        case .storefront(_, let title):
            return title.split(separator: " ").first.map(String.init) ?? "🌐"
        }
    }

    func matches(_ storefront: String) -> Bool {
        switch self {
        case .all:
            return true
        case .storefront(let code, _):
            return code == storefront
        }
    }

    static func options(from storefronts: [Storefront]) -> [StorefrontFilter] {
        [.all] + storefronts.map { .storefront(code: $0.code, title: $0.title) }
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
