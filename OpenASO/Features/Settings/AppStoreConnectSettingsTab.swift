import SwiftUI

/// The key for App Store Connect, which OpenASO needs to answer reviews.
struct AppStoreConnectSettingsTab: View {
    @Environment(AppServices.self) private var services

    @Bindable var key: AppStoreConnectKeyForm
    @State private var showsSteps: Bool

    private static let keysURL = URL(string: "https://appstoreconnect.apple.com/access/integrations/api")!

    /// - Parameter showsSteps: Whether the steps are open at first.
    init(key: AppStoreConnectKeyForm, showsSteps: Bool) {
        self.key = key
        _showsSteps = State(initialValue: showsSteps)
    }

    private var store: AppStoreConnectCredentialStore { services.appStoreConnectCredentialStore }

    var body: some View {
        SettingsPage {
            Section {
                status
            }
            Section {
                if store.hasCompleteCredentials, !key.isReplacing {
                    savedKey
                } else {
                    steps
                    form
                }
            } header: {
                Text("API Key")
            }
        }
    }

    @ViewBuilder private var status: some View {
        if store.hasCompleteCredentials {
            SettingsStatusRow(.savedKey(
                store.lastCheck,
                isChecking: key.isChecking && !key.isReplacing,
                detail: "You can answer the reviews of your own apps."
            )) {
                Button(store.lastCheck == nil ? "Check" : "Check Again") {
                    Task { await key.checkSavedKey(using: services) }
                }
                .disabled(key.isChecking)
            }
            if services.ownReviewDownload.state != .idle {
                OwnReviewDownloadRow(download: services.ownReviewDownload)
            }
            if let problem = key.problem, !key.isReplacing {
                MessageRow(error: problem, close: { key.showProblem(nil) })
            }
        } else {
            SettingsStatusRow(SettingsStatus(
                .off, "Not connected",
                detail: "Add a key to answer the reviews of your own apps. OpenASO uses it only for reviews."
            ))
        }
    }

    private var steps: some View {
        DisclosureGroup("How to create your key", isExpanded: $showsSteps) {
            VStack(alignment: .leading, spacing: 12) {
                KeyStep(1, "In App Store Connect, open Users and Access > Integrations > App Store Connect API. "
                    + "Only the Account Holder and Admins can create a key.") {
                    Link("Open App Store Connect", destination: Self.keysURL)
                }
                KeyStep(2, "Under Team Keys, click Generate API Key or the Add (+) button.")
                KeyStep(3, "Enter a name, select Customer Support under Access, then click Generate.")
                KeyStep(4, "Click Download API Key next to the new key. Apple lets you download this file only once, "
                    + "so keep it in a safe place.")
                KeyStep(5, "Copy the Issuer ID and the Key ID from the same page into the fields below. "
                    + "Then choose the file you downloaded.")
            }
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 10) {
            Group {
                SettingsTextField("Issuer ID", example: "57246542-96fe-1a63-…", text: $key.issuerID)
                SettingsTextField("Key ID", example: "2X9R4HXF34", text: $key.keyID)
                PrivateKeyField(
                    prompt: "Choose the file AuthKey_….p8, drop it here or paste its text",
                    text: $key.privateKey,
                    showProblem: { key.showProblem($0) }
                )
            }
            .autocorrectionDisabled()
            .disabled(key.isChecking)

            if let problem = key.problem {
                MessageRow(error: problem)
            }
            KeyFormButtons(
                isChecking: key.isChecking,
                canConnect: key.entered.isComplete,
                cancel: key.isReplacing ? { key.clear() } : nil
            ) {
                Task { await key.connect(using: services) }
            }
        }
    }

    @ViewBuilder private var savedKey: some View {
        SavedIDRow(name: "Issuer ID", value: store.credentials.issuerID)
        SavedIDRow(name: "Key ID", value: store.credentials.keyID)
        SavedKeyRow(
            removalTitle: "Remove the App Store Connect key from this Mac?",
            removalMessage: "You can't answer reviews in OpenASO any more. Apple lets you download this file only "
                + "once. Without a copy of it you need a new key.",
            isDisabled: key.isChecking,
            replace: { key.startReplacing(store.credentials) },
            remove: { key.removeKey(from: store) }
        )
    }
}
