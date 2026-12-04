import Testing
@testable import ReWordKit

@Test func focusUnchangedRequiresSameProcess() {
    #expect(!BridgePolicy.isFocusUnchanged(capturedPID: 10, currentPID: 11, contextMatches: true))
    #expect(!BridgePolicy.isFocusUnchanged(capturedPID: 10, currentPID: nil, contextMatches: nil))
}

@Test func focusUnchangedWithoutCapturedContextChecksProcessOnly() {
    #expect(BridgePolicy.isFocusUnchanged(capturedPID: 10, currentPID: 10, contextMatches: nil))
}

@Test func focusUnchangedWithContextRequiresSameElement() {
    #expect(BridgePolicy.isFocusUnchanged(capturedPID: 10, currentPID: 10, contextMatches: true))
    #expect(!BridgePolicy.isFocusUnchanged(capturedPID: 10, currentPID: 10, contextMatches: false))
}

@Test func clipboardRestoredOnlyWhenStillOurs() {
    #expect(BridgePolicy.shouldRestoreClipboard(currentChangeCount: 42, ourChangeCount: 42))
    #expect(!BridgePolicy.shouldRestoreClipboard(currentChangeCount: 43, ourChangeCount: 42))
}

// MARK: Capture decision

@Test func captureUsesNonEmptyAXText() {
    #expect(BridgePolicy.captureDecision(read: .text("привет"), selectedRangeLength: 6) == .use("привет"))
    #expect(BridgePolicy.captureDecision(read: .text("привет"), selectedRangeLength: nil) == .use("привет"))
}

@Test func captureTreatsSuccessfulEmptyAXReadAsNoSelection() {
    #expect(BridgePolicy.captureDecision(read: .text(""), selectedRangeLength: 0) == .noSelection)
    #expect(BridgePolicy.captureDecision(read: .text(""), selectedRangeLength: nil) == .noSelection)
}

@Test func captureFallsBackWhenEmptyAXTextContradictsSelectedRange() {
    #expect(BridgePolicy.captureDecision(read: .text(""), selectedRangeLength: 12) == .fallback)
}

@Test func captureFallsBackWhenAXUnavailable() {
    #expect(BridgePolicy.captureDecision(read: .unavailable, selectedRangeLength: nil) == .fallback)
    #expect(BridgePolicy.captureDecision(read: .unavailable, selectedRangeLength: 0) == .fallback)
}

@Test func vscodeEmptySelectionCopyIsDetected() {
    let empty = #"{"version":1,"isFromEmptySelection":true,"multicursorText":null,"mode":"swift"}"#
    let real = #"{"version":1,"isFromEmptySelection":false,"multicursorText":null,"mode":"swift"}"#
    #expect(BridgePolicy.isEmptySelectionCopy(vscodeEditorData: empty))
    #expect(!BridgePolicy.isEmptySelectionCopy(vscodeEditorData: real))
    #expect(!BridgePolicy.isEmptySelectionCopy(vscodeEditorData: nil))
    #expect(!BridgePolicy.isEmptySelectionCopy(vscodeEditorData: "not json"))
}

// MARK: Selection range in focus check

@Test func focusChangedWhenSelectedRangeDiffers() {
    let a = BridgePolicy.TextRange(location: 4, length: 10)
    let b = BridgePolicy.TextRange(location: 0, length: 3)
    #expect(!BridgePolicy.isFocusUnchanged(capturedPID: 10, currentPID: 10, contextMatches: true, capturedRange: a, currentRange: b))
    #expect(BridgePolicy.isFocusUnchanged(capturedPID: 10, currentPID: 10, contextMatches: true, capturedRange: a, currentRange: a))
}

@Test func focusRangeIgnoredWhenEitherSideUnreadable() {
    let a = BridgePolicy.TextRange(location: 4, length: 10)
    #expect(BridgePolicy.isFocusUnchanged(capturedPID: 10, currentPID: 10, contextMatches: true, capturedRange: a, currentRange: nil))
    #expect(BridgePolicy.isFocusUnchanged(capturedPID: 10, currentPID: 10, contextMatches: true, capturedRange: nil, currentRange: a))
    #expect(!BridgePolicy.isFocusUnchanged(capturedPID: 10, currentPID: 11, contextMatches: true, capturedRange: a, currentRange: a))
}
