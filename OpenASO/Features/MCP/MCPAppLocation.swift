import Foundation

/// Assistants keep the path of the app and start it later. This is the path, if the app can stay there.
enum MCPAppLocation {
    /// The program inside the running app. `nil` if the app has to move first.
    static let executablePath: String? = {
        guard let path = Bundle.main.executablePath else { return nil }
        let volume = try? Bundle.main.bundleURL.resourceValues(forKeys: [.volumeIsReadOnlyKey])
        return isTemporary(path, isOnReadOnlyVolume: volume?.volumeIsReadOnly ?? false) ? nil : path
    }()

    /// Is this a disk image, or the random folder from which macOS starts a downloaded app that nobody has moved yet?
    static func isTemporary(_ path: String, isOnReadOnlyVolume: Bool) -> Bool {
        isOnReadOnlyVolume || path.contains("/AppTranslocation/")
    }
}
