import SwiftData
import SwiftUI

/// The refresh of the App Store information of one app.
struct SidebarInformationCard: View {
    @Environment(AppServices.self) private var services

    let trackedApps: [TrackedApp]

    var body: some View {
        if let batch = services.appMetadataRefreshProgressStore.batch, !isOfDeletedApp(batch) {
            NamedInformationCard(
                appStoreID: batch.request.appStoreID, store: services.appMetadataRefreshProgressStore
            )
        }
    }

    /// Competitors were never in the list.
    private func isOfDeletedApp(_ batch: AppMetadataRefreshProgressStore.Batch) -> Bool {
        batch.presentationScope == .trackedApp
            && !trackedApps.contains { $0.appStoreID == batch.request.appStoreID }
    }
}

private struct NamedInformationCard: View {
    /// Competitors are not in the list of apps.
    @Query private var storeApps: [StoreApp]

    private let store: AppMetadataRefreshProgressStore

    init(appStoreID: Int64, store: AppMetadataRefreshProgressStore) {
        _storeApps = Query(filter: #Predicate { $0.appStoreID == appStoreID })
        self.store = store
    }

    var body: some View {
        if let batch = store.batch {
            let texts = AppMetadataRefreshTexts(
                batch: batch, status: store.status, appName: storeApps.first.map(\.name) ?? "App"
            )
            if store.status.isRunning {
                RunningActivityCard(
                    title: texts.title, fraction: batch.fraction, detail: texts.text ?? "",
                    isStopping: store.status == .cancelling
                ) {
                    store.cancel()
                }
            } else {
                FinishedActivityCard(
                    kind: store.status == .succeeded ? .done : store.status == .cancelled ? .stopped : .problem,
                    title: texts.title, text: texts.text, reasons: texts.reasons, details: texts.details,
                    actions: store.hasProblem ? [.init(title: "Try Again") { store.retry() }] : []
                ) {
                    store.dismiss()
                }
                .onHover(perform: store.holdResult)
            }
        }
    }
}

private extension AppMetadataRefreshProgressStore.Batch {
    var fraction: Double? {
        storefronts.isEmpty ? nil : Double(completedStorefrontCount) / Double(storefronts.count)
    }
}
