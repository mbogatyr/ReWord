import Testing
@testable import ReWordKit

@MainActor
private final class QueueLog {
    var events: [String] = []
}

@Test @MainActor func serialQueueNeverInterleavesOperations() async {
    let queue = AsyncSerialQueue()
    let log = QueueLog()
    let gate = AsyncStream<Void>.makeStream()

    let first = Task { @MainActor in
        await queue.run {
            log.events.append("a-start")
            for await _ in gate.stream { break } // suspends until released
            log.events.append("a-end")
        }
    }
    await Task.yield()
    let second = Task { @MainActor in
        await queue.run {
            log.events.append("b-start")
            log.events.append("b-end")
        }
    }
    for _ in 0..<10 { await Task.yield() }
    #expect(log.events == ["a-start"]) // b waits while a is suspended
    gate.continuation.yield()
    await first.value
    await second.value
    #expect(log.events == ["a-start", "a-end", "b-start", "b-end"])
}

@Test @MainActor func serialQueueOperationCompletesWhenCallerIsCancelled() async {
    let queue = AsyncSerialQueue()
    let log = QueueLog()
    let gate = AsyncStream<Void>.makeStream()

    let caller = Task { @MainActor in
        await queue.run {
            for await _ in gate.stream { break }
            log.events.append("restored")
            return Task.isCancelled
        }
    }
    await Task.yield()
    caller.cancel()
    gate.continuation.yield()
    let sawCancellation = await caller.value
    #expect(!sawCancellation)
    #expect(log.events == ["restored"])
}

@Test @MainActor func serialQueueReturnsOperationResult() async {
    let queue = AsyncSerialQueue()
    let value = await queue.run { "ok" }
    #expect(value == "ok")
}

@Test @MainActor func serialQueueSubmitFromInsideOperationRunsBeforeLaterWork() async {
    let queue = AsyncSerialQueue()
    let log = QueueLog()
    var later: Task<Void, Never>?

    await queue.run {
        log.events.append("op")
        queue.submit { log.events.append("grace") } // follow-up keeps holding the queue
        later = queue.submit { log.events.append("later") } // enqueued afterwards in the same turn
    }
    await later?.value
    #expect(log.events == ["op", "grace", "later"])
}
