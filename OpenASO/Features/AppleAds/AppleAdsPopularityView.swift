import SwiftData
import SwiftUI

/// Looks up how often people search for terms in the App Store.
struct AppleAdsPopularityView: View {
    @Environment(MainNavigation.self) private var navigation
    @Query private var trackedApps: [TrackedApp]

    let model: AppleAdsPopularityModel

    @State private var isPresentingAddApp = false

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                AppleAdsPopularityFields(model: model)
                AppleAdsPopularityMessages(model: model)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear { model.suggest(navigation.keywordSelection) }
        .onChange(of: model.report) { announceReport() }
        .sheet(isPresented: $isPresentingAddApp) { AddAppSheet() }
    }

    @ViewBuilder
    private var content: some View {
        if let report = model.report, !report.rows.isEmpty {
            VStack(spacing: 0) {
                AppleAdsPopularityTable(model: model, query: report.query, targets: targets)
                    // Its columns name the country and the weeks, and only a new table fits them into its width.
                    .id(report.query.choiceText)
                    // The numbers may be for other search terms than those in the field.
                    .opacity(model.request == .running ? 0.5 : 1)
                Divider()
                AppleAdsAddKeywordsBar(model: model, targets: targets)
            }
        } else if model.request == .running {
            DelayedProgressView(title: "Loading popularity…")
        } else if let failure = model.request.failure {
            AppleAdsFailureView(title: "Popularity Could Not Be Loaded", failure: failure, tryAgain: model.repeatSearch)
        } else if let report = model.report {
            ContentUnavailableView {
                Label(report.emptyTitle, systemImage: "chart.bar.xaxis")
            } description: {
                Text(AppleAdsPopularityReport.missingTermsNote)
            }
        } else {
            ContentUnavailableView {
                Label("Look Up Search Popularity", systemImage: "chart.bar.xaxis")
            } description: {
                Text("Enter search terms, separated by commas, to see how often people search for them in the App Store.")
            }
        }
    }

    private var targets: AppleAdsKeywordTargets {
        AppleAdsKeywordTargets(apps: trackedApps, openApp: navigation.selectedApp) { terms, app in
            navigation.addKeywords(terms, in: model.report?.query.countryCode, to: app)
        } addApp: {
            isPresentingAddApp = true
        }
    }

    /// Tells VoiceOver what came back, because the focus stays in the field.
    private func announceReport() {
        guard let report = model.report else { return }
        AccessibilityNotification.Announcement(report.summary).post()
    }
}

private struct AppleAdsPopularityFields: View {
    @Bindable var model: AppleAdsPopularityModel

    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            SearchField(
                "meeting notes, voice memo", label: "Search Terms", text: $model.text,
                maximumLines: 4, isFocused: $isFocused
            )
            .answeringFind()
            CountryPicker(selection: $model.countryCode)
            Picker("Period", selection: $model.weekCount) {
                ForEach(AppleAdsPopularityModel.weekCounts, id: \.self) { count in
                    Text(AppleAdsPopularityQuery.title(forWeeks: count)).tag(count)
                }
            }
            .labelsHidden()
            .fixedSize()
            Button("Get Popularity", action: model.search)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!model.canSearch)
        }
        .background {
            // The usual shortcut in a field with several lines. A button can only have one.
            Button("Get Popularity", action: model.search)
                .keyboardShortcut(.return, modifiers: .command)
                .hidden()
        }
        .onAppear { isFocused = true }
    }
}

/// What a person has to know about the search, above the list.
private struct AppleAdsPopularityMessages: View {
    let model: AppleAdsPopularityModel

    var body: some View {
        if let offer = model.offeredSelection {
            MessageRow(
                .info, "You selected \(DisplayText.count(offer.keywords.count, "keyword")) in your app.",
                action: .init(offer.keywords.count == 1 ? "Use It" : "Use Them", perform: model.useOfferedSelection),
                close: model.closeOffer
            )
        }
        if model.hasTooManyTerms {
            MessageRow(
                .needsYou,
                "You can look up \(AppleAdsPopularityModel.maximumTermCount.formatted()) search terms at once. "
                    + "Remove \(DisplayText.count(model.terms.count - AppleAdsPopularityModel.maximumTermCount, "term"))."
            )
        }
        if let report = model.report, !report.rows.isEmpty {
            if let failure = model.request.failure {
                AppleAdsFailureRow(failure: failure, tryAgain: model.repeatSearch)
            } else if model.showsOtherChoice, model.request == .idle {
                MessageRow(.info, "The list still shows \(report.query.choiceText). Press Get Popularity to update it.")
            }
            if let missingText = report.missingText {
                MessageRow(
                    .info, missingText, note: AppleAdsPopularityReport.missingTermsNote, details: report.moreMissingTerms
                )
            }
        }
    }
}
