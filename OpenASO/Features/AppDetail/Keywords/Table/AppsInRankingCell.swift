import SwiftData
import SwiftUI

/// The first apps for a keyword. It opens the whole ranking.
struct AppsInRankingCell: View {
    let row: KeywordWorkspaceRow
    let services: AppServices
    let modelContext: ModelContext
    let open: () -> Void

    var body: some View {
        if row.rankingApps.isEmpty {
            Text(DisplayText.missing)
                .foregroundStyle(.secondary)
                .accessibilityLabel("No apps in ranking")
        } else {
            Button(action: open) {
                HStack(spacing: 5) {
                    RankingIconStrip(
                        apps: row.rankingApps,
                        trackedAppStoreID: row.track.appStoreID,
                        storefront: row.track.storefront,
                        modelContext: modelContext,
                        appCatalogService: services.appCatalogService,
                        appIconStore: services.appIconStore
                    )
                    if let remainingCount {
                        Text("+\(remainingCount)")
                            .monospacedDigit()
                            .captionText()
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.tableCell)
            .help("Show Apps in Ranking")
            .accessibilityLabel("Apps in Ranking")
            .accessibilityValue(spokenApps)
        }
    }

    private var remainingCount: Int? {
        row.remainingRankingAppCount.flatMap { $0 > 0 ? $0 : nil }
    }

    /// "Granola, Otter and 195 more"
    private var spokenApps: String {
        let names = row.rankingApps.map(\.name).joined(separator: ", ")
        return remainingCount.map { "\(names) and \($0) more" } ?? names
    }
}

/// One drawing surface per row keeps scrolling independent of the number of
/// image views, animations and clipping layers in the ranking.
private struct RankingIconStrip: View {
    private static let iconSize: CGFloat = 24

    let apps: [KeywordRankingAppSummary]
    let trackedAppStoreID: Int64
    let storefront: String
    let modelContext: ModelContext
    let appCatalogService: AppCatalogService
    let appIconStore: AppIconStore

    @Environment(\.displayScale) private var displayScale
    @Environment(\.backgroundProminence) private var backgroundProminence
    /// Icons that were not in memory yet when the row appeared.
    @State private var loadedIcons: [IconID: CGImage] = [:]

    /// An app gets another URL together with a new icon.
    private struct IconID: Hashable {
        let appStoreID: Int64
        let url: String?

        init(_ app: KeywordRankingAppSummary) {
            appStoreID = app.appStoreID
            url = app.iconURLString
        }
    }

    private struct LoadID: Equatable {
        let icons: [IconID]
        let storefront: String
        let scale: CGFloat
        let isMissingIcons: Bool
    }

    var body: some View {
        let icons = apps.map { cachedIcon(of: $0) ?? loadedIcons[IconID($0)] }
        // A selected row has the accent colour itself.
        let frameColor = backgroundProminence == .increased ? Color.white : .accentColor

        Canvas { context, _ in
            for (index, app) in apps.enumerated() {
                let rect = CGRect(x: 2 + CGFloat(index) * 29, y: 2, width: Self.iconSize, height: Self.iconSize)
                let shape = Path(roundedRect: rect, cornerRadius: 6, style: .continuous)
                if let icon = icons[index] {
                    var clipped = context
                    clipped.clip(to: shape)
                    clipped.draw(Image(decorative: icon, scale: displayScale), in: rect)
                } else {
                    context.fill(shape, with: .color(.secondary.opacity(0.12)))
                }
                if app.appStoreID == trackedAppStoreID {
                    context.stroke(shape, with: .color(frameColor), lineWidth: 3)
                }
            }
        }
        .frame(width: CGFloat(apps.count) * 29 - 1, height: 28)
        .task(id: LoadID(
            icons: apps.map(IconID.init),
            storefront: storefront,
            scale: displayScale,
            isMissingIcons: icons.contains(nil)
        )) {
            await loadMissingIcons()
        }
    }

    private func cachedIcon(of app: KeywordRankingAppSummary) -> CGImage? {
        appIconStore.cachedImage(
            for: app.appStoreID, iconURLString: app.iconURLString, pointSize: Self.iconSize, displayScale: displayScale
        )
    }

    private func loadMissingIcons() async {
        let missingApps = apps.filter { cachedIcon(of: $0) == nil && loadedIcons[IconID($0)] == nil }
        guard !missingApps.isEmpty else { return }
        // The row showed other icons before.
        let iconIDs = Set(apps.map(IconID.init))
        if !loadedIcons.keys.allSatisfy(iconIDs.contains) {
            loadedIcons = loadedIcons.filter { iconIDs.contains($0.key) }
        }

        let scale = displayScale
        let resolveURL: @MainActor @Sendable (Int64) async -> String? = { id in
            try? await appCatalogService.iconURLString(
                appStoreID: id, storefrontCode: storefront, in: modelContext
            )
        }
        await withTaskGroup(of: (IconID, CGImage?).self) { group in
            for app in missingApps {
                group.addTask { [appIconStore] in
                    let id = IconID(app)
                    guard !Task.isCancelled else { return (id, nil) }
                    let url: String?
                    if let preferred = app.iconURLString, !preferred.isEmpty {
                        url = preferred
                    } else {
                        url = await resolveURL(app.appStoreID)
                    }
                    guard let url, !Task.isCancelled else { return (id, nil) }
                    let icon = try? await appIconStore.image(
                        for: app.appStoreID, iconURLString: url, pointSize: Self.iconSize, displayScale: scale
                    )
                    return (id, icon)
                }
            }
            // A network miss must not hold back icons that were already cached.
            for await (id, icon) in group {
                guard !Task.isCancelled else { return }
                if let icon { loadedIcons[id] = icon }
            }
        }
    }
}
