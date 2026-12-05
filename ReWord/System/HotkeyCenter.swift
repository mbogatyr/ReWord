import Foundation
import KeyboardShortcuts
import SwiftUI
import ReWordKit

/// Global hotkeys: one per action, the quick menu, and Escape-to-cancel.
///
/// All handlers fire on key-up so the user's modifiers are released before we send a synthetic ⌘C.
/// Escape is a Carbon hotkey (it swallows Esc system-wide while registered), so it is registered
/// only while a run is in progress — see `setCancelEnabled`.
@MainActor
final class HotkeyCenter {
    static func name(for id: UUID) -> KeyboardShortcuts.Name { .init("action-\(id.uuidString)") }

    /// Display form of an action's hotkey, e.g. "⌃⌥1"; nil when none is set.
    static func shortcutText(for id: UUID) -> String? {
        KeyboardShortcuts.getShortcut(for: name(for: id))?.description
    }
    /// The action's hotkey as a menu key equivalent, so the menu shows it right-aligned like any
    /// macOS menu. While a menu is open KeyboardShortcuts consumes the key itself, so the action
    /// never runs twice. nil when none is set or the key has no SwiftUI equivalent (then the
    /// shortcut goes into the title instead, see `MenuContent`).
    static func keyboardShortcut(for id: UUID) -> SwiftUI.KeyboardShortcut? {
        guard let shortcut = KeyboardShortcuts.getShortcut(for: name(for: id)) else { return nil }
        let keyText = String(shortcut.description.drop { "⌃⌥⇧⌘".contains($0) })
        let key: KeyEquivalent
        switch keyText {
        case "Space": key = .space
        case "↩": key = .return
        case "⇥": key = .tab
        case "⌫": key = .delete
        case "↑": key = .upArrow
        case "↓": key = .downArrow
        case "←": key = .leftArrow
        case "→": key = .rightArrow
        default:
            guard keyText.count == 1, let character = keyText.lowercased().first else { return nil }
            key = KeyEquivalent(character)
        }
        var modifiers: SwiftUI.EventModifiers = []
        if shortcut.modifiers.contains(.control) { modifiers.insert(.control) }
        if shortcut.modifiers.contains(.option) { modifiers.insert(.option) }
        if shortcut.modifiers.contains(.shift) { modifiers.insert(.shift) }
        if shortcut.modifiers.contains(.command) { modifiers.insert(.command) }
        return SwiftUI.KeyboardShortcut(key, modifiers: modifiers)
    }

    static let quickMenu = KeyboardShortcuts.Name("quickMenu", default: .init(.r, modifiers: [.control, .option]))
    static let cancel = KeyboardShortcuts.Name("cancel")

    private static let escape = KeyboardShortcuts.Shortcut(.escape)
    private var cancelEnabled = false

    init() {
        // Set programmatically: the recorder UI rejects bare keys, but setShortcut accepts them.
        if KeyboardShortcuts.getShortcut(for: Self.cancel) != Self.escape {
            KeyboardShortcuts.setShortcut(Self.escape, for: Self.cancel) // registers it…
        }
        KeyboardShortcuts.disable(Self.cancel) // …so release Esc right away
    }

    /// Re-registers every handler. Call on launch and whenever actions are added or removed.
    func sync(actions: [Action],
              onAction: @escaping (Action) -> Void,
              onQuickMenu: @escaping () -> Void,
              onCancel: @escaping () -> Void) {
        KeyboardShortcuts.removeAllHandlers()

        for action in actions {
            KeyboardShortcuts.onKeyUp(for: Self.name(for: action.id)) { onAction(action) }
        }
        KeyboardShortcuts.onKeyUp(for: Self.quickMenu, action: onQuickMenu)
        KeyboardShortcuts.onKeyUp(for: Self.cancel, action: onCancel) // registering a handler re-registers Esc
        if !cancelEnabled { KeyboardShortcuts.disable(Self.cancel) }
    }

    func setCancelEnabled(_ on: Bool) {
        guard on != cancelEnabled else { return }
        cancelEnabled = on
        if on { KeyboardShortcuts.enable(Self.cancel) } else { KeyboardShortcuts.disable(Self.cancel) }
    }

    /// Drops the stored shortcut of a deleted action.
    func forget(actionID: UUID) {
        KeyboardShortcuts.setShortcut(nil, for: Self.name(for: actionID))
    }
}
