import os
import SwiftUI
import ReWordKit

@main
struct ReWordApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()

    init() {
        let preferred = Bundle.main.preferredLocalizations
        Logger(subsystem: "com.reword.app", category: "l10n").debug(
            "preferredLocalizations=\(preferred, privacy: .public) resolved=\(L10n.resolvedLanguage(preferred: preferred), privacy: .public)")
        if !AccessibilityPermission.isGranted { AccessibilityPermission.prompt() }
    }

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            StatusIcon(model: model)
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SettingsView(model: model)
        }
    }
}

extension Notification.Name {
    /// ReWord was opened again (Spotlight, Finder, Launchpad) while already running.
    static let reWordReopened = Notification.Name("com.reword.app.reopened")
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// The menu bar icon may be hidden (behind the notch, in a full menu bar); opening ReWord again
    /// is then the way to its settings. A first launch (login item, after quitting) stays silent.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        NotificationCenter.default.post(name: .reWordReopened, object: nil)
        return false
    }
}
