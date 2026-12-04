import os
import SwiftUI
import ReWordKit

@main
struct ReWordApp: App {
    @State private var model = AppModel()

    init() {
        let preferred = Bundle.main.preferredLocalizations
        // Notice level so it is persisted and visible in `log show`.
        Logger(subsystem: "com.reword.app", category: "l10n").notice(
            "preferredLocalizations=\(preferred, privacy: .public) resolved=\(L10n.resolvedLanguage(preferred: preferred), privacy: .public)")
        if !AccessibilityPermission.isGranted { AccessibilityPermission.prompt() }
    }

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            Image(systemName: icon)
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SettingsView(model: model)
        }
    }

    private var icon: String {
        switch model.runner.state {
        case .idle: "wand.and.sparkles"
        case .working: "ellipsis.circle"
        case .loadingModel: "arrow.down.circle"
        }
    }
}
