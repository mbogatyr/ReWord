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
