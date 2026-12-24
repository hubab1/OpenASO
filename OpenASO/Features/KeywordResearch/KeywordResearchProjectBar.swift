import SwiftUI

/// Above the table: which project, which of its keywords, and how many.
struct KeywordResearchProjectBar: View {
    let projects: [KeywordResearchProjectSnapshot]
    @Bindable var model: KeywordResearchProjectDetailModel
    let perform: (KeywordResearchCommand) -> Void

    @FocusState private var isSearching: Bool

    var body: some View {
        HStack(spacing: 8) {
            LimitedWidth(limit: 260) { projectMenu }
                .layoutPriority(1)

            if !model.keywords.isEmpty {
                SearchField("Search keywords", text: $model.searchText, isFocused: $isSearching)
                    .frame(minWidth: 120, maxWidth: 240)
                    .focusedSceneValue(\.findAction, FindAction { isSearching = true })
                LimitedWidth(limit: 220) {
                    CountryPicker(selectionOrAll: $model.country, counts: model.countryCounts)
                }
                .layoutPriority(1)
                Spacer(minLength: 8)
                Text(countText)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .fixedSize()
            } else {
                Spacer(minLength: 0)
            }
        }
        .frame(height: 28)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

    private var projectMenu: some View {
        Menu {
            ForEach(projects) { project in
                Toggle(project.name, isOn: Binding {
                    project.generation == model.project.generation
                } set: { _ in
                    perform(.openProject(project))
                })
            }
            Divider()
            Button("New Project…") { perform(.newProject) }
            Button("Edit Project…") { perform(.editProject) }
            Button("Delete Project…") { perform(.deleteProject) }
        } label: {
            // The same arrow as the country next to it. As an image of its own,
            // macOS 15 would put it in front of the name.
            let arrow = Text(Image(systemName: "chevron.down"))
                .font(.system(size: 10))
                .baselineOffset(1)
                .foregroundStyle(.secondary)
            Text("\(shortProjectName)  \(arrow)")
        }
        .menuIndicator(.hidden)
        .accessibilityLabel("Project")
        .accessibilityValue(model.project.name)
        .help(model.project.notes.isEmpty ? model.project.name : "\(model.project.name)\n\(model.project.notes)")
    }

    private var shortProjectName: String {
        let name = model.project.name
        return name.count <= 28 ? name : name.prefix(27).trimmingCharacters(in: .whitespaces) + "…"
    }

    private var countText: String {
        let total = DisplayText.count(model.keywords.count, "keyword")
        return model.isFiltered ? "\(model.rows.count.formatted()) of \(total)" : total
    }
}

/// As wide as its content, but never wider than the limit.
private struct LimitedWidth: Layout {
    let limit: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = min(subviews[0].sizeThatFits(.unspecified).width, limit, proposal.width ?? limit)
        return subviews[0].sizeThatFits(ProposedViewSize(width: width, height: proposal.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// Refresh, or the progress with a way to stop it, and "Add Keywords".
struct KeywordResearchToolbar: ToolbarContent {
    let model: KeywordResearchProjectDetailModel
    let perform: (KeywordResearchCommand) -> Void

    var body: some ToolbarContent {
        if !model.keywords.isEmpty {
            ToolbarItem(placement: .primaryAction) {
                if model.refresher.isRunning {
                    HStack(spacing: 8) {
                        Text(model.refresher.progressText)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .padding(.leading, 10)
                            // VoiceOver would call it "Stop", like the button of this toolbar item.
                            .accessibilityHidden(true)
                        Button("Stop", systemImage: "xmark", action: model.refresher.stop)
                            .accessibilityValue(model.refresher.progressText)
                            .help("Stop checking. Everything that is checked already stays.")
                    }
                } else {
                    Button("Refresh", systemImage: "arrow.clockwise") { perform(.refreshAll) }
                        .help("Check \(DisplayText.count(model.keywords.count, "keyword")) again")
                }
            }
            if #available(macOS 26.0, *) {
                // Without it the two share one shape as soon as neither is purple.
                ToolbarSpacer(.fixed, placement: .primaryAction)
            }
        }
        ToolbarItem(placement: .primaryAction) {
            // An empty project has this button in the middle, and with ticks "Copy to …" is the main one.
            KeywordResearchAddKeywordsButton(isMainAction: !model.keywords.isEmpty && model.tickedIDs.isEmpty) {
                perform(.addKeywords)
            }
            .disabled(!model.hasLoaded)
        }
    }
}

private struct KeywordResearchAddKeywordsButton: View {
    let isMainAction: Bool
    let action: () -> Void

    var body: some View {
        let button = Button(action: action) {
            Label("Add Keywords", systemImage: "plus")
                .labelStyle(.titleAndIcon)
        }
        if isMainAction {
            button.toolbarMainButton()
        } else {
            button
        }
    }
}
