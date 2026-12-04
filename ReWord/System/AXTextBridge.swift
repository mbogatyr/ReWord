import AppKit
import ApplicationServices
import ReWordKit

/// Reads the selection in the frontmost app and pastes results back.
///
/// Capture trusts Accessibility whenever it answers and falls back to a synthetic ⌘C only when it
/// can't. Replace always uses clipboard + ⌘V: it keeps ⌘Z working everywhere, while AX writes skip
/// undo in many Cocoa apps and silently fail in Electron. Every clipboard-touching operation runs on
/// `clipboard`, so a stale run and a new one never interleave their snapshot/restore.
@MainActor
final class AXTextBridge: TextBridging {
    enum BridgeError: LocalizedError {
        case focusChanged
        var errorDescription: String? { "Окно сменилось — вставка отменена" }
    }

    /// What `CapturedSelection.context` holds: the focused element and its selection at capture time.
    private final class CaptureContext {
        let element: AXUIElement
        let range: BridgePolicy.TextRange?
        init(element: AXUIElement, range: BridgePolicy.TextRange?) {
            self.element = element
            self.range = range
        }
    }

    private let pasteboard = NSPasteboard.general
    private let clipboard = AsyncSerialQueue()

    // AX attribute names as literals (the SDK's CFSTR macros are equivalent).
    private static let manualAccessibility = "AXManualAccessibility" as CFString
    private static let focusedElementAttribute = "AXFocusedUIElement" as CFString
    private static let selectedTextAttribute = "AXSelectedText" as CFString
    private static let selectedRangeAttribute = "AXSelectedTextRange" as CFString
    /// A hung target app must not freeze the main actor for the default ~6 s.
    private static let messagingTimeout: Float = 1.0
    /// Marks our temporary clipboard content so clipboard managers skip it (nspasteboard.org).
    private static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    private static let vscodeEditorData = NSPasteboard.PasteboardType("vscode-editor-data")

    init() {
        // Applies to every AX element this process messages; per-element timeouts are set below too.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), Self.messagingTimeout)
    }

    func captureSelection() async -> CapturedSelection? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let pid = app.processIdentifier
        let appElement = Self.appElement(pid)
        // Electron/Chromium build their AX tree only when asked; errors elsewhere are expected.
        AXUIElementSetAttributeValue(appElement, Self.manualAccessibility, kCFBooleanTrue)

        let focused = Self.focusedElement(of: appElement)
        let range = focused.flatMap(Self.selectedRange)
        let context = focused.map { CaptureContext(element: $0, range: range) }
        let read = focused.map(Self.selectedText) ?? .unavailable

        func selection(_ text: String) -> CapturedSelection {
            CapturedSelection(text: text, pid: pid, bundleID: app.bundleIdentifier, context: context)
        }
        switch BridgePolicy.captureDecision(read: read, selectedRangeLength: range?.length) {
        case .use(let text):
            return selection(text)
        case .noSelection:
            return nil
        case .fallback:
            guard let text = await copyViaClipboard(), !text.isEmpty else { return nil }
            return selection(text)
        }
    }

    func isFocusUnchanged(since selection: CapturedSelection) -> Bool {
        let currentPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let captured = selection.context as? CaptureContext
        var contextMatches: Bool?
        var currentRange: BridgePolicy.TextRange?
        if let captured, currentPID == selection.pid {
            let current = Self.focusedElement(of: Self.appElement(selection.pid))
            contextMatches = current.map { CFEqual($0, captured.element) } ?? false
            currentRange = current.flatMap(Self.selectedRange)
        }
        return BridgePolicy.isFocusUnchanged(capturedPID: selection.pid, currentPID: currentPID,
                                             contextMatches: contextMatches,
                                             capturedRange: captured?.range, currentRange: currentRange)
    }

    /// Completes (including the clipboard restore) even if the calling run was cancelled.
    /// Throws `BridgeError.focusChanged` if focus moved while waiting for the clipboard queue.
    func replaceSelection(with text: String, in selection: CapturedSelection) async throws {
        let pasted = await clipboard.run { [self, pasteboard] in
            guard isFocusUnchanged(since: selection) else { return false }
            let snapshot = PasteboardSnapshot.take(from: pasteboard)
            Self.write(text, to: pasteboard)
            let ours = pasteboard.changeCount
            KeySender.press(KeySender.keyV, flags: .maskCommand)
            await Self.delay(milliseconds: 500) // let the target app read the clipboard
            if BridgePolicy.shouldRestoreClipboard(currentChangeCount: pasteboard.changeCount, ourChangeCount: ours) {
                snapshot.restore(to: pasteboard)
            }
            return true
        }
        if !pasted { throw BridgeError.focusChanged }
    }

    func copyToClipboard(_ text: String) {
        // Queued so it lands after any in-flight capture/paste restore instead of being overwritten.
        clipboard.submit { [pasteboard] in
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
        }
    }

    // MARK: Clipboard fallback

    /// Synthetic ⌘C, then puts the user's clipboard back.
    private func copyViaClipboard() async -> String? {
        await clipboard.run { [clipboard, pasteboard] in
            let snapshot = PasteboardSnapshot.take(from: pasteboard)
            let before = pasteboard.changeCount
            let changed: @MainActor () -> Bool = { pasteboard.changeCount != before }
            KeySender.press(KeySender.keyC, flags: .maskCommand)

            guard await Self.wait(upTo: 600, until: changed) else {
                // Nothing copied yet. Keep holding the queue for a grace window so a late copy
                // can't land unseen and clobber the user's clipboard.
                clipboard.submit {
                    guard await Self.wait(upTo: 1000, until: changed) else { return }
                    _ = await Self.wait(upTo: 200) { pasteboard.string(forType: .string) != nil }
                    snapshot.restore(to: pasteboard)
                }
                return nil
            }
            // The count bumps on the writer's clearContents; give it time to put the data in.
            _ = await Self.wait(upTo: 200) { pasteboard.string(forType: .string) != nil }
            let text = pasteboard.string(forType: .string)
            let editorData = pasteboard.string(forType: Self.vscodeEditorData)
            snapshot.restore(to: pasteboard)
            return BridgePolicy.isEmptySelectionCopy(vscodeEditorData: editorData) ? nil : text
        }
    }

    private static func write(_ text: String, to pasteboard: NSPasteboard) {
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        item.setData(Data(), forType: transientType)
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
    }

    // MARK: Accessibility reads

    static func appElement(_ pid: pid_t) -> AXUIElement {
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, messagingTimeout)
        return element
    }

    static func focusedElement(of app: AXUIElement) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, focusedElementAttribute, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let element = value as! AXUIElement
        AXUIElementSetMessagingTimeout(element, messagingTimeout)
        return element
    }

    private static func selectedText(of element: AXUIElement) -> BridgePolicy.SelectedTextRead {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, selectedTextAttribute, &value) == .success,
              let text = value as? String else { return .unavailable }
        return .text(text)
    }

    private static func selectedRange(of element: AXUIElement) -> BridgePolicy.TextRange? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, selectedRangeAttribute, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &range) else { return nil }
        return BridgePolicy.TextRange(location: range.location, length: range.length)
    }

    /// Bounds of the focused element's selection (or caret) in AX global coordinates (top-left origin).
    static func caretBounds(pid: pid_t) -> CGRect? {
        guard let element = focusedElement(of: appElement(pid)) else { return nil }
        var rangeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, selectedRangeAttribute, &rangeValue) == .success,
              let rangeValue, CFGetTypeID(rangeValue) == AXValueGetTypeID() else { return nil }
        var bounds: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
                element, "AXBoundsForRange" as CFString, rangeValue, &bounds) == .success,
              let bounds, CFGetTypeID(bounds) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(bounds as! AXValue, .cgRect, &rect) else { return nil }
        return rect
    }

    // MARK: Timing

    /// Polls every 20 ms; true as soon as `condition` holds, false after `milliseconds`.
    private static func wait(upTo milliseconds: Int, until condition: () -> Bool) async -> Bool {
        for _ in 0..<(milliseconds / 20) {
            if condition() { return true }
            await delay(milliseconds: 20)
        }
        return condition()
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
