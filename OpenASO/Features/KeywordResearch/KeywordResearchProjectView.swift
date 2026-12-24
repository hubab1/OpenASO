import SwiftUI

/// The open project: the bar with search and country, messages, the table, and
/// the buttons for ticked keywords.
struct KeywordResearchProjectView: View {
    let projectsModel: KeywordResearchProjectsModel
    let model: KeywordResearchProjectDetailModel
    /// The app that was open last comes first.
    let apps: [KeywordResearchCopyApp]
    let perform: (KeywordResearchCommand) -> Void

    var body: some View {
        VStack(spacing: 0) {
            KeywordResearchProjectBar(projects: projectsModel.projects, model: model, perform: perform)
            Divider()
            KeywordResearchMessages(projectsModel: projectsModel, model: model, perform: perform)
            keywords
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if !model.keywords.isEmpty {
                Divider()
                KeywordResearchSelectionBar(model: model, apps: apps, perform: perform)
                    .undoBarInset(KeywordResearchSelectionBar.height)
            }
        }
        .task(id: model.project.generation) {
            if !model.hasLoaded { await model.load() }
        }
    }

    @ViewBuilder
    private var keywords: some View {
        if !model.hasLoaded {
            if let failure = model.loadFailure {
                KeywordResearchLoadFailureView("Keywords Could Not Be Opened", error: failure, tryAgain: model.load)
            } else {
                DelayedProgressView(title: "Loading keywords…")
            }
        } else if model.keywords.isEmpty {
            ContentUnavailableView {
                Label("No Keywords Yet", systemImage: "text.magnifyingglass")
            } description: {
                Text("Add keywords to see how popular they are and which apps already rank for them.")
            } actions: {
                Button("Add Keywords") { perform(.addKeywords) }
                    .buttonStyle(.borderedProminent)
            }
        } else if model.rows.isEmpty {
            ContentUnavailableView {
                Label("No Matching Keywords", systemImage: "magnifyingglass")
            } description: {
                Text(noMatchText)
            } actions: {
                Button("Show All Keywords", action: model.showAllKeywords)
            }
        } else {
            KeywordResearchKeywordTable(model: model, apps: apps, perform: perform)
        }
    }

    private var noMatchText: String {
        let searchText = model.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let place = model.country.map { " for \(StorefrontCatalog.country($0).name)" } ?? ""
        return searchText.isEmpty
            ? "This project has no keywords\(place)."
            : "No keyword or note\(place) contains “\(searchText)”."
    }
}

/// What went wrong and what is missing, above the table.
private struct KeywordResearchMessages: View {
    @Environment(AppServices.self) private var services
    @AppStorage("keywordResearch.hidesAppleAdsHint", store: .openASOShared) private var hidesAppleAdsHint = false

    let projectsModel: KeywordResearchProjectsModel
    let model: KeywordResearchProjectDetailModel
    let perform: (KeywordResearchCommand) -> Void

    var body: some View {
        let failures = failures
        let hint = appleAdsHint
        if !failures.isEmpty || hint != nil {
            VStack(spacing: 10) {
                ForEach(failures.indices, id: \.self) { failures[$0] }
                hint
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            Divider()
        }
    }

    private var failures: [MessageRow] {
        var rows: [MessageRow] = []
        if let failure = projectsModel.changeFailure {
            rows.append(MessageRow(error: failure, close: projectsModel.closeChangeFailure))
        }
        if let failure = model.changeFailure {
            rows.append(MessageRow(error: failure, close: model.closeChangeFailure))
        }
        if model.hasLoaded, let failure = projectsModel.loadFailure ?? model.loadFailure {
            rows.append(MessageRow(error: failure, action: .tryAgain {
                Task {
                    await projectsModel.load()
                    await model.load()
                }
            }))
        }
        if let failure = model.refresher.failure.text {
            rows.append(MessageRow(
                error: failure,
                action: .tryAgain { perform(.refreshFailedKeywords) },
                close: model.refresher.closeFailure
            ))
        }
        return rows
    }

    private var appleAdsHint: MessageRow? {
        guard !model.keywords.isEmpty, !services.hasAppleAdsPopularityConnection else { return nil }
        if services.appleAdsWebSessionStore.hasSession {
            return MessageRow(
                .needsYou, "Your Apple Ads sign-in has expired. New popularity comes after you sign in again.",
                action: .init("Sign In Again…") { perform(.connectAppleAds) }
            )
        }
        guard !hidesAppleAdsHint else { return nil }
        return MessageRow(
            .info, "Connect Apple Ads to see popularity.",
            action: .init("Connect…") { perform(.connectAppleAds) },
            close: { hidesAppleAdsHint = true }
        )
    }
}
