import Foundation

/// Pure decisions behind the app's accessibility text bridge.
public enum BridgePolicy {
    /// Paste only into the same app, and — when the focused element was captured — the same element.
    /// - Parameter contextMatches: `nil` when no element was captured; otherwise whether the
    ///   currently focused element equals the captured one.
    public static func isFocusUnchanged(capturedPID: pid_t, currentPID: pid_t?, contextMatches: Bool?) -> Bool {
        guard currentPID == capturedPID else { return false }
        return contextMatches ?? true
    }

    /// After pasting, put the user's clipboard back only if nobody wrote to it since we did.
    public static func shouldRestoreClipboard(currentChangeCount: Int, ourChangeCount: Int) -> Bool {
        currentChangeCount == ourChangeCount
    }
}
