import SwiftUI

/// A spinner for something that is usually there at once. It only appears when
/// the wait gets noticeable, so that quick loads do not flicker.
struct DelayedProgressView: View {
    var title: String?
    /// Puts the spinner on a card, so that it can be read above old rows.
    var isCard = false

    @State private var isVisible = false

    var body: some View {
        // The stack stays when it is empty, which keeps the task running.
        ZStack {
            if isVisible {
                if isCard {
                    spinner
                        .padding(20)
                        .background(.regularMaterial, in: .rect(cornerRadius: 12))
                } else {
                    spinner
                }
            }
        }
        .task {
            try? await Task.sleep(for: .milliseconds(300))
            isVisible = !Task.isCancelled
        }
    }

    @ViewBuilder
    private var spinner: some View {
        if let title {
            ProgressView(title)
        } else {
            ProgressView()
        }
    }
}
