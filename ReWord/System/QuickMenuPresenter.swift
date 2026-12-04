import AppKit
import ReWordKit

/// Pops up a menu of all actions at the text caret (or the mouse) and reports the pick.
///
/// `NSMenu.popUp` runs its own tracking loop, so the target app keeps keyboard focus visually; after
/// the menu closes we make sure ReWord is not left frontmost, because capture reads the frontmost
/// app's selection.
@MainActor
final class QuickMenuPresenter {
    private static let reactivationDelay: Duration = .milliseconds(150)

    func show(actions: [Action], onPick: @escaping (Action) -> Void) {
        let previous = NSWorkspace.shared.frontmostApplication
        let origin = Self.menuOrigin(for: previous)

        let picker = Picker()
        let menu = NSMenu()
        menu.autoenablesItems = false
        if actions.isEmpty {
            let item = NSMenuItem(title: String(localized: "Нет действий — добавьте в настройках"), action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }
        for (index, action) in actions.enumerated() {
            let key = index < 9 ? String(index + 1) : ""
            let item = NSMenuItem(title: action.name, action: #selector(Picker.pick(_:)), keyEquivalent: key)
            if !key.isEmpty { item.keyEquivalentModifierMask = [] }
            item.target = picker
            item.representedObject = action
            menu.addItem(item)
        }

        menu.popUp(positioning: nil, at: origin, in: nil) // blocks until the menu closes
        let picked = picker.picked

        Task { @MainActor in
            // Menu tracking can leave ReWord active; hand focus back before anything reads the selection.
            if NSApp.isActive, let previous, previous.processIdentifier != NSRunningApplication.current.processIdentifier {
                previous.activate()
                try? await Task.sleep(for: Self.reactivationDelay)
            }
            if let picked { onPick(picked) }
        }
    }

    private static func menuOrigin(for app: NSRunningApplication?) -> CGPoint {
        let screens = NSScreen.screens
        let bounds = app.flatMap { AXTextBridge.caretBounds(pid: $0.processIdentifier) }
        return CaretGeometry.menuOrigin(
            axBounds: bounds,
            primaryScreenMaxY: screens.first?.frame.maxY ?? 0,
            screenFrames: screens.map(\.frame),
            mouse: NSEvent.mouseLocation)
    }

    private final class Picker: NSObject {
        var picked: Action?
        @objc func pick(_ sender: NSMenuItem) { picked = sender.representedObject as? Action }
    }
}
