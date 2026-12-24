import SwiftUI

struct SidebarRefreshActivityView: View {
    @Environment(AppServices.self) private var services

    var body: some View {
        if let activeRefresh = services.refreshProgressStore.activeRefresh {
            SidebarRefreshProgressView(
                refresh: activeRefresh,
                pendingAppRefreshCount: services.refreshProgressStore.pendingAppRefreshCount,
                pendingKeywordTrackCount: services.refreshProgressStore.pendingKeywordTrackCount
            )
        }
    }
}

private struct SidebarRefreshProgressView: View {
    let refresh: AppRefreshProgress
    let pendingAppRefreshCount: Int
    let pendingKeywordTrackCount: Int

    private var progressValue: Double {
        Double(refresh.completedUnits)
    }

    private var progressTotal: Double {
        Double(max(refresh.totalUnits, 1))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                    .opacity(refresh.phase == .completed || refresh.phase == .failed ? 0 : 1)

                VStack(alignment: .leading, spacing: 2) {
                    Text(refresh.appName)
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                    Text(statusTitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)
            }

            ProgressView(value: progressValue, total: progressTotal)
                .controlSize(.small)

            VStack(spacing: 6) {
                SidebarRefreshProgressRow(title: "Keywords & Metrics", progress: refresh.keywordAndMetricsProgress)
                SidebarRefreshProgressRow(title: "Ratings", progress: refresh.ratingsProgress)
                SidebarRefreshProgressRow(title: "Reviews", progress: refresh.reviewsProgress)
                SidebarPendingAppRefreshesRow(appCount: pendingAppRefreshCount)
                SidebarPendingKeywordAdditionsRow(trackCount: pendingKeywordTrackCount)
            }

            if let errorMessage = refresh.errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .lineLimit(2)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.accentColor.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.accentColor.opacity(0.16))
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel)
    }

    private var accessibilityLabel: String {
        "\(statusTitle), \(refresh.appName), \(refresh.completedUnits) of \(refresh.totalUnits) steps complete"
    }

    private var statusTitle: String {
        switch refresh.trigger {
        case "after_add_app":
            return addedAppStatusTitle
        case "after_add_keyword":
            return addedKeywordStatusTitle
        case "after_import_keywords":
            return importedKeywordStatusTitle
        case "manual_all":
            return refresh.phase == .completed ? "All apps refreshed" : refresh.phase == .failed ? "Refresh all failed" : "Refreshing all apps"
        case "daily_refresh":
            return refresh.phase == .completed ? "Daily refresh complete" : refresh.phase == .failed ? "Daily refresh failed" : "Running daily refresh"
        case "apple_ads_connection":
            return refresh.phase == .completed ? "Popularity refreshed" : refresh.phase == .failed ? "Popularity refresh failed" : "Refreshing keyword popularity"
        default:
            return refresh.phase.title
        }
    }

    private var addedAppStatusTitle: String {
        switch refresh.phase {
        case .preparing:
            return "Setting up app data"
        case .refreshingRatings:
            return "Fetching ratings"
        case .refreshingReviews:
            return "Fetching reviews"
        case .finishing:
            return "Finishing app setup"
        case .completed:
            return "App data ready"
        case .failed:
            return "App data update failed"
        case .refreshingKeywords, .refreshingMetrics:
            return refresh.phase.title
        }
    }

    private var addedKeywordStatusTitle: String {
        switch refresh.phase {
        case .preparing:
            return "Preparing keyword data"
        case .refreshingKeywords:
            return "Fetching keyword rankings"
        case .refreshingMetrics:
            return "Fetching keyword metrics"
        case .finishing:
            return "Finishing keyword data"
        case .completed:
            return "Keyword data ready"
        case .failed:
            return "Keyword data update failed"
        case .refreshingRatings, .refreshingReviews:
            return refresh.phase.title
        }
    }

    private var importedKeywordStatusTitle: String {
        switch refresh.phase {
        case .preparing:
            return "Preparing imported keywords"
        case .refreshingKeywords:
            return "Fetching imported rankings"
        case .refreshingMetrics:
            return "Fetching imported metrics"
        case .finishing:
            return "Finishing imported keywords"
        case .completed:
            return "Imported keywords ready"
        case .failed:
            return "Imported keyword update failed"
        case .refreshingRatings, .refreshingReviews:
            return refresh.phase.title
        }
    }
}
