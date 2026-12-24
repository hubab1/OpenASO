import Foundation

/// What a few public App Store pages said about in-app purchases on 24 December 2026, cut down from the pages' own data.
enum AppStorePageFixtures {
    /// Sells purchases, some of them with the same name and price. A similar app on the page sells none.
    static let otterInUnitedStates = page(#"""
    {"data": [{
      "intent": {"$kind": "ProductPageIntent", "storefront": "us", "language": "en-US", "id": "1276437113"},
      "data": {
        "$kind": "ShelfBasedProductPage",
        "lockup": {"$kind": "Lockup", "title": "Otter Transcribe Voice Notes", "adamId": "1276437113", "offerDisplayProperties": {
          "$kind": "OfferDisplayProperties", "adamId": "1276437113", "hasInAppPurchases": true, "isFree": true
        }},
        "shelfMapping": {
          "similarItems": {"$kind": "Shelf", "items": [{"$kind": "Lockup", "title": "Fireflies: AI Note Taker", "adamId": "6463164203", "offerDisplayProperties": {
            "$kind": "OfferDisplayProperties", "adamId": "6463164203", "hasInAppPurchases": false, "isFree": true
          }}]},
          "information": {"$kind": "Shelf", "contentType": "annotation", "items": [
            {"$kind": "Annotation", "title": "Age Rating", "summary": "4+", "items": [
              {"$kind": "textEncapsulation", "text": "4+"},
              {"$kind": "spacer"}
            ]},
            {"$kind": "Annotation", "title": "In-App Purchases", "summary": "Yes", "items": [
              {"$kind": "textPair", "leadingText": "Otter Pro (monthly)", "trailingText": "$16.99"},
              {"$kind": "textPair", "leadingText": "Otter Pro (monthly)", "trailingText": "$16.99"},
              {"$kind": "textPair", "leadingText": "Otter Pro (monthly)", "trailingText": "$16.99"},
              {"$kind": "textPair", "leadingText": "Otter Pro (yearly)", "trailingText": "$99.99"},
              {"$kind": "textPair", "leadingText": "Otter Pro (yearly)", "trailingText": "$99.99"},
              {"$kind": "textPair", "leadingText": "Otter Pro (Yearly)", "trailingText": "$99.99"},
              {"$kind": "textPair", "leadingText": "Otter Business (monthly)", "trailingText": "$30.00"},
              {"$kind": "textPair", "leadingText": "Otter Business (monthly)", "trailingText": "$30.00"},
              {"$kind": "textPair", "leadingText": "Otter Business (yearly)", "trailingText": "$239.99"},
              {"$kind": "textPair", "leadingText": "Otter Business (yearly)", "trailingText": "$239.99"},
              {"$kind": "button", "style": "infer"}
            ]}
          ]}
        }
      }
    }]}
    """#)

    /// Sells no purchases. A similar app on the page does.
    static let granolaInUnitedStates = page(#"""
    {"data": [{
      "intent": {"$kind": "ProductPageIntent", "storefront": "us", "language": "en-US", "id": "6739429409"},
      "data": {
        "$kind": "ShelfBasedProductPage",
        "lockup": {"$kind": "Lockup", "title": "Granola - AI Meeting Notes", "adamId": "6739429409", "offerDisplayProperties": {
          "$kind": "OfferDisplayProperties", "adamId": "6739429409", "hasInAppPurchases": false, "isFree": true
        }},
        "shelfMapping": {
          "similarItems": {"$kind": "Shelf", "items": [{"$kind": "Lockup", "title": "Wispr Flow", "adamId": "6497229487", "offerDisplayProperties": {
            "$kind": "OfferDisplayProperties", "adamId": "6497229487", "hasInAppPurchases": true, "isFree": true
          }}]},
          "information": {"$kind": "Shelf", "contentType": "annotation", "items": [
            {"$kind": "Annotation", "title": "Age Rating", "summary": "4+", "items": [
              {"$kind": "textEncapsulation", "text": "4+"},
              {"$kind": "spacer"}
            ]}
          ]}
        }
      }
    }]}
    """#)

    /// Several purchases share a name but not the price.
    static let clashOfClansInUnitedStates = page(#"""
    {"data": [{
      "intent": {"$kind": "ProductPageIntent", "storefront": "us", "language": "en-US", "id": "529479190"},
      "data": {
        "$kind": "ShelfBasedProductPage",
        "lockup": {"$kind": "Lockup", "title": "Clash of Clans", "adamId": "529479190", "offerDisplayProperties": {
          "$kind": "OfferDisplayProperties", "adamId": "529479190", "hasInAppPurchases": true, "isFree": true
        }},
        "shelfMapping": {
          "information": {"$kind": "Shelf", "contentType": "annotation", "items": [
            {"$kind": "Annotation", "title": "Age Rating", "summary": "13+", "items": [
              {"$kind": "textEncapsulation", "text": "13+"},
              {"$kind": "spacer"}
            ]},
            {"$kind": "Annotation", "title": "In-App Purchases", "summary": "Yes", "items": [
              {"$kind": "textPair", "leadingText": "Pile of Gems", "trailingText": "$4.99"},
              {"$kind": "textPair", "leadingText": "Bag of Gems", "trailingText": "$9.99"},
              {"$kind": "textPair", "leadingText": "Sack of Gems", "trailingText": "$19.99"},
              {"$kind": "textPair", "leadingText": "Gold Pass", "trailingText": "$4.99"},
              {"$kind": "textPair", "leadingText": "Pocketful of Gems", "trailingText": "$0.99"},
              {"$kind": "textPair", "leadingText": "Gold Pass", "trailingText": "$6.99"},
              {"$kind": "textPair", "leadingText": "Special Offer", "trailingText": "$9.99"},
              {"$kind": "textPair", "leadingText": "Special Offer", "trailingText": "$2.99"},
              {"$kind": "textPair", "leadingText": "Resource Pack", "trailingText": "$0.99"},
              {"$kind": "textPair", "leadingText": "Special Offer", "trailingText": "$4.99"},
              {"$kind": "button", "style": "infer"}
            ]}
          ]}
        }
      }
    }]}
    """#)

    /// The same app in English, with the prices and the order of Germany.
    static let clashOfClansInGermany = page(#"""
    {"data": [{
      "intent": {"$kind": "ProductPageIntent", "storefront": "de", "language": "en-GB", "id": "529479190"},
      "data": {
        "$kind": "ShelfBasedProductPage",
        "lockup": {"$kind": "Lockup", "title": "Clash of Clans", "adamId": "529479190", "offerDisplayProperties": {
          "$kind": "OfferDisplayProperties", "adamId": "529479190", "hasInAppPurchases": true, "isFree": true
        }},
        "shelfMapping": {
          "information": {"$kind": "Shelf", "contentType": "annotation", "items": [
            {"$kind": "Annotation", "title": "Age Rating", "summary": "13+", "items": [
              {"$kind": "textEncapsulation", "text": "13+"},
              {"$kind": "spacer"}
            ]},
            {"$kind": "Annotation", "title": "In-App Purchases", "summary": "Yes", "items": [
              {"$kind": "textPair", "leadingText": "Gold Pass", "trailingText": "5,99\u00a0€"},
              {"$kind": "textPair", "leadingText": "Pile of Gems", "trailingText": "5,99\u00a0€"},
              {"$kind": "textPair", "leadingText": "Bag of Gems", "trailingText": "11,99\u00a0€"},
              {"$kind": "textPair", "leadingText": "Sack of Gems", "trailingText": "23,99\u00a0€"},
              {"$kind": "textPair", "leadingText": "Gold Pass", "trailingText": "7,99\u00a0€"},
              {"$kind": "textPair", "leadingText": "Special Offer", "trailingText": "3,49\u00a0€"},
              {"$kind": "textPair", "leadingText": "Pocketful of Gems", "trailingText": "1,19\u00a0€"},
              {"$kind": "textPair", "leadingText": "Special Offer", "trailingText": "7,99\u00a0€"},
              {"$kind": "textPair", "leadingText": "Special Offer", "trailingText": "2,49\u00a0€"},
              {"$kind": "textPair", "leadingText": "Special Offer", "trailingText": "5,99\u00a0€"},
              {"$kind": "button", "style": "infer"}
            ]}
          ]}
        }
      }
    }]}
    """#)

    /// The same app in English, with the prices and the order of Japan.
    static let clashOfClansInJapan = page(#"""
    {"data": [{
      "intent": {"$kind": "ProductPageIntent", "storefront": "jp", "language": "en-US", "id": "529479190"},
      "data": {
        "$kind": "ShelfBasedProductPage",
        "lockup": {"$kind": "Lockup", "title": "Clash of Clans", "adamId": "529479190", "offerDisplayProperties": {
          "$kind": "OfferDisplayProperties", "adamId": "529479190", "hasInAppPurchases": true, "isFree": true
        }},
        "shelfMapping": {
          "information": {"$kind": "Shelf", "contentType": "annotation", "items": [
            {"$kind": "Annotation", "title": "Age Rating", "summary": "13+", "items": [
              {"$kind": "textEncapsulation", "text": "13+"},
              {"$kind": "spacer"}
            ]},
            {"$kind": "Annotation", "title": "In-App Purchases", "summary": "Yes", "items": [
              {"$kind": "textPair", "leadingText": "Bag of Gems", "trailingText": "¥1,600"},
              {"$kind": "textPair", "leadingText": "Pile of Gems", "trailingText": "¥800"},
              {"$kind": "textPair", "leadingText": "Sack of Gems", "trailingText": "¥3,200"},
              {"$kind": "textPair", "leadingText": "Gold Pass", "trailingText": "¥800"},
              {"$kind": "textPair", "leadingText": "Chest of Gems", "trailingText": "¥16,000"},
              {"$kind": "textPair", "leadingText": "Resource Pack", "trailingText": "¥160"},
              {"$kind": "textPair", "leadingText": "Box of Gems", "trailingText": "¥8,000"},
              {"$kind": "textPair", "leadingText": "Pocketful of Gems", "trailingText": "¥160"},
              {"$kind": "textPair", "leadingText": "Special Offer", "trailingText": "¥480"},
              {"$kind": "textPair", "leadingText": "Special Offer", "trailingText": "¥320"},
              {"$kind": "button", "style": "infer"}
            ]}
          ]}
        }
      }
    }]}
    """#)

    /// Puts the data where a page has it.
    static func page(_ json: String) -> Data {
        Data("""
        <!DOCTYPE html>
        <html><body>
        <script type="application/json" id="serialized-server-data">\(json)</script>
        </body></html>
        """.utf8)
    }
}
