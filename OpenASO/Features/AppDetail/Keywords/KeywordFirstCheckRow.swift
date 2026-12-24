import SwiftUI

/// Stands in place of the numbers until the first keyword was checked.
struct KeywordFirstCheckRow: View {
    @Environment(AppServices.self) private var services
    @Environment(AppDetailRefreshModel.self) private var refresh

    let workspace: KeywordWorkspaceModel
    let country: StorefrontFilter

    var body: some View {
        let keywordIDs = (workspace.rows ?? []).filter { country.matches($0.track.storefront) }.map(\.id)
        // The line above the page offers to check these again.
        let failedIDs = Set(workspace.failedChecks.map(\.keywordID))
        let checkingCount = keywordIDs.count { refresh.checkingKeywordIDs.contains($0) }

        HStack(spacing: 8) {
            if checkingCount > 0 {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityHidden(true)
                Text("Checking \(DisplayText.count(checkingCount, "keyword"))…")
            } else {
                Image(systemName: "clock")
                    .foregroundStyle(.caption)
                    .accessibilityHidden(true)
                Text("\(DisplayText.count(keywordIDs.count, "keyword")), not checked yet")
                if !failedIDs.isSuperset(of: keywordIDs) {
                    Button("Refresh Now") {
                        refresh.start(
                            .keywords(Set(keywordIDs)), appStoreID: workspace.appStoreID,
                            workspace: .keywords, services: services
                        )
                    }
                    .controlSize(.small)
                    .disabled(refresh.isRefreshing)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }
}
