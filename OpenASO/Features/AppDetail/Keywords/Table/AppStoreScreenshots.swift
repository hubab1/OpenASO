import Foundation

struct AppStoreScreenshotDisplayValue: Identifiable, Hashable, Sendable {
    let id: String
    let platformRaw: String
    let displayTypeRaw: String
    let sortOrder: Int
    let urlString: String
    let width: Int?
    let height: Int?

    var aspectRatio: CGFloat {
        if let width, let height, width > 0, height > 0 {
            return CGFloat(width) / CGFloat(height)
        }

        switch platformRaw {
        case "iphone":
            return CGFloat(9.0 / 19.5)
        case "ipad":
            return CGFloat(4.0 / 3.0)
        case "watch":
            return CGFloat(4.0 / 5.0)
        case "mac", "desktop":
            return CGFloat(16.0 / 10.0)
        default:
            return CGFloat(9.0 / 16.0)
        }
    }

    init(_ screenshot: ListingScreenshot, appStoreID: Int64, storefront: String) {
        self.id = screenshot.identityKey(appStoreID: appStoreID, storefront: storefront)
        self.platformRaw = screenshot.platformRaw
        self.displayTypeRaw = screenshot.displayTypeRaw
        self.sortOrder = screenshot.sortOrder
        self.urlString = screenshot.urlString
        self.width = screenshot.width
        self.height = screenshot.height
    }
}

/// The screenshots of an app for one device, in the order of the App Store.
struct ScreenshotDeviceGroup: Identifiable, Hashable, Sendable {
    let platformRaw: String
    let screenshots: [AppStoreScreenshotDisplayValue]

    var id: String { platformRaw }

    var displayName: String {
        switch platformRaw {
        case "iphone": "iPhone"
        case "ipad": "iPad"
        case "watch": "Apple Watch"
        case "mac", "desktop": "Mac"
        case "tv": "Apple TV"
        case "vision": "Apple Vision Pro"
        default: platformRaw.capitalized
        }
    }

    /// - Parameter platform: Its screenshots come first.
    static func groups(
        from screenshots: [AppStoreScreenshotDisplayValue], startingWith platform: AppPlatform
    ) -> [ScreenshotDeviceGroup] {
        let order = [platform.rawValue, "iphone", "ipad", "mac", "desktop", "watch", "tv", "vision"]
        func place(_ group: ScreenshotDeviceGroup) -> Int {
            order.firstIndex(of: group.platformRaw) ?? order.count
        }
        return Dictionary(grouping: screenshots, by: \.platformRaw)
            .map { ScreenshotDeviceGroup(platformRaw: $0, screenshots: $1.sorted { $0.sortOrder < $1.sortOrder }) }
            .sorted { (place($0), $0.platformRaw) < (place($1), $1.platformRaw) }
    }
}
