import AppKit
import os

/// Quits ReWord and starts it again (to apply a language change).
enum Relauncher {
    private static let log = Logger(subsystem: "com.reword.app", category: "l10n")

    /// Runs `flush` (pending edits), starts a detached shell that waits until this process has exited —
    /// the new instance can't register the global hotkeys while the old one holds them — and then
    /// reopens the app bundle (only if the old process is gone, waiting at most ~20 s), and terminates.
    @MainActor static func relaunch(beforeTerminating flush: () -> Void) {
        flush()
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        // pid and path are passed as positional arguments, so the bundle path needs no quoting.
        task.arguments = ["-c", "i=0; while kill -0 \"$1\" 2>/dev/null && [ $i -lt 200 ]; do sleep 0.1; i=$((i+1)); done; kill -0 \"$1\" 2>/dev/null || exec /usr/bin/open \"$2\"",
                          "sh", String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath]
        do {
            try task.run()
        } catch {
            log.error("relaunch failed: \(error.localizedDescription, privacy: .public)")
            return
        }
        NSApp.terminate(nil)
    }
}
