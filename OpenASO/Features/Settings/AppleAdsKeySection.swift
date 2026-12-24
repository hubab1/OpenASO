import SwiftUI

/// The key of the Platform API: the way to create one, the form for it, and what is saved.
struct AppleAdsKeySection: View {
    @Environment(AppServices.self) private var services

    @Bindable var key: AppleAdsKeyForm
    @State private var showsSteps: Bool

    private static let commands = """
        openssl ecparam -genkey -name prime256v1 -noout -out private-key.pem
        openssl ec -in private-key.pem -pubout -out public-key.pem
        """

    /// - Parameter showsSteps: Whether the steps are open at first.
    init(key: AppleAdsKeyForm, showsSteps: Bool) {
        self.key = key
        _showsSteps = State(initialValue: showsSteps)
    }

    private var store: AppleAdsCredentialStore { services.appleAdsCredentialStore }
    private var showsSavedKey: Bool { store.hasCompleteAPICredentials && !key.isReplacing }

    var body: some View {
        Section {
            if showsSavedKey {
                savedKey
            } else {
                steps
                form
            }
        } header: {
            VStack(alignment: .leading, spacing: 2) {
                Text("Platform API (recommended)")
                if !showsSavedKey {
                    Text("Create a key once. Also unlocks the Apple Ads page.").captionText()
                }
            }
        }
    }

    private var steps: some View {
        DisclosureGroup("How to create your key", isExpanded: $showsSteps) {
            VStack(alignment: .leading, spacing: 12) {
                KeyStep(1, "Check that your Apple Ads user has API access. An administrator can give it.")
                KeyStep(2, "Paste these commands into Terminal to create your key files.") {
                    CopyTextButton("Copy Commands", text: Self.commands)
                }
                CommandBox(text: Self.commands)
                KeyStep(3, "In Apple Ads, open Account Settings > API. Paste the text of public-key.pem and save.")
                KeyStep(4, "Copy the three IDs Apple shows into the fields below, then paste private-key.pem.")
            }
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 10) {
            Group {
                SettingsTextField("Client ID", example: "SEARCHADS.27478e71-3bb0-…", text: $key.clientID)
                SettingsTextField("Team ID", example: "SEARCHADS.27478e71-3bb0-…", text: $key.teamID)
                SettingsTextField("Key ID", example: "bacaebda-e219-41ee-…", text: $key.keyID)
                PrivateKeyField(
                    prompt: "Paste the text of private-key.pem, including the BEGIN and END lines",
                    text: $key.privateKey,
                    showProblem: { key.showProblem($0) }
                )
            }
            .autocorrectionDisabled()
            .disabled(key.isChecking)

            if let issue = key.entered.privateKeyValidationIssue {
                MessageRow(.failed, issue)
            }
            if let problem = key.problem {
                MessageRow(error: problem)
            }
            KeyFormButtons(
                isChecking: key.isChecking,
                canConnect: key.entered.canVerify && key.entered.privateKeyValidationIssue == nil,
                cancel: key.isReplacing ? { key.clear() } : nil
            ) {
                Task { await key.connect(using: services) }
            }
        }
    }

    @ViewBuilder private var savedKey: some View {
        SavedIDRow(name: "Client ID", value: store.apiCredentials.clientID)
        SavedIDRow(name: "Team ID", value: store.apiCredentials.teamID)
        SavedIDRow(name: "Key ID", value: store.apiCredentials.keyID)
        SavedKeyRow(
            removalTitle: "Remove the Apple Ads key from this Mac?",
            removalMessage: "The Apple Ads page and popularity from the Platform API stop working. "
                + "To connect again you need the file private-key.pem or a new key.",
            isDisabled: key.isChecking,
            replace: { key.startReplacing(store.apiCredentials) },
            remove: { key.removeKey(from: store) }
        )
        if store.adAccounts.count > 1 {
            Picker("Ad Account", selection: adAccount) {
                ForEach(store.adAccounts) { account in
                    Text(account.name).tag(Int64?.some(account.id))
                }
            }
            .disabled(key.isChecking)
        } else if let account = store.adAccounts.first?.name ?? store.apiCredentials.adAccountID.nonEmpty {
            SavedIDRow(name: "Ad Account", value: account)
        }
    }

    private var adAccount: Binding<Int64?> {
        Binding {
            Int64(store.apiCredentials.adAccountID)
        } set: { accountID in
            if let accountID { store.selectAdAccount(accountID) }
        }
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
