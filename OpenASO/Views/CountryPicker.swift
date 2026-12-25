import SwiftUI

extension StorefrontCatalog {
    /// The country for a code from anywhere. Codes the app doesn't know get the name macOS has for them.
    static func country(_ code: String) -> StorefrontDefinition {
        let code = normalizedStorefrontCode(code)
        if let country = definitionsByCode[code] { return country }
        let name = Locale.current.localizedString(forRegionCode: code) ?? code.uppercased()
        return StorefrontDefinition(code: code, name: name, flagEmoji: "🌐", title: "🌐 \(name)")
    }
}

/// A number for each country, such as its keywords, and the title above these numbers.
struct CountryCounts: Equatable {
    /// Such as "Keywords".
    let title: String
    let values: [String: Int]

    /// "6 keywords"
    func text(for code: String) -> String {
        let plural = title.lowercased()
        return DisplayText.count(values[code, default: 0], String(plural.dropLast()), plural)
    }
}

/// The order of countries in all lists.
struct CountrySections: Equatable {
    /// Countries people already use, those with the highest number first.
    let used: [StorefrontDefinition]
    /// All others from A to Z.
    let others: [StorefrontDefinition]

    var all: [StorefrontDefinition] { used + others }

    /// The names in the language of the Mac. `Locale.current` has the language of the app, which is English.
    private static let localNames = names(in: Locale.preferredLanguages.first ?? "en")

    static func names(in language: String) -> [String: String] {
        let locale = Locale(identifier: language)
        return StorefrontCatalog.definitionsByCode.mapValues { locale.localizedString(forRegionCode: $0.code) ?? "" }
    }

    /// - Parameters:
    ///   - pinned: Countries that stay on top, also when they don't match the search.
    ///   - excluded: Countries that are not in the list.
    init(searchText: String = "", counts: [String: Int] = [:], pinned: Set<String> = [], excluded: Set<String> = []) {
        let searchText = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let countries = StorefrontCatalog.definitions.filter { country in
            guard !excluded.contains(country.code) else { return false }
            return searchText.isEmpty
                || pinned.contains(country.code)
                || country.name.localizedStandardContains(searchText)
                || Self.localNames[country.code, default: ""].localizedStandardContains(searchText)
                || country.code.localizedCaseInsensitiveCompare(searchText) == .orderedSame
        }
        func isUsed(_ country: StorefrontDefinition) -> Bool {
            pinned.contains(country.code) || counts[country.code, default: 0] > 0
        }
        /// Typing "ger" should find Germany before Algeria, and "de" before Denmark.
        func distance(_ country: StorefrontDefinition) -> Int {
            if country.code.caseInsensitiveCompare(searchText) == .orderedSame { return 0 }
            let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .anchored]
            let startsWithSearch = [country.name, Self.localNames[country.code, default: ""]].contains {
                $0.range(of: searchText, options: options) != nil
            }
            return startsWithSearch ? 1 : 2
        }
        func byName(_ first: StorefrontDefinition, _ second: StorefrontDefinition) -> Bool {
            first.name.localizedStandardCompare(second.name) == .orderedAscending
        }
        used = countries.filter(isUsed).sorted { first, second in
            let isFirstPinned = pinned.contains(first.code)
            guard isFirstPinned == pinned.contains(second.code) else { return isFirstPinned }
            let firstCount = counts[first.code, default: 0]
            let secondCount = counts[second.code, default: 0]
            return firstCount == secondCount ? byName(first, second) : firstCount > secondCount
        }
        others = countries.filter { !isUsed($0) }.sorted { first, second in
            let firstDistance = distance(first)
            let secondDistance = distance(second)
            return firstDistance == secondDistance ? byName(first, second) : firstDistance < secondDistance
        }
    }
}

extension CountrySections {
    /// Countries in the order of all lists: the highest number first, then from A to Z.
    static func sorted(_ codes: Set<String>, counts: [String: Int]) -> [String] {
        let names = Dictionary(uniqueKeysWithValues: codes.map { ($0, StorefrontCatalog.country($0).name) })
        return codes.sorted { first, second in
            let firstCount = counts[first, default: 0]
            let secondCount = counts[second, default: 0]
            guard firstCount == secondCount else { return firstCount > secondCount }
            return names[first, default: ""] < names[second, default: ""]
        }
    }
}

/// Flag and name of a country, the same on all pages.
struct CountryLabel: View {
    let code: String
    /// Shows the code where the name doesn't fit. The name is then in the tooltip.
    var isCompact = false
    /// How many lines a long name can have.
    var lineLimit = 1

    var body: some View {
        let country = StorefrontCatalog.country(code)
        HStack(spacing: 6) {
            Text(country.flagEmoji)
            Text(isCompact ? country.code.uppercased() : country.name)
                .lineLimit(lineLimit)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(country.name)
        .help(isCompact ? country.name : "")
    }
}

/// Picks a country from a list with a search field. Countries with a number come first.
struct CountryPicker: View {
    private let selection: Binding<String?>
    private let allowsAll: Bool
    private let counts: CountryCounts?

    @State private var isPresented = false

    init(selection: Binding<String>, counts: CountryCounts? = nil) {
        self.selection = Binding {
            selection.wrappedValue
        } set: { code in
            if let code { selection.wrappedValue = code }
        }
        allowsAll = false
        self.counts = counts
    }

    /// - Parameter selection: Nil stands for all countries.
    init(selectionOrAll selection: Binding<String?>, counts: CountryCounts? = nil) {
        self.selection = selection
        allowsAll = true
        self.counts = counts
    }

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            HStack(spacing: 6) {
                if let code = selection.wrappedValue {
                    CountryLabel(code: code)
                } else {
                    AllCountriesLabel()
                }
                Image(systemName: "chevron.down")
                    .imageScale(.small)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityLabel("Country")
        .accessibilityValue(selection.wrappedValue.map { StorefrontCatalog.country($0).name } ?? "All Countries")
        .help("Choose Country")
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            CountryPopover(selection: selection, allowsAll: allowsAll, counts: counts) {
                isPresented = false
            }
        }
    }
}

/// Adds a country to a list, such as another column with prices.
struct AddCountryButton: View {
    /// Countries that are in the list already.
    let excluded: Set<String>
    /// Countries with a number come first.
    var counts: CountryCounts?
    let add: (String) -> Void

    @State private var isPresented = false

    var body: some View {
        Button("Add Country", systemImage: "plus") { isPresented.toggle() }
            .popover(isPresented: $isPresented, arrowEdge: .bottom) {
                CountryPopover(selection: .constant(nil), allowsAll: false, counts: counts, excluded: excluded) {
                    isPresented = false
                } choose: { code in
                    if let code { add(code) }
                }
            }
    }
}

private struct AllCountriesLabel: View {
    var body: some View {
        HStack(spacing: 6) {
            Text("🌎").accessibilityHidden(true)
            Text("All Countries")
        }
    }
}

private struct CountryPopover: View {
    @Binding var selection: String?
    let allowsAll: Bool
    let counts: CountryCounts?
    var excluded: Set<String> = []
    let close: () -> Void
    var choose: ((String?) -> Void)?

    private enum Row: Hashable {
        case all
        case country(String)

        var code: String? {
            if case .country(let code) = self { code } else { nil }
        }
    }

    @State private var searchText = ""
    /// The row that Return picks.
    @State private var highlighted: Row?
    @FocusState private var isSearching: Bool

    private var sections: CountrySections {
        CountrySections(searchText: searchText, counts: counts?.values ?? [:], excluded: excluded)
    }

    private func rows(in sections: CountrySections) -> [Row] {
        let countries = sections.all.map { Row.country($0.code) }
        return allowsAll && searchText.isEmpty ? [.all] + countries : countries
    }

    var body: some View {
        let sections = sections
        let rows = rows(in: sections)
        let current = highlighted.flatMap { rows.contains($0) ? $0 : nil } ?? (searchText.isEmpty ? nil : rows.first)

        VStack(spacing: 0) {
            SearchField("Search countries", text: $searchText, isFocused: $isSearching)
                .padding(10)
                .onKeyPress(.downArrow) { move(by: 1, from: current, in: rows) }
                .onKeyPress(.upArrow) { move(by: -1, from: current, in: rows) }
                .onSubmit { if let current { pick(current) } }

            if let counts {
                HStack {
                    Text("Country")
                    Spacer()
                    Text(counts.title)
                }
                .captionText()
                .padding(.horizontal, 18)
                .padding(.bottom, 4)
                .accessibilityHidden(true)
            }
            Divider()

            if rows.isEmpty {
                ContentUnavailableView.search(text: searchText)
            } else {
                ScrollViewReader { scrollView in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(rows, id: \.self) { row in
                                rowButton(row, isHighlighted: row == current)
                                if row.code != nil, row.code == lastUsedCode(in: sections) {
                                    Divider().padding(.vertical, 4).padding(.horizontal, 8)
                                }
                            }
                        }
                        .accessibilityLabel("Countries")
                        .padding(6)
                    }
                    .onChange(of: highlighted) {
                        if let highlighted { scrollView.scrollTo(highlighted) }
                    }
                }
            }
        }
        .frame(width: 300, height: 400)
        .onAppear { isSearching = true }
        .onChange(of: searchText) { highlighted = nil }
    }

    private func rowButton(_ row: Row, isHighlighted: Bool) -> some View {
        Button {
            pick(row)
        } label: {
            HStack(spacing: 8) {
                if let code = row.code {
                    CountryLabel(code: code)
                } else {
                    AllCountriesLabel()
                }
                if row.code == selection, choose == nil {
                    Image(systemName: "checkmark")
                        .imageScale(.small)
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                }
                Spacer(minLength: 8)
                if let count = count(for: row) {
                    Text(count.formatted())
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .contentShape(.rect)
        }
        .buttonStyle(CountryRowButtonStyle(isHighlighted: isHighlighted))
        .accessibilityAddTraits(row.code == selection && choose == nil ? .isSelected : [])
        .id(row)
    }

    private func count(for row: Row) -> Int? {
        guard let counts else { return nil }
        guard let code = row.code else { return counts.values.values.reduce(0, +) }
        return counts.values[code]
    }

    /// The line below the countries people use. There is none when one of the groups is empty.
    private func lastUsedCode(in sections: CountrySections) -> String? {
        sections.others.isEmpty ? nil : sections.used.last?.code
    }

    private func move(by offset: Int, from current: Row?, in rows: [Row]) -> KeyPress.Result {
        guard !rows.isEmpty else { return .ignored }
        let index = current.flatMap(rows.firstIndex).map { $0 + offset } ?? 0
        highlighted = rows[min(max(index, 0), rows.count - 1)]
        return .handled
    }

    private func pick(_ row: Row) {
        if let choose {
            choose(row.code)
        } else {
            selection = row.code
        }
        close()
    }
}

private struct CountryRowButtonStyle: ButtonStyle {
    let isHighlighted: Bool

    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(.primary.opacity(isHighlighted || isHovered || configuration.isPressed ? 0.08 : 0), in: .rect(cornerRadius: 6))
            .onHover { isHovered = $0 }
    }
}

/// Countries with tick boxes. The ticked ones are on top when the list opens and during a search.
struct CountryChecklist: View {
    private let counts: CountryCounts?
    private let device: AppPlatform?
    @Binding private var selection: Set<String>

    @State private var searchText = ""
    /// Sorted only at certain moments, so that a row does not jump away when people tick it.
    @State private var countries: [StorefrontDefinition] = []
    @State private var hasMatches = true

    /// Everything that sorts the list again.
    private struct Order: Equatable {
        let searchText: String
        let device: AppPlatform?
        let hasCounts: Bool
    }

    /// - Parameter device: What the numbers belong to. Another device sorts the list again.
    init(selection: Binding<Set<String>>, counts: CountryCounts? = nil, device: AppPlatform? = nil) {
        _selection = selection
        self.counts = counts
        self.device = device
    }

    var body: some View {
        VStack(spacing: 8) {
            SearchField("Search countries", text: $searchText)

            VStack(spacing: 0) {
                HStack {
                    Text("Country")
                    Spacer()
                    if let counts { Text(counts.title) }
                }
                .captionText()
                .padding(.horizontal, 10)
                .frame(height: 24)
                .accessibilityHidden(true)
                Divider()

                List {
                    ForEach(countries) { country in
                        CountryChecklistRow(country: country, counts: counts, isOn: $selection[contains: country.code])
                    }
                    if !hasMatches {
                        Text("No country matches “\(searchText)”.")
                            .captionText()
                            .listRowSeparator(.hidden)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .accessibilityLabel("Countries")
            }
            .inputBox()
        }
        .onChange(
            of: Order(searchText: searchText, device: device, hasCounts: counts?.values.isEmpty == false), initial: true
        ) {
            let sections = CountrySections(searchText: searchText, counts: counts?.values ?? [:], pinned: selection)
            countries = sections.all
            hasMatches = CountrySections(searchText: searchText).all.isEmpty == false
        }
    }
}

private struct CountryChecklistRow: View {
    let country: StorefrontDefinition
    let counts: CountryCounts?
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack {
                CountryLabel(code: country.code)
                Spacer()
                if let counts {
                    let count = counts.values[country.code, default: 0]
                    Text(count.formatted())
                        .monospacedDigit()
                        .foregroundStyle(count == 0 ? .secondary : .primary)
                }
            }
            .contentShape(.rect)
        }
        .accessibilityLabel([country.name, counts?.text(for: country.code)].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .listRowSeparatorTint(.secondary.opacity(0.2))
    }
}

extension Set {
    /// Whether the element is in the set, as a binding for a tick box.
    subscript(contains element: Element) -> Bool {
        get { contains(element) }
        set {
            if newValue {
                insert(element)
            } else {
                remove(element)
            }
        }
    }
}

#Preview("Country Picker") {
    @Previewable @State var country: String? = "us"
    @Previewable @State var countries: Set<String> = ["us", "de"]

    let counts = CountryCounts(title: "Keywords", values: ["us": 15, "de": 6, "gb": 5])
    VStack {
        CountryPicker(selectionOrAll: $country, counts: counts)
        CountryChecklist(selection: $countries, counts: counts)
    }
    .padding()
    .frame(width: 360, height: 480)
}
