import Foundation
import Observation

#if canImport(PostHog)
  import PostHog
#endif

enum MCPServerPort {
  static let defaultValue = 51626
  static let minimum = 1_024
  static let maximum = 65_535
}

struct BackgroundRefreshRunRecord: Codable, Equatable, Sendable {
  let scheduledFor: Date
  var finishedAt: Date
  var disposition: String
  var plannedAppCount: Int
  var completedAppCount: Int
  let successfulAppCount: Int
  let partialFailureAppCount: Int
  let failedAppCount: Int
  let issueMessage: String?
  /// Keywords of research projects. Nil if there were none.
  let research: HeadlessRefreshResearchCounts?
  /// The apps that were not fully updated. Nil in records of older versions, which did not keep them.
  var failedApps: [FailedAppRefresh]?
  /// The failed apps that a person took off the screen.
  var closedAppStoreIDs: Set<Int64>?
  /// The same for only one page of an app, by the name of the page.
  var closedPages: [String: Set<Int64>]?
  /// When a person closed a result without any app to blame.
  var closedAt: Date?

  init(summary: HeadlessRefreshRunSummary) {
    scheduledFor = summary.scheduledFor
    finishedAt = summary.finishedAt
    disposition = summary.disposition.rawValue
    plannedAppCount = summary.plannedAppCount
    completedAppCount = summary.completedAppCount
    successfulAppCount = summary.successfulAppCount
    partialFailureAppCount = summary.partialFailureAppCount
    failedAppCount = summary.failedAppCount
    issueMessage = summary.issue?.message
    research = summary.research.planned > 0 ? summary.research : nil
    failedApps = summary.failedApps
  }

  init(
    scheduledFor: Date,
    finishedAt: Date,
    disposition: HeadlessRefreshRunDisposition,
    issueMessage: String
  ) {
    self.scheduledFor = scheduledFor
    self.finishedAt = finishedAt
    self.disposition = disposition.rawValue
    plannedAppCount = 0
    completedAppCount = 0
    successfulAppCount = 0
    partialFailureAppCount = 0
    failedAppCount = 0
    self.issueMessage = issueMessage
    research = nil
  }
}

@MainActor
@Observable
final class AppSettingsStore {
  private enum DefaultsKey {
    static let isAnalyticsEnabled = "analytics.isAnalyticsEnabled"
    static let popularityContextAppStoreID = "appleAds.popularityContextAppStoreID"
    static let popularityContextStorefrontCode = "appleAds.popularityContextStorefrontCode"
    static let isAutomaticRefreshEnabled = "dailyRefresh.isAutomaticRefreshEnabled"
    static let refreshTimeMinutes = "dailyRefresh.timeMinutes"
    static let lastRefreshTriggeredAt = "dailyRefresh.lastTriggeredAt"
    static let lastAutomaticRefreshClaimedAt = "dailyRefresh.lastAutomaticClaimedAt"
    static let automaticRefreshClaimMigrationCompleted =
      "dailyRefresh.automaticClaimMigrationCompleted"
    static let lastRatingsReviewsRefreshAt = "dailyRefresh.lastRatingsReviewsRefreshAt"
    static let lastBackgroundRefreshRun = "dailyRefresh.lastBackgroundRefreshRun"
    /// The page of an app reads it, too.
    static let closedKeywordFailures = "closedKeywordFailuresByApp"
    static let automaticRetryCount = "dailyRefresh.automaticRetryCount"
    static let mcpServerPort = "mcp.serverPort"
  }

  static let defaultIsAnalyticsEnabled = true
  static let defaultIsAutomaticRefreshEnabled = true
  static let defaultRefreshTimeMinutes = 5 * 60

  private let defaults: UserDefaults

  private(set) var isAnalyticsEnabled: Bool
  private(set) var popularityContextAppStoreID: Int64?
  private(set) var popularityContextStorefrontCode: String?
  private(set) var isAutomaticRefreshEnabled: Bool
  private(set) var refreshTimeMinutes: Int
  private(set) var lastRefreshTriggeredAt: Date?
  private(set) var lastAutomaticRefreshClaimedAt: Date?
  private(set) var lastRatingsReviewsRefreshAt: Date?
  private(set) var lastBackgroundRefreshRun: BackgroundRefreshRunRecord?
  private(set) var mcpServerPort: Int
  var requestedSettingsFocusSection: AppleAdsSettingsFocusSection?

  init(defaults: UserDefaults = .openASOShared) {
    self.defaults = defaults
    let storedValue = defaults.object(forKey: DefaultsKey.isAnalyticsEnabled) as? Bool
    let storedPopularityContextAppStoreID = defaults.string(
      forKey: DefaultsKey.popularityContextAppStoreID)
    let storedPopularityContextStorefrontCode = defaults.string(
      forKey: DefaultsKey.popularityContextStorefrontCode)
    let storedIsEnabled = defaults.object(forKey: DefaultsKey.isAutomaticRefreshEnabled) as? Bool
    let storedMinutes = defaults.object(forKey: DefaultsKey.refreshTimeMinutes) as? Int
    let storedMCPServerPort = defaults.object(forKey: DefaultsKey.mcpServerPort) as? Int
    let storedLastRefreshTriggeredAt =
      defaults.object(forKey: DefaultsKey.lastRefreshTriggeredAt) as? Date
    let storedLastAutomaticRefreshClaimedAt =
      defaults.object(forKey: DefaultsKey.lastAutomaticRefreshClaimedAt) as? Date
    let hasCompletedAutomaticClaimMigration =
      defaults.bool(forKey: DefaultsKey.automaticRefreshClaimMigrationCompleted)
    let migratedLastAutomaticRefreshClaimedAt: Date?
    if hasCompletedAutomaticClaimMigration {
      migratedLastAutomaticRefreshClaimedAt = storedLastAutomaticRefreshClaimedAt
    } else {
      migratedLastAutomaticRefreshClaimedAt =
        storedLastAutomaticRefreshClaimedAt ?? storedLastRefreshTriggeredAt
      if storedLastAutomaticRefreshClaimedAt == nil,
        let migratedLastAutomaticRefreshClaimedAt
      {
        defaults.set(
          migratedLastAutomaticRefreshClaimedAt,
          forKey: DefaultsKey.lastAutomaticRefreshClaimedAt
        )
        // The older version kept no result, so nothing is known that would have to be tried again that day.
        let noMoreTries = DailyRefreshRetryCount(
          day: migratedLastAutomaticRefreshClaimedAt, count: DailyRefreshRetryPolicy.maximumPerDay)
        defaults.set(try? JSONEncoder().encode(noMoreTries), forKey: DefaultsKey.automaticRetryCount)
      }
      defaults.set(true, forKey: DefaultsKey.automaticRefreshClaimMigrationCompleted)
    }
    self.isAnalyticsEnabled = storedValue ?? Self.defaultIsAnalyticsEnabled
    self.popularityContextAppStoreID = storedPopularityContextAppStoreID.flatMap(Int64.init)
    self.popularityContextStorefrontCode = Self.normalizedStorefrontCode(
      storedPopularityContextStorefrontCode)
    self.isAutomaticRefreshEnabled = storedIsEnabled ?? Self.defaultIsAutomaticRefreshEnabled
    self.refreshTimeMinutes = Self.fullHour(
      minutes: storedMinutes ?? Self.defaultRefreshTimeMinutes)
    self.lastRefreshTriggeredAt = storedLastRefreshTriggeredAt
    self.lastAutomaticRefreshClaimedAt = migratedLastAutomaticRefreshClaimedAt
    self.lastRatingsReviewsRefreshAt =
      defaults.object(forKey: DefaultsKey.lastRatingsReviewsRefreshAt) as? Date
    self.lastBackgroundRefreshRun = Self.loadBackgroundRefreshRun(from: defaults)
    self.mcpServerPort = Self.normalizedMCPServerPort(storedMCPServerPort)
    self.requestedSettingsFocusSection = nil
  }

  func requestSettingsFocus(_ section: AppleAdsSettingsFocusSection) {
    requestedSettingsFocusSection = section
  }

  func clearSettingsFocusRequest() {
    requestedSettingsFocusSection = nil
  }

  func setAnalyticsEnabled(_ isEnabled: Bool) {
    defaults.set(isEnabled, forKey: DefaultsKey.isAnalyticsEnabled)
    isAnalyticsEnabled = isEnabled
  }

  func savePopularityContextAppStoreID(_ appStoreID: Int64) {
    defaults.set(String(appStoreID), forKey: DefaultsKey.popularityContextAppStoreID)
    popularityContextAppStoreID = appStoreID
  }

  func savePopularityContext(appStoreID: Int64, storefrontCode: String?) {
    savePopularityContextAppStoreID(appStoreID)
    if let storefrontCode = Self.normalizedStorefrontCode(storefrontCode) {
      defaults.set(storefrontCode, forKey: DefaultsKey.popularityContextStorefrontCode)
      popularityContextStorefrontCode = storefrontCode
    } else {
      defaults.removeObject(forKey: DefaultsKey.popularityContextStorefrontCode)
      popularityContextStorefrontCode = nil
    }
  }

  func clearPopularityContextAppStoreID() {
    defaults.removeObject(forKey: DefaultsKey.popularityContextAppStoreID)
    defaults.removeObject(forKey: DefaultsKey.popularityContextStorefrontCode)
    popularityContextAppStoreID = nil
    popularityContextStorefrontCode = nil
  }

  var scheduleConfiguration: DailyRefreshScheduleConfiguration {
    DailyRefreshScheduleConfiguration(
      isAutomaticRefreshEnabled: isAutomaticRefreshEnabled,
      refreshTimeMinutes: refreshTimeMinutes
    )
  }

  var refreshHour: Int {
    refreshTimeMinutes / 60
  }

  func setAutomaticRefreshEnabled(_ isEnabled: Bool) {
    defaults.set(isEnabled, forKey: DefaultsKey.isAutomaticRefreshEnabled)
    isAutomaticRefreshEnabled = isEnabled
  }

  func saveRefreshHour(_ hour: Int) {
    let minutes = Self.fullHour(minutes: hour * 60)
    defaults.set(minutes, forKey: DefaultsKey.refreshTimeMinutes)
    refreshTimeMinutes = minutes
  }

  func hasTriggeredRefresh(on date: Date, calendar: Calendar = .current) -> Bool {
    guard let lastRefreshTriggeredAt else {
      return false
    }

    return calendar.isDate(lastRefreshTriggeredAt, inSameDayAs: date)
  }

  func markRefreshTriggered(on date: Date = .now) {
    defaults.set(date, forKey: DefaultsKey.lastRefreshTriggeredAt)
    lastRefreshTriggeredAt = date
  }

  func hasClaimedAutomaticRefresh(on date: Date, calendar: Calendar = .current) -> Bool {
    guard let lastAutomaticRefreshClaimedAt else {
      return false
    }

    return calendar.isDate(lastAutomaticRefreshClaimedAt, inSameDayAs: date)
  }

  func evaluateAndClaimAutomaticRefresh(
    at date: Date,
    calendar: Calendar = .current
  ) -> DailyRefreshClaimEvaluation {
    let persistedClaim = defaults.object(
      forKey: DefaultsKey.lastAutomaticRefreshClaimedAt
    ) as? Date
    if persistedClaim != lastAutomaticRefreshClaimedAt {
      lastAutomaticRefreshClaimedAt = persistedClaim
    }
    let decision = DailyRefreshDuePolicy.evaluate(
      configuration: scheduleConfiguration,
      lastClaimedAt: persistedClaim,
      now: date,
      calendar: calendar
    )
    let record = Self.loadBackgroundRefreshRun(from: defaults)
    let retryPlan = decision.dueSlot == nil && isAutomaticRefreshEnabled
      ? DailyRefreshRetryPolicy.plan(
        record: record, lastClaimedAt: persistedClaim, count: automaticRetryCount, now: date, calendar: calendar)
      : nil
    let retry = retryPlan.flatMap { $0.earliestDate <= date ? $0.retry : nil }
    guard let scheduledFor = decision.dueSlot?.scheduledFor ?? retry.map({ _ in
      // A refresh that was shut down half-way left no result behind.
      record.map(\.scheduledFor).flatMap { calendar.isDate($0, inSameDayAs: date) ? $0 : nil } ?? date
    })
    else {
      return DailyRefreshClaimEvaluation(
        claim: nil,
        nextCheckAt: [decision.nextCheckAt, retryPlan?.earliestDate].compactMap(\.self).min()
      )
    }

    let claim = DailyRefreshScheduleClaim(
      claimedAt: date,
      scheduledFor: scheduledFor,
      refreshRatingsAndReviews: !hasRefreshedRatingsReviews(on: date, calendar: calendar),
      retry: retry
    )

    // The automatic claim is the work gate and must be durable before any
    // storefront, credential, persistence, or provider dependency is consulted.
    defaults.set(date, forKey: DefaultsKey.lastAutomaticRefreshClaimedAt)
    lastAutomaticRefreshClaimedAt = date
    if retry != nil {
      let count = DailyRefreshRetryPolicy.triesToday(automaticRetryCount, now: date, calendar: calendar)
      automaticRetryCount = DailyRefreshRetryCount(day: date, count: count + 1)
    }

    // Preserve the existing user-facing "Last triggered" value without allowing
    // manual ranking refreshes to mutate the automatic schedule claim.
    defaults.set(date, forKey: DefaultsKey.lastRefreshTriggeredAt)
    lastRefreshTriggeredAt = date

    return DailyRefreshClaimEvaluation(
      claim: claim,
      // Then it is known whether something has to be tried again.
      nextCheckAt: min(decision.nextCheckAt ?? .distantFuture, date.addingTimeInterval(DailyRefreshRetryPolicy.minimumInterval))
    )
  }

  func hasRefreshedRatingsReviews(on date: Date, calendar: Calendar = .current) -> Bool {
    guard let lastRatingsReviewsRefreshAt else {
      return false
    }

    return calendar.isDate(lastRatingsReviewsRefreshAt, inSameDayAs: date)
  }

  func markRatingsReviewsRefreshed(on date: Date = .now) {
    let persistedDate =
      defaults.object(forKey: DefaultsKey.lastRatingsReviewsRefreshAt) as? Date
    if persistedDate != lastRatingsReviewsRefreshAt {
      lastRatingsReviewsRefreshAt = persistedDate
    }
    if let persistedDate, date <= persistedDate {
      return
    }
    defaults.set(date, forKey: DefaultsKey.lastRatingsReviewsRefreshAt)
    lastRatingsReviewsRefreshAt = date
  }

  func recordBackgroundRefreshRun(_ record: BackgroundRefreshRunRecord) {
    guard let data = try? JSONEncoder().encode(record) else { return }
    defaults.set(data, forKey: DefaultsKey.lastBackgroundRefreshRun)
    lastBackgroundRefreshRun = record
  }

  /// Changes the stored result. The background item can have written another one in the meantime.
  func updateBackgroundRefreshRun(_ update: (inout BackgroundRefreshRunRecord) -> Void) {
    guard let stored = Self.loadBackgroundRefreshRun(from: defaults) else { return }
    var record = stored
    update(&record)
    if record != stored { recordBackgroundRefreshRun(record) }
  }

  /// Hides the failed keywords on the page of an app until another check fails.
  func closeKeywordFailures(ofApp appStoreID: Int64, at date: Date = .now) {
    let key = DefaultsKey.closedKeywordFailures
    var closed = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([String: Date].self, from: $0) } ?? [:]
    closed["\(appStoreID)"] = date
    defaults.set(try? JSONEncoder().encode(closed), forKey: key)
  }

  /// How often the daily refresh was tried again today.
  var automaticRetryCount: DailyRefreshRetryCount? {
    get {
      defaults.data(forKey: DefaultsKey.automaticRetryCount)
        .flatMap { try? JSONDecoder().decode(DailyRefreshRetryCount.self, from: $0) }
    }
    set { defaults.set(try? JSONEncoder().encode(newValue), forKey: DefaultsKey.automaticRetryCount) }
  }

  func reloadBackgroundRefreshState() {
    let record = Self.loadBackgroundRefreshRun(from: defaults)
    if record != lastBackgroundRefreshRun { lastBackgroundRefreshRun = record }
    lastRefreshTriggeredAt = defaults.object(forKey: DefaultsKey.lastRefreshTriggeredAt) as? Date
    lastAutomaticRefreshClaimedAt =
      defaults.object(forKey: DefaultsKey.lastAutomaticRefreshClaimedAt) as? Date
    lastRatingsReviewsRefreshAt =
      defaults.object(forKey: DefaultsKey.lastRatingsReviewsRefreshAt) as? Date
  }

  func saveMCPServerPort(_ port: Int) {
    let normalizedPort = Self.normalizedMCPServerPort(port)
    defaults.set(normalizedPort, forKey: DefaultsKey.mcpServerPort)
    mcpServerPort = normalizedPort
  }

  /// The background item runs at the start of each hour. Minutes that an older version saved would
  /// start the refresh an hour later than promised.
  private static func fullHour(minutes: Int) -> Int {
    min(max(minutes, 0) / 60, 23) * 60
  }

  private static func loadBackgroundRefreshRun(
    from defaults: UserDefaults
  ) -> BackgroundRefreshRunRecord? {
    guard let data = defaults.data(forKey: DefaultsKey.lastBackgroundRefreshRun) else {
      return nil
    }
    return try? JSONDecoder().decode(BackgroundRefreshRunRecord.self, from: data)
  }

  private static func normalizedMCPServerPort(_ port: Int?) -> Int {
    guard let port else {
      return MCPServerPort.defaultValue
    }

    return min(max(port, MCPServerPort.minimum), MCPServerPort.maximum)
  }

  private static func normalizedStorefrontCode(_ storefrontCode: String?) -> String? {
    guard let storefrontCode = storefrontCode?.trimmingCharacters(in: .whitespacesAndNewlines),
      !storefrontCode.isEmpty
    else {
      return nil
    }

    return storefrontCode.uppercased()
  }
}

@MainActor
protocol AnalyticsClient: AnyObject {
  func capture(name: String, properties: [String: Any])
  func setOptOut(_ isOptedOut: Bool)
}

@MainActor
final class AnalyticsService: Sendable {
  nonisolated static let schemaVersion = 1

  private static let noticeShownKey = "analytics.isNoticeShown"

  let settingsStore: AppSettingsStore
  private let client: any AnalyticsClient
  private let defaults: UserDefaults
  private var hasCapturedLaunch = false

  /// Whether OpenASO has told this person that it sends usage data. A new installation says so on its
  /// first screen. Events before that are dropped, not kept for later.
  private(set) var isNoticeShown: Bool {
    get { defaults.bool(forKey: Self.noticeShownKey) }
    set { defaults.set(newValue, forKey: Self.noticeShownKey) }
  }

  /// The saved switch counts as well as the loaded one. An assistant can keep a second OpenASO process
  /// running, and that one has to stop, too, when the switch is turned off in Settings.
  private var isSwitchedOn: Bool {
    settingsStore.isAnalyticsEnabled
      && defaults.object(forKey: "analytics.isAnalyticsEnabled") as? Bool != false
  }

  init(
    settingsStore: AppSettingsStore,
    client: (any AnalyticsClient)? = nil,
    defaults: UserDefaults = .openASOShared
  ) {
    self.settingsStore = settingsStore
    self.client = client ?? PostHogAnalyticsClient()
    self.defaults = defaults
  }

  /// Call this when the app starts. People who already track apps never see the first screen, so
  /// nothing changes for them. This is decided once: apps that are added later make no difference.
  func skipNoticeForExistingUser(hasApps: () throws -> Bool) {
    guard defaults.object(forKey: Self.noticeShownKey) == nil, let hasApps = try? hasApps() else {
      return
    }
    isNoticeShown = hasApps
  }

  /// Call this when the lines about usage data were on the screen.
  func noticeWasShown() {
    isNoticeShown = true
    captureLaunch()
  }

  /// Counts one launch per start of the app, however many windows it opens.
  func captureLaunch() {
    guard isNoticeShown, !hasCapturedLaunch else { return }
    hasCapturedLaunch = true
    capture(.appLaunched())
  }

  func capture(_ event: AnalyticsEvent) {
    guard isNoticeShown, isSwitchedOn else { return }
    client.capture(name: event.name, properties: event.properties)
  }

  /// Someone who uses the switch knows about usage data.
  func setAnalyticsEnabled(_ isEnabled: Bool) {
    isNoticeShown = true
    settingsStore.setAnalyticsEnabled(isEnabled)
    client.setOptOut(!isEnabled)
    capture(.analyticsPreferenceChanged(enabled: isEnabled))
  }
}

struct AnalyticsEvent {
  let name: String
  let properties: [String: Any]
}

enum AnalyticsCountBucket: String {
  case zero = "0"
  case one = "1"
  case twoToFive = "2-5"
  case sixToTwenty = "6-20"
  case twentyOneToOneHundred = "21-100"
  case oneHundredOnePlus = "101+"

  init(_ count: Int) {
    switch count {
    case ...0:
      self = .zero
    case 1:
      self = .one
    case 2...5:
      self = .twoToFive
    case 6...20:
      self = .sixToTwenty
    case 21...100:
      self = .twentyOneToOneHundred
    default:
      self = .oneHundredOnePlus
    }
  }
}

extension AnalyticsEvent {
  static func appLaunched() -> AnalyticsEvent {
    let info = Bundle.main.infoDictionary ?? [:]
    let version = info["CFBundleShortVersionString"] as? String ?? "unknown"
    let build = info["CFBundleVersion"] as? String ?? "unknown"
    let osMajor = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    return AnalyticsEvent(
      name: "app_launched",
      properties: [
        "app_version": version,
        "build_number": build,
        "os_major": osMajor,
        "analytics_schema_version": AnalyticsService.schemaVersion,
      ]
    )
  }

  static func analyticsPreferenceChanged(enabled: Bool) -> AnalyticsEvent {
    AnalyticsEvent(name: "analytics_preference_changed", properties: ["enabled": enabled])
  }

  static func trackedAppAdded(platform: AppPlatform, source: String) -> AnalyticsEvent {
    AnalyticsEvent(
      name: "tracked_app_added", properties: ["platform": platform.rawValue, "source": source])
  }

  static func trackedAppRemoved(keywordCount: Int) -> AnalyticsEvent {
    AnalyticsEvent(
      name: "tracked_app_removed",
      properties: ["keyword_count_bucket": AnalyticsCountBucket(keywordCount).rawValue])
  }

  static func workspaceViewed(_ workspace: AppDetailWorkspaceView) -> AnalyticsEvent {
    AnalyticsEvent(name: "workspace_viewed", properties: ["workspace": workspace.rawValue])
  }

  static func keywordAdded(keywordCount: Int, storefrontCount: Int) -> AnalyticsEvent {
    AnalyticsEvent(
      name: "keyword_added",
      properties: [
        "keyword_count_bucket": AnalyticsCountBucket(keywordCount).rawValue,
        "storefront_count_bucket": AnalyticsCountBucket(storefrontCount).rawValue,
      ]
    )
  }

  static func keywordDeleted(deleteCount: Int) -> AnalyticsEvent {
    AnalyticsEvent(
      name: "keyword_deleted",
      properties: ["delete_count_bucket": AnalyticsCountBucket(deleteCount).rawValue])
  }

  static func keywordRefreshStarted(trigger: String, trackCount: Int) -> AnalyticsEvent {
    AnalyticsEvent(
      name: "keyword_refresh_started",
      properties: [
        "trigger": trigger, "track_count_bucket": AnalyticsCountBucket(trackCount).rawValue,
      ]
    )
  }

  static func keywordRefreshCompleted(trigger: String, trackCount: Int, failureCount: Int)
    -> AnalyticsEvent
  {
    AnalyticsEvent(
      name: "keyword_refresh_completed",
      properties: [
        "trigger": trigger,
        "track_count_bucket": AnalyticsCountBucket(trackCount).rawValue,
        "failure_count_bucket": AnalyticsCountBucket(failureCount).rawValue,
      ]
    )
  }

  static func ratingsRefreshStarted(trigger: String, storefrontScope: String) -> AnalyticsEvent {
    AnalyticsEvent(
      name: "ratings_refresh_started",
      properties: ["trigger": trigger, "storefront_scope": storefrontScope])
  }

  static func ratingsRefreshCompleted(trigger: String, storefrontScope: String, failureCount: Int)
    -> AnalyticsEvent
  {
    AnalyticsEvent(
      name: "ratings_refresh_completed",
      properties: [
        "trigger": trigger,
        "storefront_scope": storefrontScope,
        "failure_count_bucket": AnalyticsCountBucket(failureCount).rawValue,
      ]
    )
  }

  static func reviewTranslated(sourceLanguageKnown: Bool, result: String) -> AnalyticsEvent {
    AnalyticsEvent(
      name: "review_translated",
      properties: ["source_language_known": sourceLanguageKnown, "result": result]
    )
  }

  static func reviewReplySent(result: String) -> AnalyticsEvent {
    AnalyticsEvent(name: "review_reply_sent", properties: ["result": result])
  }

  static func csvExported(type: String) -> AnalyticsEvent {
    AnalyticsEvent(name: "csv_exported", properties: ["export_type": type])
  }

  static func csvImported(rowCount: Int, result: String) -> AnalyticsEvent {
    AnalyticsEvent(
      name: "csv_imported",
      properties: ["row_count_bucket": AnalyticsCountBucket(rowCount).rawValue, "result": result]
    )
  }

  static func settingsOpened(focusSection: String) -> AnalyticsEvent {
    AnalyticsEvent(name: "settings_opened", properties: ["focus_section": focusSection])
  }
}

@MainActor
final class NoOpAnalyticsClient: AnalyticsClient {
  init() {}

  func capture(name: String, properties: [String: Any]) {}
  func setOptOut(_ isOptedOut: Bool) {}
}

#if canImport(PostHog)
  /// PostHog sends a request as soon as it is set up, even while it is opted out. So it is set up with
  /// the first event, which is only captured when it may be sent.
  @MainActor
  final class PostHogAnalyticsClient: AnalyticsClient {
    private var isConfigured = false

    private func setUpIfNeeded() {
      guard !isConfigured,
        let token = Self.configurationValue(for: "POSTHOG_PROJECT_TOKEN"), !token.isEmpty
      else {
        return
      }

      let host = Self.configurationValue(for: "POSTHOG_HOST") ?? PostHogConfig.defaultHost
      let config = PostHogConfig(projectToken: token, host: host)
      config.captureApplicationLifecycleEvents = false
      config.captureScreenViews = false
      config.enableSwizzling = false
      config.sendFeatureFlagEvent = false
      config.preloadFeatureFlags = false
      config.setDefaultPersonProperties = false
      config.personProfiles = .identifiedOnly
      config.errorTrackingConfig.autoCapture = false
      #if os(iOS) || targetEnvironment(macCatalyst)
        config.captureElementInteractions = false
        config.rageClickConfig.enabled = false
      #endif
      #if os(iOS)
        config.sessionReplay = false
        if #available(iOS 15.0, *) {
          config.surveys = false
        }
      #endif
      PostHogSDK.shared.setup(config)
      // PostHog remembers when it was opted out in an earlier run.
      PostHogSDK.shared.optIn()
      isConfigured = true
    }

    func capture(name: String, properties: [String: Any]) {
      setUpIfNeeded()
      guard isConfigured else { return }
      PostHogSDK.shared.capture(name, properties: properties)
    }

    func setOptOut(_ isOptedOut: Bool) {
      guard isConfigured else { return }
      if isOptedOut {
        PostHogSDK.shared.optOut()
      } else {
        PostHogSDK.shared.optIn()
      }
    }

    private static func configurationValue(for key: String) -> String? {
      if let value = Bundle.main.object(forInfoDictionaryKey: key) as? String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
          return trimmed
        }
      }

      let environmentValue = ProcessInfo.processInfo.environment[key]?.trimmingCharacters(
        in: .whitespacesAndNewlines)
      return environmentValue?.isEmpty == false ? environmentValue : nil
    }
  }
#else
  typealias PostHogAnalyticsClient = NoOpAnalyticsClient
#endif
