import Foundation

enum KeywordResearchPageLoadState: Equatable, Sendable {
    case idle
    case loading
    case loaded
    case loadingNextPage
    case failed(KeywordResearchErrorPresentation)

    var isLoading: Bool {
        switch self {
        case .loading, .loadingNextPage:
            return true
        case .idle, .loaded, .failed:
            return false
        }
    }
}

enum KeywordResearchRefreshState<Value: Equatable & Sendable>: Equatable, Sendable {
    case idle
    case refreshing(previous: Value?)
    case current(Value)
    case failed(previous: Value?, KeywordResearchErrorPresentation)

    var value: Value? {
        switch self {
        case .idle:
            return nil
        case .refreshing(let previous), .failed(let previous, _):
            return previous
        case .current(let value):
            return value
        }
    }

    var isRefreshing: Bool {
        if case .refreshing = self { return true }
        return false
    }
}

struct KeywordResearchProjectDraft: Equatable, Identifiable, Sendable {
    let id: UUID
    var name: String
    var bundleID: String
    var defaultStorefront: String
    var defaultPlatform: AppPlatform
    var notes: String

    init(
        id: UUID = UUID(),
        name: String = "",
        bundleID: String = "",
        defaultStorefront: String = "us",
        defaultPlatform: AppPlatform = .iphone,
        notes: String = ""
    ) {
        self.id = id
        self.name = name
        self.bundleID = bundleID
        self.defaultStorefront = defaultStorefront
        self.defaultPlatform = defaultPlatform
        self.notes = notes
    }

    init(project: KeywordResearchProjectSnapshot) {
        self.init(
            id: project.id,
            name: project.name,
            bundleID: project.bundleID ?? "",
            defaultStorefront: project.defaultStorefront,
            defaultPlatform: project.defaultPlatform,
            notes: project.notes
        )
    }
}

enum KeywordResearchErrorKind: String, Equatable, Hashable, Sendable {
    case validation
    case limitReached
    case notFound
    case conflict
    case networkUnavailable
    case rateLimited
    case providerUnavailable
    case unexpected
}

/// A fixed text about an error, without the words of servers and libraries.
struct KeywordResearchErrorPresentation: Equatable, Identifiable, Sendable {
    let kind: KeywordResearchErrorKind
    let title: String
    let message: String
    let recoverySuggestion: String?

    var id: String { kind.rawValue }

    var accessibilityLabel: String {
        [title, message, recoverySuggestion]
            .compactMap(\.self)
            .map { $0.last?.isPunctuation == true ? $0 : $0 + "." }
            .joined(separator: " ")
    }

    static func presenting(_ error: Error) -> Self {
        switch error {
        case let error as KeywordResearchProjectStoreError:
            presenting(error)
        case let error as KeywordResearchMetricsWorkflowError:
            switch error {
            case .tooManyKeywords(let maximum):
                keywordLimit(maximum)
            }
        case let error as OpenASOError:
            presenting(error)
        case URLError.notConnectedToInternet:
            presenting(OpenASOError.networkUnavailable)
        case let error as URLError:
            presenting(OpenASOError.providerUnavailable(error.localizedDescription))
        default:
            unexpected
        }
    }
}

extension ErrorText {
    /// What happened to a project or its keywords, and what to do about it.
    /// Errors nobody can explain in plain words keep their own text as details.
    static func research(_ error: Error) -> ErrorText {
        let presentation = KeywordResearchErrorPresentation.presenting(error)
        let details: String? = switch presentation.kind {
        case .providerUnavailable, .unexpected: error.localizedDescription
        default: nil
        }
        return ErrorText(
            [presentation.message, presentation.recoverySuggestion].compactMap(\.self).joined(separator: " "),
            details: details
        )
    }
}

extension KeywordResearchKeywordSnapshot {
    /// The keyword with its country and device, for VoiceOver.
    var keywordResearchAccessibilityLabel: String {
        "\(term), \(StorefrontCatalog.country(storefront).name), \(platform.displayName)"
    }
}

private extension KeywordResearchErrorPresentation {
    static func presenting(_ error: KeywordResearchProjectStoreError) -> Self {
        switch error {
        case .invalidName:
            validation("The name is empty or too long.")
        case .invalidBundleID:
            validation("The bundle ID is too long.")
        case .invalidStorefront:
            validation("Choose a country.")
        case .invalidTerm:
            validation("The keyword is empty or too long.")
        case .invalidNotes:
            validation("The note is too long. Shorten it and try again.")
        case .invalidOffset, .invalidLimit:
            unexpected
        case .projectLimitReached(let maximum):
            Self(
                kind: .limitReached,
                title: "Too Many Projects",
                message: "You already have \(maximum.formatted()) projects, which is the maximum.",
                recoverySuggestion: "Delete one of them first."
            )
        case .keywordLimitReached(_, let maximum):
            keywordLimit(maximum)
        case .projectNotFound:
            notFound("This project no longer exists.")
        case .keywordNotFound:
            notFound("This keyword is no longer in the project.")
        case .keywordExists:
            validation("This keyword is already in the project for the same country and device.")
        case .staleProjectRevision:
            conflict("This project changed in the meantime.")
        case .staleKeywordRevision:
            conflict("This keyword changed in the meantime.")
        }
    }

    static func presenting(_ error: OpenASOError) -> Self {
        switch error {
        case .emptyQuery:
            validation("Enter a keyword.")
        case .invalidAppStoreID:
            validation("This App Store ID doesn't exist.")
        case .appNotFound:
            notFound("The App Store doesn't have this app.")
        case .networkUnavailable:
            Self(
                kind: .networkUnavailable,
                title: "No Internet Connection",
                message: "Your Mac is offline.",
                recoverySuggestion: "Connect to the internet and try again."
            )
        case .rateLimited:
            Self(
                kind: .rateLimited,
                title: "Too Many Requests",
                message: "The App Store got too many requests.",
                recoverySuggestion: "Wait a few minutes and try again."
            )
        default:
            Self(
                kind: .providerUnavailable,
                title: "No Results",
                message: "The App Store didn't send results.",
                recoverySuggestion: "Try again later."
            )
        }
    }

    static func validation(_ message: String) -> Self {
        Self(kind: .validation, title: "Check Your Input", message: message, recoverySuggestion: nil)
    }

    static func keywordLimit(_ maximum: Int) -> Self {
        Self(
            kind: .limitReached,
            title: "Too Many Keywords",
            message: "A project can have up to \(maximum.formatted()) keywords.",
            recoverySuggestion: "Remove some, or start another project."
        )
    }

    static func notFound(_ message: String) -> Self {
        Self(kind: .notFound, title: "Not Found", message: message, recoverySuggestion: nil)
    }

    static func conflict(_ message: String) -> Self {
        Self(kind: .conflict, title: "Changed in the Meantime", message: message, recoverySuggestion: "Try again.")
    }

    static let unexpected = Self(
        kind: .unexpected,
        title: "Something Went Wrong",
        message: "This didn't work.",
        recoverySuggestion: "Try again."
    )
}
