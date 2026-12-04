import Foundation
import ReWordKit

// TEMP: replaced in Task 9
@MainActor
final class StubBridge: TextBridging {
    func captureSelection() async -> CapturedSelection? { nil }
    func isFocusUnchanged(since: CapturedSelection) -> Bool { true }
    func replaceSelection(with text: String, in selection: CapturedSelection) async throws {}
    func copyToClipboard(_ text: String) {}
}

// TEMP: replaced in Task 9
@MainActor
final class StubConfirmer: LongTextConfirming {
    func confirmLongText(count: Int, returnFocusTo pid: pid_t) async -> Bool { true }
}
