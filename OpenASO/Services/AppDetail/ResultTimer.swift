import Foundation

/// Takes a result off the screen after five seconds, but not while the pointer is over it.
@MainActor
final class ResultTimer {
    private let duration: Duration
    private var task: Task<Void, Never>?
    private var action: (() -> Void)?

    init(duration: Duration = .seconds(5)) {
        self.duration = duration
    }

    func start(_ action: @escaping () -> Void) {
        self.action = action
        schedule()
    }

    func stop() {
        task?.cancel()
        task = nil
        action = nil
    }

    func hold(_ isHeld: Bool) {
        guard action != nil else { return }
        if isHeld {
            task?.cancel()
        } else {
            schedule()
        }
    }

    private func schedule() {
        task?.cancel()
        task = Task { [weak self, duration] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled, let self, let action = self.action else { return }
            stop()
            action()
        }
    }
}
