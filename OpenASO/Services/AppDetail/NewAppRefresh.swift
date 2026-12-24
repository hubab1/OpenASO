extension AppServices {
    /// Loads the ratings and reviews of new apps in the country where somebody
    /// found them. All other countries take minutes, and the Ratings page offers them.
    /// - Returns: The refresh, to stop it.
    @discardableResult
    func refreshNewApps(_ apps: [AppDetailRefreshAppSnapshot], storefrontCode: String) -> Task<Void, Never>? {
        guard let appDetailRefreshService, !apps.isEmpty else { return nil }
        let run = AppDetailRefreshRun(apps: apps, storefronts: [storefrontCode], takesLong: false)
        let requests = apps.map { app in
            refreshRequest(
                for: app,
                workspace: .ratings,
                storefronts: .storefront(code: storefrontCode),
                trackIdentityKeys: [],
                trigger: "after_add_app",
                run: run
            )
        }
        return Task(priority: .utility) {
            for request in requests {
                guard await !appDetailRefreshService.refresh(request).wasCancelled else { return }
            }
        }
    }
}
