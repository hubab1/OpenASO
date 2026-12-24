import SwiftUI

extension View {
    /// Runs `read` now and after changes of the database, while nothing covers
    /// the view. Another `id` starts again.
    /// - Parameter interval: The time between two reads. A long refresh changes the database all the time.
    func followDatabase<ID: Equatable & Sendable>(
        _ id: ID, every interval: Duration = .seconds(1), read: @escaping (ID) async -> Void
    ) -> some View {
        modifier(DatabaseFollower(id: id, interval: interval, read: read))
    }
}

private struct DatabaseFollower<ID: Equatable & Sendable>: ViewModifier {
    @Environment(AppServices.self) private var services
    @Environment(\.isCovered) private var isCovered

    let id: ID
    let interval: Duration
    let read: (ID) async -> Void

    func body(content: Content) -> some View {
        content.task(id: isCovered ? nil : id) {
            guard !isCovered else { return }
            // Listens before it reads, so that no change gets lost.
            let changes = services.backgroundModelStore?.changes()
            await read(id)
            guard let changes else { return }
            for await _ in changes {
                await read(id)
                try? await Task.sleep(for: interval)
            }
        }
    }
}
