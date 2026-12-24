import SwiftUI

/// One app in Add App. An app that is in the sidebar already can be shown, any other can be added.
struct AddAppResultRow: View {
    let app: ResolvedApp
    let search: AppSearch
    let isTracked: Bool
    let isHighlighted: Bool
    let hasLineBelow: Bool
    let add: () -> Void
    let show: () -> Void

    var body: some View {
        HStack(spacing: AddAppLayout.iconSpacing) {
            AppIconView(
                appStoreID: app.appStoreID,
                storefrontCode: search.countryCode,
                preferredIconURLString: app.iconURLString,
                size: AddAppLayout.iconSize
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(app.name)
                    .fontWeight(.semibold)
                Text(developer)
                    .captionText()
            }
            .lineLimit(1)
            .help("\(app.name)\n\(developer)")
            // Without this, VoiceOver would read the tooltip as well.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(app.name), \(developer)")
            .accessibilityAddTraits(.isStaticText)

            Spacer(minLength: 0)

            if isTracked {
                AppTag.tracked
            }
            AddAppButton(action, shortcut: isHighlighted ? .defaultAction : nil, action: isTracked ? show : add)
                .accessibilityLabel("\(action) \(app.name)")
        }
        .padding(.horizontal, AddAppLayout.margin)
        .frame(height: 56)
        .background {
            if isHighlighted {
                RoundedRectangle(cornerRadius: 8)
                    .fill(.primary.opacity(0.08))
                    .padding(.horizontal, AddAppLayout.margin - 8)
                    .padding(.vertical, 2)
            }
        }
        .overlay(alignment: .bottom) {
            if hasLineBelow {
                Divider()
                    .padding(.leading, AddAppLayout.margin + AddAppLayout.iconSize + AddAppLayout.iconSpacing)
                    .padding(.trailing, AddAppLayout.margin)
            }
        }
    }

    private var action: String {
        isTracked ? "Show" : "Add"
    }

    /// A pasted link can lead to an app for another device than the chosen one.
    private var developer: String {
        let name = app.sellerName ?? DisplayText.missing
        let device = search.device(of: app)
        return device == search.device ? name : "\(name) · \(device.displayName) app"
    }
}

#Preview("Add App Rows") {
    let apps = [
        ResolvedApp(
            appStoreID: 361309726, bundleID: nil, name: "Pages: Create Documents", sellerName: "Apple Inc.",
            defaultPlatform: .iphone
        ),
        ResolvedApp(
            appStoreID: 842842640, bundleID: nil, name: "Google Docs", sellerName: "Google LLC", defaultPlatform: .iphone
        ),
    ]
    VStack(spacing: 0) {
        ForEach(apps) { app in
            AddAppResultRow(
                app: app,
                search: AppSearch(input: .name("docs"), countryCode: "us", device: .iphone),
                isTracked: app.appStoreID == 842842640,
                isHighlighted: app.appStoreID == 361309726,
                hasLineBelow: false,
                add: {},
                show: {}
            )
        }
    }
    .frame(width: 720)
    .openASOPreviewEnvironment(OpenASOPreviewContainer { _ in })
}
