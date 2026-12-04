import Foundation

public struct CommandResult: Sendable, Equatable {
    public var status: Int32
    public var stdout: String
    public var stderr: String

    public init(status: Int32, stdout: String = "", stderr: String = "") {
        self.status = status
        self.stdout = stdout
        self.stderr = stderr
    }
}

public protocol CommandRunner: Sendable {
    /// `timeout == nil` means no limit. On expiry the process is terminated and
    /// `LMStudioError.commandFailed` is thrown.
    func run(_ executable: URL, _ arguments: [String], timeout: Duration?) async throws -> CommandResult
}

extension CommandRunner {
    public func run(_ executable: URL, _ arguments: [String]) async throws -> CommandResult {
        try await run(executable, arguments, timeout: nil)
    }
}

/// Runs a real process off the main thread. Output is collected by poll-based reader threads
/// so a background daemon that inherited the pipes cannot block the call after the process
/// itself exits. Task cancellation and the optional timeout terminate the process.
public struct ProcessCommandRunner: CommandRunner {
    public init() {}

    private final class ProcessBox: @unchecked Sendable {
        let process = Process()
        private let lock = NSLock()
        private var cancelled = false
        private var timedOutFlag = false

        var timedOut: Bool { lock.withLock { timedOutFlag } }

        func cancel() {
            lock.withLock {
                cancelled = true
                if process.isRunning { process.terminate() }
            }
        }

        func expire() {
            lock.withLock {
                timedOutFlag = true
                if process.isRunning { process.terminate() }
            }
        }

        /// Returns false if already cancelled (process not started).
        func start() throws -> Bool {
            try lock.withLock {
                if cancelled { return false }
                try process.run()
                return true
            }
        }
    }

    private final class Collector: @unchecked Sendable {
        private let lock = NSLock()
        private var buffer = Data()
        private var stopped = false

        var data: Data { lock.withLock { buffer } }
        func stop() { lock.withLock { stopped = true } }
        private var shouldStop: Bool { lock.withLock { stopped } }

        func readLoop(fd: Int32) {
            var chunk = [UInt8](repeating: 0, count: 64 * 1024)
            while !shouldStop {
                var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                let rc = poll(&pfd, 1, 50)
                if rc < 0 { if errno == EINTR { continue } else { return } }
                if rc == 0 { continue }
                let n = read(fd, &chunk, chunk.count)
                if n > 0 {
                    lock.withLock { buffer.append(contentsOf: chunk[0..<n]) }
                } else if n == 0 {
                    return
                } else if errno != EINTR && errno != EAGAIN {
                    return
                }
            }
        }
    }

    public func run(_ executable: URL, _ arguments: [String], timeout: Duration?) async throws -> CommandResult {
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw LMStudioError.cliNotFound(executable.path)
        }
        let box = ProcessBox()
        box.process.executableURL = executable
        box.process.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        box.process.standardOutput = outPipe
        box.process.standardError = errPipe
        box.process.standardInput = FileHandle.nullDevice

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<CommandResult, Error>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        guard try box.start() else {
                            cont.resume(throwing: CancellationError())
                            return
                        }
                    } catch {
                        cont.resume(throwing: error)
                        return
                    }
                    if let timeout {
                        let seconds = Double(timeout.components.seconds)
                            + Double(timeout.components.attoseconds) / 1e18
                        DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { box.expire() }
                    }
                    let out = Collector()
                    let err = Collector()
                    let group = DispatchGroup()
                    for (collector, pipe) in [(out, outPipe), (err, errPipe)] {
                        group.enter()
                        let fd = pipe.fileHandleForReading.fileDescriptor
                        Thread.detachNewThread {
                            collector.readLoop(fd: fd)
                            group.leave()
                        }
                    }
                    box.process.waitUntilExit()
                    // Give readers a moment to drain; a daemon holding the pipes must not block us.
                    if group.wait(timeout: .now() + 0.3) == .timedOut {
                        out.stop()
                        err.stop()
                        group.wait()
                    }
                    if box.timedOut {
                        cont.resume(throwing: LMStudioError.commandFailed(
                            L10n.string("Команда не завершилась за \(Int(timeout.map { $0.components.seconds } ?? 0)) с")))
                        return
                    }
                    cont.resume(returning: CommandResult(
                        status: box.process.terminationStatus,
                        stdout: String(decoding: out.data, as: UTF8.self),
                        stderr: String(decoding: err.data, as: UTF8.self)))
                }
            }
        } onCancel: {
            box.cancel()
        }
    }
}
