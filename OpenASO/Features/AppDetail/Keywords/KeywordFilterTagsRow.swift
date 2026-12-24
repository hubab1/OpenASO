import SwiftUI

/// Tells how many keywords are listed and what limits them. A click on a limit
/// takes it away.
struct KeywordFilterTagsRow: View {
    @Environment(AppDetailOptions.self) private var options

    let matchCount: Int
    let keywordCount: Int

    var body: some View {
        let tags = options.keywordFilterTags
        if !tags.isEmpty, keywordCount > 0 {
            FlowLayout(spacing: 6) {
                Text("\(matchCount.formatted()) of \(DisplayText.count(keywordCount, "keyword"))")
                    .monospacedDigit()
                    .padding(.trailing, 6)
                ForEach(tags) { tag in
                    KeywordFilterTagButton(title: tag.title) { options.remove(tag) }
                }
                Button("Clear All") { options.clearKeywordFilters() }
                    .controlSize(.small)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.bottom, 10)
        }
    }
}

private struct KeywordFilterTagButton: View {
    /// Room for "Same rank since the last check". Only a long search is cut.
    private static let maxWidth: CGFloat = 260

    let title: String
    let remove: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: remove) {
            HStack(spacing: 6) {
                Text(title)
                    .lineLimit(1)
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(isHovered ? AnyShapeStyle(.primary) : AnyShapeStyle(.caption))
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: Self.maxWidth, minHeight: 24)
            .fixedSize(horizontal: false, vertical: true)
            .background(.tint.opacity(isHovered ? 0.22 : 0.14), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("Remove Filter: \(title)")
        .accessibilityLabel("Remove filter \(title)")
    }
}

#Preview("Filter Tags") {
    let options = AppDetailOptions()
    options.searchText = "ai"
    options.keywordState.popularity = NumberRange(60...100)
    options.keywordState.change = KeywordChangeFilter(change: .up, since: .period)
    return KeywordFilterTagsRow(matchCount: 15, keywordCount: 36)
        .environment(options)
        .padding(.vertical)
        .frame(width: 560)
}
