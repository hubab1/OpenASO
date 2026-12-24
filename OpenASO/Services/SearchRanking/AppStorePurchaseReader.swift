import Foundation

/// Reads the in-app purchases from an app's public App Store page.
///
/// The page carries its content as JSON in a script. Apple changes the shape of that JSON from time to time. A page that
/// promises purchases but has no list in a shape known here is an error, never an app without purchases.
struct AppStorePurchaseReader {
    private let appStoreID: String
    private var isPageOfApp = false
    /// Whether the page says that the app sells purchases. Nil when it says nothing about them.
    private var sellsPurchases: Bool?
    private var lists: [[VisibleProductPrice]] = []

    private init(appStoreID: Int64) {
        self.appStoreID = String(appStoreID)
    }

    /// The purchases in Apple's order. The list is empty only when the page says that the app sells none.
    static func purchases(on page: Data, of appStoreID: Int64) throws -> [VisibleProductPrice] {
        guard let content = content(of: page) else {
            throw VisibleProductPricingError.malformedResponse
        }
        var reader = AppStorePurchaseReader(appStoreID: appStoreID)
        reader.visit(content)
        guard reader.isPageOfApp else {
            throw VisibleProductPricingError.malformedResponse
        }
        switch (reader.sellsPurchases, reader.lists.count) {
        case (false, 0):
            return []
        case (true, 1), (nil, 1):
            return reader.lists[0]
        case (true, _):
            throw VisibleProductPricingError.unreadablePurchases
        // The page says nothing about purchases, or has lists that may be something else.
        default:
            throw VisibleProductPricingError.malformedResponse
        }
    }

    /// Searches the bytes, because a page has about a megabyte and most of it is this script.
    private static func content(of page: Data) -> Any? {
        guard let name = page.range(of: Data(#"id="serialized-server-data""#.utf8)),
              let tagEnd = page[name.upperBound...].range(of: Data(">".utf8)),
              let scriptEnd = page[tagEnd.upperBound...].range(of: Data("</script>".utf8)) else {
            return nil
        }
        return try? JSONSerialization.jsonObject(with: page[tagEnd.upperBound ..< scriptEnd.lowerBound])
    }

    private mutating func visit(_ value: Any) {
        if let list = value as? [Any] {
            for element in list { visit(element) }
        } else if let object = value as? [String: Any] {
            collect(from: object)
            for element in object.values { visit(element) }
        }
    }

    private mutating func collect(from object: [String: Any]) {
        switch object["$kind"] as? String {
        case "Lockup" where object["adamId"] as? String == appStoreID:
            isPageOfApp = true
        case "OfferDisplayProperties" where object["adamId"] as? String == appStoreID:
            // Similar apps on the page have such an object too, with their own ID.
            if let sells = object["hasInAppPurchases"] as? Bool {
                sellsPurchases = sells || sellsPurchases == true
            }
        case "Annotation":
            let purchases = Self.purchases(in: object)
            // A page may carry the same list twice.
            if !purchases.isEmpty, !lists.contains(purchases) { lists.append(purchases) }
        default:
            break
        }
    }

    /// Apple's lists had pairs directly in `items`, `textPairs` inside an item, or pairs in `items_V3`.
    private static func purchases(in annotation: [String: Any]) -> [VisibleProductPrice] {
        for key in ["items", "items_V3"] {
            let items = annotation[key] as? [[String: Any]] ?? []
            let purchases = items.flatMap(purchases(inItem:))
            if !purchases.isEmpty { return purchases }
        }
        return []
    }

    private static func purchases(inItem item: [String: Any]) -> [VisibleProductPrice] {
        if item["$kind"] as? String == "textPair" {
            return [purchase(name: item["leadingText"], price: item["trailingText"])].compactMap(\.self)
        }
        return (item["textPairs"] as? [[Any]] ?? []).compactMap { pair in
            pair.count == 2 ? purchase(name: pair[0], price: pair[1]) : nil
        }
    }

    /// Nil when the name or the price is missing. The other purchases of the list are still good.
    private static func purchase(name: Any?, price: Any?) -> VisibleProductPrice? {
        guard let name = text(name), let price = text(price) else { return nil }
        return VisibleProductPrice(name: name, displayPrice: price)
    }

    private static func text(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        return text.isEmpty ? nil : text
    }
}
