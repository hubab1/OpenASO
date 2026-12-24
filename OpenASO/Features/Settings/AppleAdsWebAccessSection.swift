import SwiftUI

/// The way without a key: a sign-in on the website of Apple Ads.
struct AppleAdsWebAccessSection: View {
    let access: AppleAdsWebAccess
    let hasKey: Bool
    /// False while the first row of the tab shows the state of the sign-in.
    let showsStatus: Bool
    @Binding var isExpanded: Bool

    var body: some View {
        Section {
            DisclosureGroup(isExpanded: $isExpanded) {
                VStack(alignment: .leading, spacing: 12) {
                    if showsStatus {
                        AppleAdsWebAccessStatusRows(access: access, hasKey: hasKey)
                        Divider()
                    }
                    AppleAdsSavedLogin(isDisabled: access.state.isBusy)
                    Divider()
                    AppleAdsOwnBrowserSignIn(access: access)
                }
                .padding(.leading, SettingsDisclosureStyle.indent)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Web Access")
                    Text(hasKey
                        ? "Optional. Fills in popularity values the Platform API doesn't have. Can expire."
                        : "Instead of a key, sign in with your Apple Account. Can expire.")
                        .captionText()
                }
            }
        }
    }
}

/// The state of the sign-in, and what a person can do about it.
struct AppleAdsWebAccessStatusRows: View {
    @Environment(AppServices.self) private var services

    let access: AppleAdsWebAccess
    let hasKey: Bool

    private var status: SettingsStatus {
        AppleAdsSettingsStatus.webAccess(
            access.state,
            hasKey: hasKey,
            hasSavedLogin: services.appleAdsCredentialStore.hasWebLoginCredentials
        )
    }

    var body: some View {
        SettingsStatusRow(status) {
            switch access.state {
            case .notConnected, .accountSelectionRequired:
                Button("Sign In…", action: signIn)
            case .expiredSession:
                Button("Sign In Again…", action: signIn)
            case .notChecked:
                Button("Check", action: check)
                signOutButton
            case .connected, .apiIssue:
                Button("Check Again", action: check)
                signOutButton
            case .noLinkedApps:
                signOutButton
            case .openingBrowser, .detectingLinkedApp, .validatingSession:
                EmptyView()
            }
        }
        if access.state.asksForApp {
            AppleAdsAppChoice(access: access)
        }
        if let problem = access.problem {
            MessageRow(error: problem)
        }
    }

    private var signOutButton: some View {
        Button("Sign Out") { Task { await access.signOut(using: services) } }
    }

    private func signIn() {
        Task { await access.signIn(using: services) }
    }

    private func check() {
        Task { await access.check(using: services) }
    }
}

/// Apple Ads tells the popularity only to the owner of an app, so Web Access needs to know one.
private struct AppleAdsAppChoice: View {
    @Environment(AppServices.self) private var services

    let access: AppleAdsWebAccess

    /// Nil until the list has been read.
    @State private var apps: [AppleAdsOwnApp]?
    @State private var typesID = false
    @State private var typedText = ""

    private var typedID: Int64? { AppleAdsOwnApp.id(in: typedText) }

    var body: some View {
        LabeledContent("Your App") {
            Menu(currentApp ?? "Choose App") {
                ForEach(apps ?? []) { app in
                    Button(app.name) { use(app.id) }
                }
                Divider()
                Button("Enter App Store ID…") { typesID = true }
            }
            .fixedSize()
        }
        .task {
            guard let store = services.backgroundModelStore else { return }
            apps = (try? await store.read { try AppleAdsOwnApp.all(in: $0) }) ?? []
        }

        if typesID {
            HStack {
                SettingsTextField(
                    "App Store ID",
                    example: "6608976383",
                    help: "The number at the end of the app's link in the App Store.",
                    text: $typedText
                )
                .onSubmit(useTypedID)
                Button("Use This App", action: useTypedID)
                    .disabled(typedID == nil)
            }
        }
    }

    /// The app that Apple Ads was asked about. It doesn't have to be one of the apps in OpenASO.
    private var currentApp: String? {
        guard let apps, let id = services.settingsStore.popularityContextAppStoreID else { return nil }
        return apps.first { $0.id == id }?.name ?? "App \(id)"
    }

    private func useTypedID() {
        if let typedID { use(typedID) }
    }

    private func use(_ appStoreID: Int64) {
        Task { await access.use(appStoreID: appStoreID, using: services) }
    }
}

/// The Apple Account that OpenASO types into Apple's sign-in page.
private struct AppleAdsSavedLogin: View {
    @Environment(AppServices.self) private var services

    let isDisabled: Bool

    @State private var login = AppleAdsWebLoginCredentials(username: "", password: "")
    @State private var problem: ErrorText?

    private var store: AppleAdsCredentialStore { services.appleAdsCredentialStore }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if store.hasWebLoginCredentials {
                savedLogin
            } else {
                form
            }
            if let problem {
                MessageRow(error: problem)
            }
        }
        .disabled(isDisabled)
    }

    private var savedLogin: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Saved Login")
                Text("\(store.webLoginCredentials.username), password saved in Keychain")
                    .captionText()
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
            RemovalButton(
                "Remove Login",
                question: "Remove the saved login from this Mac?",
                message: "OpenASO forgets this Apple Account and its password. You can still sign in yourself."
            ) {
                store.clearWebLoginCredentials()
            }
        }
    }

    @ViewBuilder private var form: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Saved Login")
            Text("Optional. OpenASO fills this in on Apple's sign-in page when you sign in again.\n"
                + "Leave it empty to sign in yourself.")
                .captionText()
                .fixedSize(horizontal: false, vertical: true)
        }
        HStack(spacing: 12) {
            SettingsTextField("Apple Account", example: "name@example.com", text: $login.username)
                .textContentType(.username)
                .autocorrectionDisabled()
            SettingsTextField("Password", example: "Password", isSecure: true, text: $login.password)
                .textContentType(.password)
        }
        .onSubmit(save)
        HStack {
            Text("Stays in your Keychain.").captionText()
            Spacer()
            Button("Save Login", action: save)
                .disabled(!login.isComplete)
        }
    }

    private func save() {
        guard login.isComplete else { return }
        do {
            try store.saveWebLoginCredentials(login)
            login = AppleAdsWebLoginCredentials(username: "", password: "")
            problem = nil
        } catch {
            problem = ErrorText(error)
        }
    }
}

/// For people who can't or don't want to sign in inside OpenASO: they copy the sign-in of their browser.
private struct AppleAdsOwnBrowserSignIn: View {
    @Environment(AppServices.self) private var services
    @Environment(\.openURL) private var openURL

    let access: AppleAdsWebAccess

    @State private var copiedText = ""

    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 12) {
                KeyStep(1, "Open Apple Ads in your browser and sign in.") {
                    Button("Open Apple Ads") { openURL(AppleAdsWebLoginController.signInURL) }
                }
                KeyStep(2, "Open the JavaScript console of that page. In Chrome it is in View > Developer, "
                    + "in Safari in Develop.")
                KeyStep(3, "Paste this command there and press Return. It copies your sign-in.") {
                    CopyTextButton("Copy Command", text: AppleAdsPastedSession.copySnippet)
                }
                KeyStep(4, "Paste what you copied into this field.")
                HStack {
                    SettingsTextField(
                        "Copied Sign-In",
                        example: "XSRF-TOKEN-CM=…",
                        help: "It gives access to your Apple Ads account. Never share it.",
                        isSecure: true,
                        text: $copiedText
                    )
                    .onSubmit(connect)
                    Button("Use Sign-In", action: connect)
                        .disabled(copiedText.allSatisfy(\.isWhitespace))
                }
            }
            .disabled(access.state.isBusy)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("Sign In With Your Own Browser")
                Text("If the sign-in window doesn't work for you, copy the sign-in from your browser.")
                    .captionText()
            }
        }
    }

    private func connect() {
        let text = copiedText
        Task {
            guard await access.connect(withPastedText: text, using: services) else { return }
            copiedText = ""
            if NSPasteboard.general.string(forType: .string) == text {
                NSPasteboard.general.clearContents()
            }
        }
    }
}
