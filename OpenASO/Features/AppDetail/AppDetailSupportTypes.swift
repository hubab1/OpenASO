import Foundation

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
