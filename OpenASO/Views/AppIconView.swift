import SwiftData
import SwiftUI

struct AppIconView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppServices.self) private var services

    let appStoreID: Int64
    let storefrontCode: String?
    let preferredIconURLString: String?
    let reloadToken: UInt64
    let size: CGFloat
    let cornerRadius: CGFloat

    init(
        appStoreID: Int64,
        storefrontCode: String? = nil,
        preferredIconURLString: String? = nil,
        reloadToken: UInt64 = 0,
        size: CGFloat = 40,
        cornerRadius: CGFloat = 9
    ) {
        self.appStoreID = appStoreID
        self.storefrontCode = storefrontCode
        self.preferredIconURLString = preferredIconURLString
        self.reloadToken = reloadToken
        self.size = size
        self.cornerRadius = cornerRadius
    }

    var body: some View {
        AppIconImageView(
            appStoreID: appStoreID,
            storefrontCode: storefrontCode,
            preferredIconURLString: preferredIconURLString,
            reloadToken: reloadToken,
            size: size,
            cornerRadius: cornerRadius,
            modelContext: modelContext,
            appCatalogService: services.appCatalogService,
            appIconStore: services.appIconStore
        )
    }
}

struct AppIconImageView: View {
    @Environment(\.displayScale) private var displayScale

    let appStoreID: Int64
    let storefrontCode: String?
    let preferredIconURLString: String?
    let reloadToken: UInt64
    let size: CGFloat
    let cornerRadius: CGFloat
    let modelContext: ModelContext
    let appCatalogService: AppCatalogService
    let appIconStore: AppIconStore

    private struct Request: Equatable {
        let appStoreID: Int64
        let storefrontCode: String?
        let iconURLString: String?
        let reloadToken: UInt64
    }

    private struct LoadID: Equatable {
        let request: Request
        /// An icon can leave the memory while it is on screen.
        let isMissing: Bool
    }

    /// The last icon that was not in memory yet. Its image is nil if there is none.
    @State private var loaded: (request: Request, image: CGImage?)?

    init(
        appStoreID: Int64,
        storefrontCode: String? = nil,
        preferredIconURLString: String? = nil,
        reloadToken: UInt64 = 0,
        size: CGFloat,
        cornerRadius: CGFloat,
        modelContext: ModelContext,
        appCatalogService: AppCatalogService,
        appIconStore: AppIconStore
    ) {
        self.appStoreID = appStoreID
        self.storefrontCode = storefrontCode
        self.preferredIconURLString = preferredIconURLString
        self.reloadToken = reloadToken
        self.size = size
        self.cornerRadius = cornerRadius
        self.modelContext = modelContext
        self.appCatalogService = appCatalogService
        self.appIconStore = appIconStore
    }

    var body: some View {
        // The old icon stays until its replacement is there.
        let loaded = loaded?.request.appStoreID == appStoreID ? loaded : nil
        let image = cachedImage ?? loaded?.image

        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(Color.secondary.opacity(0.12))

            if let image {
                Image(decorative: image, scale: displayScale)
                    .resizable()
                    .scaledToFill()
            } else if loaded == nil {
                DelayedProgressView()
                    .controlSize(progressControlSize)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .task(id: LoadID(request: request, isMissing: image == nil && loaded == nil)) {
            await loadImage(isMissing: image == nil)
        }
    }

    private var request: Request {
        Request(
            appStoreID: appStoreID,
            storefrontCode: storefrontCode,
            iconURLString: preferredIconURLString,
            reloadToken: reloadToken
        )
    }

    private var cachedImage: CGImage? {
        appIconStore.cachedImage(
            for: appStoreID, iconURLString: preferredIconURLString, pointSize: size, displayScale: displayScale
        )
    }

    private var progressControlSize: ControlSize {
        switch size {
        case ..<32:
            .mini
        case ..<48:
            .small
        case ..<72:
            .regular
        default:
            .large
        }
    }

    /// - Parameter isMissing: Whether the view was drawn without the icon.
    private func loadImage(isMissing: Bool) async {
        let request = request
        guard loaded?.request != request else { return }
        if let cachedImage {
            // Another view loaded it since then, and nothing else would draw this one again.
            if isMissing { loaded = (request, cachedImage) }
            return
        }
        let image: CGImage?
        do {
            image = try await appIconStore.image(
                for: appStoreID,
                iconURLString: try await resolveIconURLString(),
                pointSize: size,
                displayScale: displayScale
            )
        } catch {
            image = nil
        }
        guard !Task.isCancelled, image != nil || loaded?.request.appStoreID != appStoreID else { return }
        loaded = (request, image)
    }

    private func resolveIconURLString() async throws -> String? {
        if let preferredIconURLString, !preferredIconURLString.isEmpty {
            return preferredIconURLString
        }

        return try await appCatalogService.iconURLString(
            appStoreID: appStoreID, storefrontCode: storefrontCode, in: modelContext
        )
    }
}
