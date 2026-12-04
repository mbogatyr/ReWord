import Foundation

/// Pure decisions behind the app's accessibility text bridge.
public enum BridgePolicy {
    public struct TextRange: Equatable, Sendable {
        public let location: Int
        public let length: Int
        public init(location: Int, length: Int) {
            self.location = location
            self.length = length
        }
    }

    /// Result of reading `AXSelectedText` from the focused element.
    public enum SelectedTextRead: Equatable, Sendable {
        /// The read succeeded (possibly with an empty string).
        case text(String)
        /// No focused element, the read failed, or the value wasn't a string.
        case unavailable
    }

    public enum CaptureDecision: Equatable, Sendable {
        case use(String)
        case noSelection
        /// Accessibility can't tell: try a synthetic ⌘C.
        case fallback
    }

    /// A successful AX read is authoritative. An empty string means "nothing selected" — a ⌘C
    /// fallback there would copy the whole line in editors like VS Code — unless the selected
    /// range contradicts it.
    public static func captureDecision(read: SelectedTextRead, selectedRangeLength: Int?) -> CaptureDecision {
        switch read {
        case .text(let text) where !text.isEmpty: .use(text)
        case .text: (selectedRangeLength ?? 0) > 0 ? .fallback : .noSelection
        case .unavailable: .fallback
        }
    }

    /// VS Code puts a `vscode-editor-data` JSON payload next to the text; with an empty selection
    /// ⌘C copies the whole line and marks it `isFromEmptySelection`.
    public static func isEmptySelectionCopy(vscodeEditorData: String?) -> Bool {
        guard let data = vscodeEditorData?.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return object["isFromEmptySelection"] as? Bool == true
    }

    /// Paste only into the same app, and — when the focused element was captured — the same
    /// element with the same selection.
    /// - Parameters:
    ///   - contextMatches: `nil` when no element was captured; otherwise whether the currently
    ///     focused element equals the captured one.
    ///   - capturedRange, currentRange: selected text ranges; compared only when both are readable.
    public static func isFocusUnchanged(capturedPID: pid_t, currentPID: pid_t?, contextMatches: Bool?,
                                        capturedRange: TextRange? = nil, currentRange: TextRange? = nil) -> Bool {
        guard currentPID == capturedPID, contextMatches ?? true else { return false }
        if let capturedRange, let currentRange { return capturedRange == currentRange }
        return true
    }

    /// After pasting, put the user's clipboard back only if nobody wrote to it since we did.
    public static func shouldRestoreClipboard(currentChangeCount: Int, ourChangeCount: Int) -> Bool {
        currentChangeCount == ourChangeCount
    }
}
