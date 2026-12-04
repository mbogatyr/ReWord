import AppKit
import ReWordKit

/// Asks before sending a very long selection, then hands focus back to the source app.
@MainActor
final class LongTextConfirmer: LongTextConfirming {
    func confirmLongText(count: Int, returnFocusTo pid: pid_t) async -> Bool {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Выделено \(count) символов. Отправить в нейросеть?"
        alert.addButton(withTitle: "Отправить")
        alert.addButton(withTitle: "Отмена")
        // While a run is active the global Esc hotkey cancels it; close the alert in that case too.
        let confirmed = await withTaskCancellationHandler {
            alert.runModal() == .alertFirstButtonReturn
        } onCancel: {
            DispatchQueue.main.async { MainActor.assumeIsolated { NSApp.abortModal() } }
        }

        if let app = NSRunningApplication(processIdentifier: pid) {
            NSApp.yieldActivation(to: app)
            app.activate()
        }
        // Give the app time to restore its key window and focused element before we paste.
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(200)) { continuation.resume() }
        }
        return confirmed
    }
}
