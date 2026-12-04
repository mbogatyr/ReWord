import Foundation

/// Runs async main-actor operations one at a time, in submission order.
///
/// Each operation runs in its own unstructured task, so cancelling the caller does not
/// interrupt it — an operation that snapshots shared state always gets to restore it.
@MainActor
public final class AsyncSerialQueue {
    private var tail: Task<Void, Never>?

    public init() {}

    public func run<T: Sendable>(_ operation: @escaping @MainActor () async -> T) async -> T {
        let previous = tail
        let task = Task { @MainActor in
            await previous?.value
            return await operation()
        }
        tail = Task { _ = await task.value }
        return await task.value
    }
}
