import AppKit
import ApplicationServices
import ReWordKit

/// Reads the selection in the frontmost app and pastes results back.
///
/// Capture tries Accessibility first and falls back to a synthetic ⌘C. Replace always uses
/// clipboard + ⌘V: it keeps ⌘Z working everywhere, while AX writes skip undo in many Cocoa
/// apps and silently fail in Electron. Every clipboard-touching operation runs on `clipboard`,
/// so a stale run and a new one never interleave their snapshot/restore.
@MainActor
final class AXTextBridge: TextBridging {
    private let pasteboard = NSPasteboard.general
    private let clipboard = AsyncSerialQueue()

    // AX attribute names as literals (the SDK's CFSTR macros are equivalent).
    private static let manualAccessibility = "AXManualAccessibility" as CFString
    private static let focusedElement = "AXFocusedUIElement" as CFString
    private static let selectedText = "AXSelectedText" as CFString
    /// Marks our temporary clipboard content so clipboard managers skip it (nspasteboard.org).
    private static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    func captureSelection() async -> CapturedSelection? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let pid = app.processIdentifier
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 1.0)
        // Electron/Chromium build their AX tree only when asked; errors elsewhere are expected.
        AXUIElementSetAttributeValue(appElement, Self.manualAccessibility, kCFBooleanTrue)

        let focused = Self.focusedElement(of: appElement)
        if let focused, let text = Self.selectedText(of: focused), !text.isEmpty {
            return CapturedSelection(text: text, pid: pid, bundleID: app.bundleIdentifier, context: focused)
        }

        guard let text = await copyViaClipboard(), !text.isEmpty else { return nil }
        return CapturedSelection(text: text, pid: pid, bundleID: app.bundleIdentifier, context: focused)
    }

    func isFocusUnchanged(since selection: CapturedSelection) -> Bool {
        let currentPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        var contextMatches: Bool?
        if let captured = selection.context, currentPID == selection.pid {
            let current = Self.focusedElement(of: AXUIElementCreateApplication(selection.pid))
            contextMatches = current.map { CFEqual($0, captured) } ?? false
        }
        return BridgePolicy.isFocusUnchanged(capturedPID: selection.pid, currentPID: currentPID, contextMatches: contextMatches)
    }

    /// Completes (including the clipboard restore) even if the calling run was cancelled.
    func replaceSelection(with text: String, in selection: CapturedSelection) async throws {
        await clipboard.run { [pasteboard] in
            let snapshot = PasteboardSnapshot.take(from: pasteboard)
            Self.write(text, to: pasteboard)
            let ours = pasteboard.changeCount
            KeySender.press(KeySender.keyV, flags: .maskCommand)
            await Self.delay(milliseconds: 500) // let the target app read the clipboard
            if BridgePolicy.shouldRestoreClipboard(currentChangeCount: pasteboard.changeCount, ourChangeCount: ours) {
                snapshot.restore(to: pasteboard)
            }
        }
    }

    func copyToClipboard(_ text: String) {
        // Queued so it lands after any in-flight capture/paste restore instead of being overwritten.
        Task { [clipboard, pasteboard] in
            await clipboard.run {
                pasteboard.clearContents()
                pasteboard.setString(text, forType: .string)
            }
        }
    }

    // MARK: Private

    /// Synthetic ⌘C: waits up to 300 ms for the app to copy, then puts the user's clipboard back.
    private func copyViaClipboard() async -> String? {
        await clipboard.run { [pasteboard] in
            let snapshot = PasteboardSnapshot.take(from: pasteboard)
            let before = pasteboard.changeCount
            KeySender.press(KeySender.keyC, flags: .maskCommand)
            for _ in 0..<15 {
                await Self.delay(milliseconds: 20)
                if pasteboard.changeCount != before { break }
            }
            guard pasteboard.changeCount != before else { return nil } // nothing copied, nothing to restore
            let text = pasteboard.string(forType: .string)
            snapshot.restore(to: pasteboard)
            return text
        }
    }

    private static func write(_ text: String, to pasteboard: NSPasteboard) {
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        item.setData(Data(), forType: transientType)
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
    }

    private static func focusedElement(of app: AXUIElement) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, focusedElement, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func selectedText(of element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, selectedText, &value) == .success else { return nil }
        return value as? String
    }

    /// Cancellation-immune delay: a restore must never fire early because a run was cancelled.
    private static func delay(milliseconds: Int) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(milliseconds)) {
                continuation.resume()
            }
        }
    }
}
