import Foundation

/// Transient startup status; never persisted and never starts maintenance work.
enum StoragePreparationProgress: Equatable, Sendable {
    case opening
    case waitingForClients
    case archiving(completed: Int, total: Int)
    /// How much of the stored history is packed, from 0 to 1.
    case packing(Double)
    case compacting
    case ready
}
