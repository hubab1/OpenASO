import SwiftUI

/// The numbers over all apps. Each one is a button that lists exactly the keywords it counts.
struct AllAppsFigures: View {
    let model: AllAppsModel
    let figures: [AllAppsPage.Figure]

    var body: some View {
        KeywordFigureGroup(title: model.contentPeriod?.title ?? "Since Last Check") {
            ForEach(figures, content: button)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func button(for figure: AllAppsPage.Figure) -> some View {
        let isActive = model.options.change == figure.change

        return KeywordFigureLabelButton(
            isEmpty: figure.count == 0,
            isActive: isActive,
            help: isActive ? "Show All Keywords That Moved" : "Show Only These Keywords",
            accessibilityLabel: figure.text(in: model.contentPeriod)
        ) {
            model.toggle(figure.change)
        } number: {
            KeywordChangeNumber(change: figure.change, count: figure.count, total: figure.total)
        } label: {
            Text(figure.change.moveTitle)
        }
    }
}

extension AllAppsPage.Figure {
    /// "2 keywords are new since the last check"
    /// - Parameter period: Nil since the last check.
    func text(in period: Period?) -> String {
        KeywordChangeFilter(change: change, since: period == nil ? .lastCheck : .period)
            .text(for: count, in: period ?? .allTime)
    }
}
