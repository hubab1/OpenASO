/// The tabs of the Settings window.
enum SettingsTab: String {
    case general
    case appleAds
    case appStoreConnect
    case mcpServer
}

/// A place in Settings that other pages can open.
enum AppleAdsSettingsFocusSection {
    case dailyRefresh
    case appleAds
    case platformAPI
    case webSession
    case appStoreConnect
    case mcpServer
    case analytics

    var tab: SettingsTab {
        switch self {
        case .dailyRefresh, .analytics:
            return .general
        case .appleAds, .platformAPI, .webSession:
            return .appleAds
        case .appStoreConnect:
            return .appStoreConnect
        case .mcpServer:
            return .mcpServer
        }
    }

    var analyticsValue: String {
        switch self {
        case .dailyRefresh:
            return "daily_refresh"
        case .appleAds:
            return "apple_ads_page"
        case .platformAPI:
            return "apple_ads_platform_api"
        case .webSession:
            return "apple_ads"
        case .appStoreConnect:
            return "app_store_connect"
        case .mcpServer:
            return "mcp_server"
        case .analytics:
            return "analytics"
        }
    }
}
