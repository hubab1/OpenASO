import Foundation

/// What Add App says when a search found nothing: what was searched for, where, and what can help.
struct NoAppsText: Equatable {
    let title: String
    let place: String
    let advice: String
    /// The country a pasted link comes from, when the app was looked up in another one.
    let countryInLink: StorefrontDefinition?

    init(_ search: AppSearch) {
        let country = StorefrontCatalog.country(search.countryCode)

        switch search.input {
        case .app(let id, let codeInLink):
            countryInLink = codeInLink.flatMap { $0 == country.code ? nil : StorefrontCatalog.country($0) }
            title = "App Not Found"
            place = "App ID \(id) · \(country.name)"
            advice = if countryInLink == nil {
                "The app may not be available in this country. Choose another country, or check the ID."
            } else {
                "The link comes from another country. The app may only be available there."
            }
        case .name(let name):
            countryInLink = nil
            title = "No Results for “\(name)”"
            place = "\(search.device.displayName) · \(country.name)"
            advice = "Check the spelling, or try another device or country."
        case .unsupported(let link):
            countryInLink = nil
            title = "App Not Found"
            place = country.name
            advice = link.message
        }
    }
}
