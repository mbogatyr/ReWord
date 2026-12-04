import Foundation
import KeyboardShortcuts
import ReWordKit

/// Global hotkeys: one per action, the quick menu, and Escape-to-cancel.
///
/// All handlers fire on key-up so the user's modifiers are released before we send a synthetic ⌘C.
/// Escape is a Carbon hotkey (it swallows Esc system-wide while registered), so it is registered
/// only while a run is in progress — see `setCancelEnabled`.
@MainActor
final class HotkeyCenter {
    static func name(for id: UUID) -> KeyboardShortcuts.Name { .init("action-\(id.uuidString)") }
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

        // TEMP: removed in Task 10 — gives «Перефразировать» ⌃⌥1 until the Settings recorder exists.
        // A `default:` is written only when the user has no stored shortcut for that name.
        if let rephrase = actions.first(where: { $0.name == "Перефразировать" }) {
            _ = KeyboardShortcuts.Name(Self.name(for: rephrase.id).rawValue, default: .init(.one, modifiers: [.control, .option]))
        }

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
