import SwiftUI

/// The middle of Add App: the apps that were found, or why there are none.
struct AddAppResultsView: View {
    let model: AppSearchModel
    let add: (ResolvedApp, AppSearch) -> Void
    let show: (ResolvedApp) -> Void

    var body: some View {
        VStack(spacing: 0) {
            switch model.status {
            case .failed(let error):
                message(MessageRow(error: error, action: .tryAgain(model.search)))
            case .unsupported(let link):
                message(MessageRow(.needsYou, link.message))
            case .idle, .searching, .finished:
                EmptyView()
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private var content: some View {
        if let results = model.results, !results.apps.isEmpty {
            list(results)
        } else {
            switch model.status {
            case .idle, .unsupported:
                ContentUnavailableView(
                    "Find an App",
                    systemImage: "magnifyingglass",
                    description: Text(
                        verbatim: "Type a name, such as “Pages”, or paste a link like apps.apple.com/app/id361309726."
                    )
                )
            case .searching:
                DelayedProgressView(title: "Searching")
            case .finished:
                if let search = model.results?.search {
                    NoAppsView(search: search, model: model)
                }
            case .failed:
                Color.clear
            }
        }
    }

    private func message(_ row: MessageRow) -> some View {
        row
            .padding(.horizontal, AddAppLayout.margin)
            .padding(.vertical, 12)
    }

    private func list(_ results: AppSearchResults) -> some View {
        let isOutdated = model.status != .finished

        return ScrollViewReader { scrollView in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(results.apps) { app in
                        AddAppResultRow(
                            app: app,
                            search: results.search,
                            isTracked: results.trackedIDs.contains(app.appStoreID),
                            isHighlighted: app.appStoreID == model.highlightedID,
                            hasLineBelow: hasLine(below: app, in: results.apps),
                            add: { add(app, results.search) },
                            show: { show(app) }
                        )
                    }
                }
                .accessibilityLabel("Results")
                .disabled(isOutdated)
                .opacity(isOutdated ? 0.4 : 1)
                // A scroll bar that is always visible covers the margin instead of moving the buttons.
                .frame(width: AddAppLayout.width)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: model.highlightedID) { _, id in
                if let id { scrollView.scrollTo(id) }
            }
        }
        // New results start at the top.
        .id(results.search)
        .overlay {
            if model.status == .searching {
                DelayedProgressView(title: "Searching", isCard: true)
            }
        }
    }

    /// A line separates two rows, unless one of them is highlighted.
    private func hasLine(below app: ResolvedApp, in apps: [ResolvedApp]) -> Bool {
        guard let index = apps.firstIndex(where: { $0.id == app.id }), index < apps.count - 1 else { return false }
        return !apps[index...(index + 1)].contains { $0.id == model.highlightedID }
    }
}

private struct NoAppsView: View {
    let search: AppSearch
    let model: AppSearchModel

    var body: some View {
        let text = NoAppsText(search)

        ContentUnavailableView {
            Label(text.title, systemImage: "magnifyingglass")
                .lineLimit(2)
        } description: {
            Text(text.place)
            Text(text.advice)
        } actions: {
            HStack {
                if case .name = search.input {
                    ForEach(AppPlatform.allCases.filter { $0 != search.device }) { device in
                        Button("Search \(device.displayName) Apps") { model.device = device }
                    }
                } else if let country = text.countryInLink {
                    Button("Switch to \(country.name)") { model.countryCode = country.code }
                }
            }
            // On macOS 15 the space is narrow and would cut the titles.
            .fixedSize()
        }
    }
}
