import Foundation
@testable import ReWordKit

/// Canned results keyed by an argument prefix (longest matching prefix wins). Each key holds a
/// queue: results are consumed in order and the last one repeats. Unmatched calls return exit 0.
final class MockCommandRunner: CommandRunner, @unchecked Sendable {
    private let lock = NSLock()
    private var responses: [[String]: [CommandResult]] = [:]
    private var recorded: [[String]] = []
    private var recordedTimeouts: [Duration?] = []

    init(_ responses: [[String]: [CommandResult]] = [:]) { self.responses = responses }

    var calls: [[String]] { lock.withLock { recorded } }
    var timeouts: [Duration?] { lock.withLock { recordedTimeouts } }

    func set(_ prefix: [String], _ results: CommandResult...) {
        lock.withLock { responses[prefix] = results }
    }

    func run(_ executable: URL, _ arguments: [String], timeout: Duration?) async throws -> CommandResult {
        lock.withLock {
            recorded.append(arguments)
            recordedTimeouts.append(timeout)
            let key = responses.keys
                .filter { arguments.starts(with: $0) }
                .max { $0.count < $1.count }
            guard let key, var queue = responses[key], !queue.isEmpty else {
                return CommandResult(status: 0, stdout: "", stderr: "")
            }
            let result = queue.count > 1 ? queue.removeFirst() : queue[0]
            responses[key] = queue
            return result
        }
    }
}
