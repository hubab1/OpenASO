import SwiftUI

struct AppDetailRefreshToolbarButton: View {
    let refresh: AppDetailRefreshModel
    let options: AppDetailOptions
    let start: (AppDetailManualRefreshScope) -> Void

    private var help: String {
        switch options.storefront {
        case .all:
            return "Refresh Tracked and Default Countries"
        case .storefront(_, let title):
            return "Refresh \(title)"
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Menu {
                Button {
                    start(.allStorefronts)
                } label: {
                    Label("Refresh All Storefronts", systemImage: "globe")
                }

                Button {
                    start(.allApps)
                } label: {
                    Label("Refresh All Apps (Focused Countries)", systemImage: "arrow.triangle.2.circlepath")
                }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            } primaryAction: {
                start(.focused)
            }
            .disabled(refresh.isRefreshing)
            .help(help)

            if refresh.isRefreshing {
                if refresh.isStopping {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel("Stopping refresh")
                } else {
                    Button("Stop", systemImage: "stop.fill", action: refresh.stop)
                        .help("Stop this manual refresh")
                }
            }
        }
    }
}

struct AppDetailWorkspaceViewPicker: View {
    @Bindable var options: AppDetailOptions

    var body: some View {
        HStack(spacing: 0) {
            Picker("View", selection: $options.workspaceView) {
                ForEach(AppDetailWorkspaceView.allCases) { view in
                    Text(view.title)
                        .tag(view)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.large)
        }
        .padding(.horizontal, 2)
        .help("Choose View")
    }
}

struct AppDetailStorefrontPickerButton: View {
    let workspace: KeywordWorkspaceModel
    let options: AppDetailOptions

    @State private var isShowingStorefrontPicker = false
    @State private var storefrontSearchText = ""

    var body: some View {
        Button {
            isShowingStorefrontPicker.toggle()
        } label: {
            HStack(spacing: 8) {
                Text(options.storefront.icon)
                Text(options.storefront.shortTitle)
                    .fontWeight(.semibold)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(minWidth: 150)
            .activeToolbarBorder(options.storefront != .all)
        }
        .buttonStyle(.plain)
        .popover(isPresented: $isShowingStorefrontPicker, arrowEdge: .bottom) {
            AppDetailStorefrontPickerPopover(
                workspace: workspace,
                options: options,
                searchText: $storefrontSearchText,
                isPresented: $isShowingStorefrontPicker
            )
        }
        .help("Choose Country")
    }
}

struct AppDetailFilterToolbarItems: View {
    @Bindable var options: AppDetailOptions

    var body: some View {
        AppDetailDateRangeToolbarMenu(selectedDateRange: $options.keywordState.selectedDateRange)
        AppDetailFilterButton(state: $options.keywordState)
    }
}

struct AppDetailDateRangeToolbarMenu: View {
    @Binding var selectedDateRange: TrendDateRange

    var body: some View {
        AppDetailToolbarMenu(label: selectedDateRange.title, systemImage: "calendar") {
            ForEach(TrendDateRange.allCases) { option in
                Button(option.title) {
                    selectedDateRange = option
                }
            }
        }
    }
}

struct AppDetailToolbarSearchField: View {
    @Bindable var options: AppDetailOptions

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)

            TextField(options.workspaceView.searchPlaceholder, text: $options.searchText)
                .textFieldStyle(.plain)
                .background(.clear)

            if !options.searchText.isEmpty {
                Button {
                    options.searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear Search")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .frame(width: 240)
    }
}

struct AppDetailImportExportToolbarMenu: View {
    let exportAction: () -> Void
    let exportHistoryAction: () -> Void
    let importAction: () -> Void
    let isImportDisabled: Bool

    var body: some View {
        Menu {
            Button(action: exportAction) {
                Label("Export CSV", systemImage: "square.and.arrow.up")
            }

            Button(action: exportHistoryAction) {
                Label("Export Historical Rankings CSV", systemImage: "clock.arrow.circlepath")
            }

            Button(action: importAction) {
                Label("Import CSV", systemImage: "square.and.arrow.down")
            }
            .disabled(isImportDisabled)
        } label: {
            Label("Import/Export", systemImage: "square.and.arrow.up")
                .labelStyle(.iconOnly)
                .padding(.horizontal, 2)
        }
        .help("Import or Export CSV")
    }
}

struct AppDetailExportToolbarButton: View {
    let title: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: "square.and.arrow.up")
                .labelStyle(.titleAndIcon)
        }
        .help(help)
    }
}

struct AppDetailAddKeywordsToolbarButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Add Keywords", systemImage: "plus")
                .labelStyle(.titleAndIcon)
                .foregroundStyle(.white)
        }
        .background(Color.accentColor)
        .clipShape(Capsule())
        .help("Add Keywords")
    }
}

private struct AppDetailFilterButton: View {
    @Binding var state: KeywordWorkspaceState

    @State private var isShowingFilters = false

    var body: some View {
        Button {
            isShowingFilters.toggle()
        } label: {
            Label("Filters", systemImage: "slider.horizontal.3")
                .labelStyle(.iconOnly)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .activeToolbarBorder(state.hasActiveFilters)
        }
        .buttonStyle(.plain)
        .help("Filters")
        .popover(isPresented: $isShowingFilters, arrowEdge: .bottom) {
            AppDetailFilterPopover(state: $state)
        }
    }
}

private struct AppDetailFilterPopover: View {
    @Binding var state: KeywordWorkspaceState

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Filters")
                .font(.headline)

            Picker("Device", selection: $state.selectedPlatformFilter) {
                ForEach(PlatformFilter.allCases) { filter in
                    Label(filter.title, systemImage: filter.systemImage)
                        .tag(filter)
                }
            }
            .pickerStyle(.menu)

            Divider()
            FilterRangeSlider(range: $state.popularityFilterRange, configuration: .popularity)
            Divider()
            FilterRangeSlider(range: $state.difficultyFilterRange, configuration: .difficulty)
            Divider()
            FilterRangeSlider(range: $state.positionFilterRange, configuration: .position)
            Divider()
            Toggle("Changed only", isOn: $state.showsOnlyChangedKeywords)
                .toggleStyle(.checkbox)
            Divider()
            FilterRangeSlider(range: $state.changeFilterRange, configuration: .change)
            Divider()

            HStack {
                Spacer()
                Button("Reset") { state.resetFilters() }
                    .controlSize(.small)
                Spacer()
            }
        }
        .padding(16)
        .frame(width: 300)
    }
}

private struct AppDetailStorefrontPickerPopover: View {
    let workspace: KeywordWorkspaceModel
    let options: AppDetailOptions
    @Binding var searchText: String
    @Binding var isPresented: Bool

    var body: some View {
        AppDetailStorefrontPickerList(
            storefronts: StorefrontPickerOption.all(countingKeywordsIn: workspace.rows ?? []),
            options: options,
            searchText: $searchText,
            isPresented: $isPresented
        )
        .padding(10)
        .frame(width: 420, height: 520)
    }
}

private extension StorefrontPickerOption {
    /// The countries with the most keywords come first.
    static func all(countingKeywordsIn rows: [KeywordWorkspaceRow]) -> [StorefrontPickerOption] {
        let keywordCounts = rows.reduce(into: [:]) { $0[$1.track.storefront, default: 0] += 1 }
        let options = StorefrontCatalog.definitions.map { storefront in
            StorefrontPickerOption(
                filter: .storefront(code: storefront.code, title: storefront.title),
                code: storefront.code,
                icon: storefront.flagEmoji,
                title: storefront.name,
                keywordCount: keywordCounts[storefront.code, default: 0]
            )
        }
        let all = StorefrontPickerOption(filter: .all, code: "all", icon: "🌎", title: "All", keywordCount: rows.count)
        return [all] + options.sorted {
            if $0.keywordCount == $1.keywordCount {
                return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
            return $0.keywordCount > $1.keywordCount
        }
    }
}

/// Searches the countries without counting and sorting them again.
private struct AppDetailStorefrontPickerList: View {
    let storefronts: [StorefrontPickerOption]
    let options: AppDetailOptions
    @Binding var searchText: String
    @Binding var isPresented: Bool

    private var filteredStorefronts: [StorefrontPickerOption] {
        let search = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !search.isEmpty else { return storefronts }
        return storefronts.filter {
            $0.title.localizedCaseInsensitiveContains(search) || $0.code.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            AppDetailStorefrontSearchField(storefrontSearchText: $searchText)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(filteredStorefronts) { storefront in
                        AppDetailStorefrontOptionRow(
                            option: storefront, isSelected: storefront.filter == options.storefront
                        ) {
                            options.storefront = storefront.filter
                            isPresented = false
                            searchText = ""
                        }
                    }
                }
            }
        }
    }
}

private struct AppDetailStorefrontSearchField: View {
    @Binding var storefrontSearchText: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)

            TextField("Search a Country", text: $storefrontSearchText)
                .textFieldStyle(.plain)

            Button(action: clearSearch) {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Clear Country Search")
        }
        .font(.title3)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private func clearSearch() {
        storefrontSearchText = ""
    }
}

private struct AppDetailStorefrontOptionRow: View {
    let option: StorefrontPickerOption
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Button(action: select) {
                HStack(spacing: 12) {
                    Text(option.icon)
                        .font(.title2)
                        .frame(width: 28)

                    Text(option.title)
                        .font(.title3.weight(.medium))

                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Color.accentColor)
                    }

                    Spacer()

                    Text(option.keywordCount.formatted())
                        .font(.title3.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
                .padding(.horizontal, 14)
                .padding(.vertical, 13)
            }
            .buttonStyle(.plain)

            Divider()
                .padding(.leading, 54)
        }
    }
}

private struct AppDetailToolbarMenu<Content: View>: View {
    let label: String
    let systemImage: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        Menu {
            content()
        } label: {
            Label(label, systemImage: systemImage)
                .labelStyle(.titleAndIcon)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background {
                    AppDetailToolbarPill()
                }
        }
        .menuStyle(.borderlessButton)
    }
}

private struct AppDetailToolbarPill: View {
    var body: some View {
        Capsule(style: .continuous)
            .fill(Color(NSColor.controlBackgroundColor))
            .overlay(
                Capsule(style: .continuous)
                    .stroke(Color.secondary.opacity(0.12))
            )
    }
}

private extension View {
    @ViewBuilder
    func activeToolbarBorder(_ isActive: Bool) -> some View {
        if isActive {
            overlay {
                Capsule(style: .continuous)
                    .stroke(.purple, lineWidth: 1.5)
            }
        } else {
            self
        }
    }
}
