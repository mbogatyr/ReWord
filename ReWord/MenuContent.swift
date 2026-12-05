import SwiftUI
import ReWordKit

struct MenuContent: View {
    let model: AppModel
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        if case .loadingModel(_, let name) = model.runner.state {
            Text("Загружаю модель \(name)…")
            Divider()
        }
        if let error = model.lastError {
            Menu("⚠ \(truncated(error.message))") {
                Text(clipped(error.message, to: 250))
                Divider()
                Button("Скопировать текст ошибки") { copy(error.message) }
                Button("Скрыть") { model.dismissLastError() }
            }
            Divider()
        }
        if !model.accessibilityGranted {
            Button("⚠︎ Выдать доступ…") { AccessibilityPermission.openSettings() }
            Divider()
        }

        let _ = model.shortcutsRevision // re-render when a hotkey changes
        ForEach(model.actions) { action in
            Button(menuTitle(for: action)) { model.perform(action) }
        }
        Divider()

        if model.settings.historyLimit > 0 {
            Menu("История") {
                if model.history.entries.isEmpty {
                    Text("Пусто")
                } else {
                    ForEach(model.history.entries) { entry in
                        Menu(title(for: entry)) {
                            Button("Скопировать результат") { copy(entry.result) }
                            Button("Скопировать оригинал") { copy(entry.original) }
                        }
                    }
                    Divider()
                    Button("Очистить историю") { model.clearHistory() }
                }
            }
        }

        Menu("LM Studio") {
            Text(model.lmServerRunning ? "Сервер: работает" : "Сервер: остановлен")
            Button(model.lmServerRunning ? "Остановить сервер" : "Запустить сервер") { model.toggleServer() }
            Divider()
            // The downloaded list needs `lms`, which wakes LM Studio: fetched only on request.
            if model.lmDownloaded.isEmpty {
                Button("Обновить список моделей") { Task { await model.refreshLMStudio() } }
            } else {
                ForEach(model.lmDownloaded, id: \.modelKey) { m in
                    let loaded = model.lmLoaded.contains { $0.modelKey == m.modelKey }
                    Toggle(m.displayName, isOn: Binding(get: { loaded }, set: { _ in model.toggleModel(m) }))
                }
                Divider()
                Button("Обновить") { Task { await model.refreshLMStudio() } }
            }
        }
        Divider()

        Button("Настройки…") {
            NSApp.activate()
            openSettings()
        }
        Button("Выйти из ReWord") { NSApplication.shared.terminate(nil) }
    }

    private func menuTitle(for action: Action) -> String {
        guard let shortcut = HotkeyCenter.shortcutText(for: action.id) else { return action.name }
        return "\(action.name)   \(shortcut)"
    }

    private func truncated(_ message: String) -> String {
        clipped(message.split(whereSeparator: \.isNewline).joined(separator: " "), to: 50)
    }

    /// At most `limit` characters plus "…"; the copy button still copies the full text.
    private func clipped(_ text: String, to limit: Int) -> String {
        text.count > limit ? String(text.prefix(limit)) + "…" : text
    }

    private func title(for e: HistoryEntry) -> String {
        let time = e.date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
        let snippet = String(e.original.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(30))
        return "\(time) · \(e.actionName) · \(snippet)"
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
