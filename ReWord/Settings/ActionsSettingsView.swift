import KeyboardShortcuts
import ReWordKit
import SwiftUI

struct ActionsSettingsView: View {
    let model: AppModel
    @State private var selection: Item?
    @State private var confirmDelete = false

    /// A row of the list: the shared system prompt, or one action.
    enum Item: Hashable { case systemPrompt, action(UUID) }

    private var selectedID: UUID? {
        if case .action(let id) = selection { id } else { nil }
    }
    private var selectedAction: Action? { model.actions.first { $0.id == selectedID } }

    var body: some View {
        SettingsListPane {
            List(selection: $selection) {
                let _ = model.shortcutsRevision // re-render when a hotkey changes
                // Group captions as plain rows: an inset list's section headers stick to the top as a bar.
                groupCaption("Для всех действий")
                Label("Системный промпт", systemImage: "text.alignleft")
                    .tag(Item.systemPrompt)
                    .listRowSeparator(.hidden)
                groupCaption("Действия")
                    .padding(.top, 6)
                ForEach(model.actions) { action in
                    HStack {
                        Text(action.name.isEmpty ? String(localized: "Без названия") : action.name)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if let shortcut = HotkeyCenter.shortcutText(for: action.id) {
                            Text(verbatim: shortcut).foregroundStyle(.secondary)
                        }
                    }
                    .tag(Item.action(action.id))
                    .listRowSeparator(.hidden)
                }
            }
            .onDeleteCommand { if selectedID != nil { confirmDelete = true } }
        } footer: {
            AddRemoveBar(canRemove: selectedID != nil, remove: { confirmDelete = true }) {
                Menu {
                    Button("Пустое действие") { add(Action(name: String(localized: "Новое действие"), instruction: "", provider: .lmStudio, model: "")) }
                    Menu("Из шаблона") {
                        ForEach(ActionTemplates.all, id: \.name) { template in
                            Button(template.name) { add(template) }
                        }
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .help("Добавить действие")
            }
        } detail: {
            if selection == .systemPrompt {
                SystemPromptEditor(model: model)
            } else if let id = selectedID, model.actions.contains(where: { $0.id == id }) {
                ActionEditor(model: model, action: Binding(
                    get: { model.actions.first { $0.id == id } ?? Action(id: id, name: "", instruction: "", provider: .lmStudio, model: "") },
                    set: { new in
                        if let i = model.actions.firstIndex(where: { $0.id == id }) { model.actions[i] = new }
                    }))
                    .id(id)
            } else {
                Text("Выберите действие").foregroundStyle(.secondary)
            }
        }
        .onAppear { if selection == nil { selection = model.actions.first.map { .action($0.id) } ?? .systemPrompt } }
        .onChange(of: model.actions) { _, _ in model.scheduleActionsSave() }
        .onDisappear { model.flushPendingEdits() }
        .confirmationDialog("Удалить действие «\(selectedAction?.name ?? "")»?",
                            isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) { deleteSelected() }
            Button("Отмена", role: .cancel) {}
        }
    }

    private func groupCaption(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .selectionDisabled()
            .listRowSeparator(.hidden)
    }

    private func add(_ template: Action) {
        let fresh = Action(name: template.name, instruction: template.instruction, provider: template.provider,
                           model: template.model, temperature: template.temperature)
        model.addAction(fresh)
        selection = .action(fresh.id)
    }

    private func deleteSelected() {
        guard let id = selectedID else { return }
        let next = model.actions.firstIndex { $0.id == id }.flatMap { i in
            model.actions.indices.contains(i + 1) ? model.actions[i + 1].id : (i > 0 ? model.actions[i - 1].id : nil)
        }
        model.deleteAction(id: id)
        selection = next.map { .action($0) } ?? .systemPrompt
    }
}

/// The shared rules sent before every action's instruction (`AppSettings.systemPrompt`).
private struct SystemPromptEditor: View {
    @Bindable var model: AppModel

    private var isCustom: Bool { model.settings.systemPrompt != nil }

    var body: some View {
        Form {
            Section {
                TextEditor(text: Binding(
                    get: { model.settings.systemPrompt ?? PromptBuilder.defaultSystem },
                    set: { text in
                        // Blank or unchanged text means the built-in prompt.
                        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        model.settings.systemPrompt = trimmed.isEmpty || trimmed == PromptBuilder.defaultSystem ? nil : text
                    }))
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 220)
            } header: {
                Text("Системный промпт")
            } footer: {
                Text("Добавляется перед инструкцией каждого действия; инструкция подставляется автоматически.")
                    .foregroundStyle(.secondary)
            }
            HStack {
                if isCustom { Text("Изменён").foregroundStyle(.secondary) }
                Spacer()
                Button("Вернуть по умолчанию") { model.settings.systemPrompt = nil }
                    .disabled(!isCustom)
            }
        }
        .formStyle(.grouped)
        .onChange(of: model.settings.systemPrompt) { _, _ in model.scheduleSettingsSave() }
    }
}

private struct ActionEditor: View {
    let model: AppModel
    @Binding var action: Action
    var body: some View {
        Form {
            TextField("Название", text: $action.name)
            KeyboardShortcuts.Recorder("Клавиша", name: HotkeyCenter.name(for: action.id))
            Picker("Провайдер", selection: $action.provider) {
                // Every provider is listed; one that isn't set up (no API key, or no address for the
                // custom provider) can't be picked until it is.
                ForEach(ProviderKind.allCases, id: \.self) { kind in
                    if model.isConfigured(kind) {
                        Text(kind.displayName).tag(kind)
                    } else if kind == .custom {
                        Text("\(kind.displayName) — не задан адрес").tag(kind).disabled(true)
                    } else {
                        Text("\(kind.displayName) — нет API-ключа").tag(kind).disabled(true)
                    }
                }
            }
            LabeledContent("Модель") {
                ModelChooser(kind: action.provider, selection: $action.model, emptyTitle: defaultPrompt,
                             load: { try await model.listModels(for: $0) })
            }
            Toggle("Своя температура", isOn: Binding(
                get: { action.temperature != nil },
                set: { action.temperature = $0 ? (action.temperature ?? 0.7) : nil }))
            if let t = action.temperature {
                HStack {
                    Slider(value: Binding(get: { t }, set: { action.temperature = $0 }), in: 0...1.5)
                    Text(String(format: "%.2f", t)).monospacedDigit().frame(width: 40)
                }
            }
            Section("Инструкция") {
                TextEditor(text: $action.instruction)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 110)
            }
        }
        .formStyle(.grouped)
        .onChange(of: action.provider) { _, _ in action.model = "" }
    }

    private var defaultPrompt: String {
        if let name = model.settings.defaultModels[action.provider], !name.isEmpty {
            return String(localized: "По умолчанию — \(name)")
        }
        // LM Studio and custom servers have no auto-pick: an empty default stays empty.
        if action.provider == .lmStudio || action.provider == .custom {
            return String(localized: "По умолчанию — не выбрана")
        }
        return String(localized: "По умолчанию — выберется при первом запуске")
    }
}
