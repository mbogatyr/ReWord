import SwiftUI
import ReWordKit

@main
struct ReWordApp: App {
    @State private var model = AppModel()

    init() {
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
            Text("Настройки появятся в следующей версии")
                .padding(40)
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
