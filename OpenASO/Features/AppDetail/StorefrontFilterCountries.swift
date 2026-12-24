import Foundation

extension StorefrontFilter {
    /// Nil for all countries.
    var storefrontCode: String? {
        switch self {
        case .all:
            return nil
        case .storefront(let code, _):
            return code
        }
    }

    var definitions: [StorefrontDefinition] {
        switch self {
        case .all:
            return StorefrontCatalog.definitions
        case .storefront(let code, let title):
            let code = code.lowercased()
            return [
                StorefrontCatalog.definitionsByCode[code]
                    ?? StorefrontDefinition(code: code, name: shortTitle, flagEmoji: icon, title: title)
            ]
        }
    }
}
