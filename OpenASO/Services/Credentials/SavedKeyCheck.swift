import Foundation

/// What Apple said about a saved key the last time, without any part of the key.
struct SavedKeyCheck: Codable, Equatable, Sendable {
    let date: Date
    /// Why Apple refused the key. Nil when Apple accepted it.
    var problem: String?
    /// The technical text behind the problem.
    var details: String?
    /// The first of several checks in a row that Apple accepted. Nil when this check is the first one.
    var firstAcceptedAt: Date?

    /// Since when the key works. Nil when it doesn't.
    var worksSince: Date? { isAccepted ? firstAcceptedAt ?? date : nil }
    var isAccepted: Bool { problem == nil }
}

extension UserDefaults {
    func codable<Value: Decodable>(_ type: Value.Type, forKey key: String) -> Value? {
        data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    /// Nil removes the saved value.
    func setCodable(_ value: (some Encodable)?, forKey key: String) {
        if let value, let data = try? JSONEncoder().encode(value) {
            set(data, forKey: key)
        } else {
            removeObject(forKey: key)
        }
    }
}
