import Foundation

/// Runs async main-actor operations one at a time, in submission order.
///
/// Each operation runs in its own unstructured task, so cancelling the caller does not
/// interrupt it — an operation that snapshots shared state always gets to restore it.
@MainActor
public final class AsyncSerialQueue {
    private var tail: Task<Void, Never>?

    public init() {}

    /// Enqueues synchronously. Called from inside a running operation, the new operation runs
    /// right after it, before anything enqueued later — a follow-up that keeps holding the queue.
    @discardableResult
    public func submit<T: Sendable>(_ operation: @escaping @MainActor () async -> T) -> Task<T, Never> {
        let previous = tail
        let task = Task { @MainActor in
            await previous?.value
            return await operation()
        }
        tail = Task { _ = await task.value }
        return task
    }

    public func run<T: Sendable>(_ operation: @escaping @MainActor () async -> T) async -> T {
        await submit(operation).value
    }
}
