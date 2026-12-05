import os
import SwiftUI
import ReWordKit

@main
struct ReWordApp: App {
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
