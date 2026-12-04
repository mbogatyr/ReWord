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
    func run(_ executable: URL, _ arguments: [String]) async throws -> CommandResult
}

/// Runs a real process off the main thread. Pipes are drained concurrently (no pipe-buffer
/// deadlock) and task cancellation terminates the process.
public struct ProcessCommandRunner: CommandRunner {
    public init() {}

    private final class ProcessBox: @unchecked Sendable {
        let process = Process()
        private let lock = NSLock()
        private var cancelled = false

        func cancel() {
            lock.withLock {
                cancelled = true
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

    public func run(_ executable: URL, _ arguments: [String]) async throws -> CommandResult {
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
                    final class Collected: @unchecked Sendable { var data = Data() }
                    let errBuf = Collected()
                    let group = DispatchGroup()
                    group.enter()
                    DispatchQueue.global(qos: .userInitiated).async {
                        errBuf.data = errPipe.fileHandleForReading.readDataToEndOfFile()
                        group.leave()
                    }
                    let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                    group.wait()
                    box.process.waitUntilExit()
                    cont.resume(returning: CommandResult(
                        status: box.process.terminationStatus,
                        stdout: String(decoding: outData, as: UTF8.self),
                        stderr: String(decoding: errBuf.data, as: UTF8.self)))
                }
            }
        } onCancel: {
            box.cancel()
        }
    }
}
