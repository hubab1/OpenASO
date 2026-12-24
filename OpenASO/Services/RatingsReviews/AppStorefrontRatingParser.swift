import Foundation

struct AppStorefrontRatingParser {
    func storefrontCode(html: String, responseURL: URL?) -> String? {
        let patterns = [
            #"<link[^>]+rel=["']canonical["'][^>]+href=["']https://apps\.apple\.com/([a-z]{2})/app"#,
            #"<meta[^>]+property=["']og:url["'][^>]+content=["']https://apps\.apple\.com/([a-z]{2})/app"#,
            #""canonicalURL"\s*:\s*"https://apps\.apple\.com/([a-z]{2})/app"#,
            #""storeFront"\s*:\s*"([a-z]{2})""#,
            #""storefront"\s*:\s*"([a-z]{2})""#
        ]

        for pattern in patterns {
            guard
                let match = firstMatch(pattern: pattern, in: html),
                match.count > 1
            else {
                continue
            }

            return match[1].lowercased()
        }

        return storefrontCode(from: responseURL)
    }

    func ratingCounts(in html: String) -> AppStoreRatingCounts? {
        guard
            let match = firstMatch(pattern: #""ratingCounts"\s*:\s*\[([0-9.,\s]+)\]"#, in: html),
            match.count > 1
        else {
            return nil
        }

        return AppStoreRatingCounts(appStoreDescendingCounts: match[1].split(separator: ",").compactMap {
            Double($0.trimmingCharacters(in: .whitespacesAndNewlines))
        })
    }

    private func firstMatch(pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }

        let range = NSRange(text.startIndex ..< text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range) else {
            return nil
        }

        return (0 ..< match.numberOfRanges).compactMap { index in
            guard let range = Range(match.range(at: index), in: text) else {
                return nil
            }
            return String(text[range])
        }
    }

    private func storefrontCode(from url: URL?) -> String? {
        guard
            let url,
            url.host?.lowercased() == "apps.apple.com"
        else {
            return nil
        }

        let components = url.pathComponents
        guard components.count > 1 else {
            return nil
        }

        let code = components[1].lowercased()
        guard code.count == 2, code.allSatisfy(\.isLetter) else {
            return nil
        }

        return code
    }
}
