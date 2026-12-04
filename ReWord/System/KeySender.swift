import CoreGraphics

/// Posts synthetic key presses to the frontmost app.
enum KeySender {
    static let keyC: CGKeyCode = 8
    static let keyV: CGKeyCode = 9

    /// Flags are set explicitly so modifiers the user still holds (from the hotkey) don't leak in.
    static func press(_ keyCode: CGKeyCode, flags: CGEventFlags) {
        let source = CGEventSource(stateID: .combinedSessionState)
        for isDown in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: isDown) else { continue }
            event.flags = flags
            event.post(tap: .cghidEventTap)
        }
    }
}
