import SwiftUI

/// A spinner for something that is usually there at once. It only appears when
/// the wait gets noticeable, so that quick loads do not flicker.
struct DelayedProgressView: View {
    var title: String?

    @State private var isVisible = false

    var body: some View {
        // The stack stays when it is empty, which keeps the task running.
        ZStack {
            if isVisible {
                if let title {
                    ProgressView(title)
                } else {
                    ProgressView()
                }
            }
        }
        .task {
            try? await Task.sleep(for: .milliseconds(300))
            isVisible = !Task.isCancelled
        }
    }
}
