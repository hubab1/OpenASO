import SwiftUI

extension View {
    /// Runs `read` now and after changes of the database, at most once a
    /// second, while nothing covers the view. Another `id` starts again.
    func followDatabase<ID: Equatable & Sendable>(_ id: ID, read: @escaping (ID) async -> Void) -> some View {
        modifier(DatabaseFollower(id: id, read: read))
    }
}

private struct DatabaseFollower<ID: Equatable & Sendable>: ViewModifier {
    @Environment(AppServices.self) private var services
    @Environment(\.isCovered) private var isCovered

    let id: ID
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
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}
