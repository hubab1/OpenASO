/// What the refreshes of one run share, for example those of all apps at night.
///
/// The first refresh looks up the ratings of all apps with one request for each
/// country. The others use its answers.
actor AppDetailRefreshRun {
    nonisolated let apps: [AppDetailRefreshAppSnapshot]
    /// The countries whose ratings are looked up.
    nonisolated let storefronts: [String]
    /// Whether it takes minutes. Then other refreshes may go in between.
    nonisolated let takesLong: Bool

    private(set) var checkedCountries: [AppStorefrontRatingService.Country] = []
    private var hasReportedSignIn = false

    init(apps: [AppDetailRefreshAppSnapshot], storefronts: [String], takesLong: Bool = true) {
        self.apps = apps
        self.storefronts = AppStorefrontReviewService.normalizedStorefronts(from: storefronts)
        self.takesLong = takesLong
    }

    func add(_ country: AppStorefrontRatingService.Country) {
        checkedCountries.append(country)
    }

    /// An expired sign-in is one problem of the run, not one of each app.
    /// - Returns: Whether nobody has reported it before.
    func reportExpiredSignIn() -> Bool {
        defer { hasReportedSignIn = true }
        return !hasReportedSignIn
    }
}
