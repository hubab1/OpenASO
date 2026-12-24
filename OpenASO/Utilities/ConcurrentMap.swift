import Dispatch
import Foundation
import Synchronization

extension Array where Element: Sendable {
    /// Maps the elements on several threads and keeps their order. The calling
    /// thread waits for the result, so never call this on the main thread.
    func concurrentMap<Value: Sendable>(
        batchSize: Int = 16, _ transform: @Sendable (Element) throws -> Value
    ) throws -> [Value] {
        guard count > batchSize else { return try map(transform) }
        let batchCount = (count + batchSize - 1) / batchSize
        let results = Mutex([Result<[Value], any Error>?](repeating: nil, count: batchCount))
        DispatchQueue.concurrentPerform(iterations: batchCount) { batch in
            let start = batch * batchSize
            let result = Result { try self[start..<Swift.min(start + batchSize, count)].map(transform) }
            results.withLock { $0[batch] = result }
        }
        return try results.withLock { try $0.flatMap { try $0?.get() ?? [] } }
    }

    /// Consecutive slices of at most `size` elements.
    func batches(of size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}
