import ReWordKit
import SwiftUI

/// Providers on the left with their status, the selected one's settings on the right
/// (LM Studio has its own tab).
struct ProvidersSettingsView: View {
    let model: AppModel
    @State private var selected: ProviderKind? = .openAI

    private static let kinds = ProviderKind.allCases.filter { $0 != .lmStudio }

    var body: some View {
        SettingsListPane {
            List(selection: $selected) {
                ForEach(Self.kinds, id: \.self) { kind in
                    let ready = model.isConfigured(kind)
                    Label {
                        Text(kind.displayName).lineLimit(2)
                    } icon: {
                        Image(systemName: ready ? "checkmark.circle.fill" : "circle.dashed")
                            .foregroundStyle(ready ? Color.green : Color.secondary)
                    }
                    .tag(kind)
                    .listRowSeparator(.hidden)
                }
            }
        } detail: {
            Form {
                if let selected {
                    // A fresh view per provider: switching commits the previous one's edits (onDisappear).
                    ProviderDetail(model: model, kind: selected).id(selected)
                }
            }
            .formStyle(.grouped)
        }
    }
}

extension AppModel {
    /// Ready to use: the API key is stored, or (custom provider) an address is set. LM Studio always is.
    func isConfigured(_ kind: ProviderKind) -> Bool {
        kind == .custom ? settings.baseURLs[.custom] != nil : hasCredentials(kind)
    }

    /// Stores a typed provider address: empty or the provider's default means "default" (nil).
    /// Returns false (and stores nothing) for an address that isn't http(s) with a host.
    @discardableResult
    func commitBaseURL(_ text: String, for kind: ProviderKind) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var stored: URL?
        if !trimmed.isEmpty {
            guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https", url.host?.isEmpty == false else { return false }
            stored = url == kind.defaultBaseURL ? nil : url
        }
        if settings.baseURLs[kind] != stored {
            settings.baseURLs[kind] = stored
            saveSettings()
        }
        return true
    }

    /// Two-way binding to `settings.defaultModels[kind]`, where empty means "not chosen".
    func defaultModelBinding(for kind: ProviderKind) -> Binding<String> {
        Binding(
            get: { self.settings.defaultModels[kind] ?? "" },
            set: { self.settings.defaultModels[kind] = $0.isEmpty ? nil : $0 })
    }
}

/// Key, address, «Проверить» and default model of one cloud or custom provider.
private struct ProviderDetail: View {
    let model: AppModel
    let kind: ProviderKind
    @State private var key = ""
    @State private var loadedKey = ""
    /// The stored key has been read (or the read failed); until then the field is locked and nothing is written.
    @State private var keyLoaded = false
    @State private var urlText = ""
    @State private var urlInvalid = false
    @State private var status = ""
    @State private var checking = false
    @State private var keyError: String?
    @FocusState private var keyFocused: Bool
    @FocusState private var urlFocused: Bool

    var body: some View {
        Section {
            // The custom provider is defined by its address; its key is optional, so it comes second.
            if kind == .custom {
                addressRows
                keyRows
            } else {
                keyRows
                addressRows
            }
            HStack(alignment: .firstTextBaseline) {
                if checking { ProgressView().controlSize(.small) }
                Text(status)
                    .font(.callout)
                    .foregroundStyle(status.hasPrefix("✓") ? Color.green : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Проверить") { check() }.disabled(checking)
            }
        } header: {
            if kind == .custom { Text("OpenAI-совместимый провайдер") }
        }
        .task {
            // Off the main actor: the read may wait on a Keychain prompt. A failed read leaves the
            // field empty with loadedKey "", so commitKey never deletes the stored key.
            guard !keyLoaded else { return }
            do {
                key = try await model.readAPIKey(for: kind) ?? ""
            } catch {
                key = ""
                keyError = UserMessages.text(for: LLMError.keychainAccessDenied, provider: kind)
            }
            loadedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
            keyLoaded = true
        }
        .onAppear {
            urlText = model.settings.baseURL(for: kind)?.absoluteString ?? ""
            model.registerFlusher("provider-\(kind.rawValue)") { commitKey(); commitURL() }
        }
        .onDisappear {
            commitKey(); commitURL()
            model.unregisterFlusher("provider-\(kind.rawValue)")
        }
        Section {
            LabeledContent("Модель по умолчанию") {
                ModelChooser(kind: kind, selection: model.defaultModelBinding(for: kind),
                             emptyTitle: kind == .custom
                                ? String(localized: "Не выбрана") : String(localized: "Выберется при первом запуске"),
                             load: { try await model.listModels(for: $0) })
            }
        }
        if kind == .custom {
            Section { FreeRoutersNote() }
        }
    }

    @ViewBuilder private var keyRows: some View {
        LabeledContent(kind.needsAPIKey ? "API-ключ" : "API-ключ (необязательно)") {
            // Half the row at most: a long key shows as a short row of dots, not a full line.
            SecureField(kind.needsAPIKey ? "API-ключ" : "API-ключ (необязательно)", text: $key)
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 210)
                .disabled(!keyLoaded)
                .focused($keyFocused)
                .onSubmit(commitKey)
                .onChange(of: keyFocused) { _, f in if !f { commitKey() } }
        }
        if let keyError { Text(keyError).font(.caption).foregroundStyle(.red) }
    }

    @ViewBuilder private var addressRows: some View {
        // The real address (the default included), as on the LM Studio tab.
        TextField("Адрес", text: $urlText, prompt: Text(verbatim: "https://…/v1"))
            .focused($urlFocused)
            .onSubmit(commitURL)
            .onChange(of: urlFocused) { _, f in if !f { commitURL() } }
        if urlInvalid { Text("Неверный адрес").font(.caption).foregroundStyle(.red) }
    }

    private func commitKey() {
        // Only write when the user changed the field: a failed Keychain read shows an empty field
        // and must never turn into a delete.
        guard keyLoaded else { return }
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != loadedKey else { return }
        do {
            try model.secrets.setAPIKey(trimmed, for: kind)
            loadedKey = trimmed
            keyError = nil
            model.refreshKeyPresence()
        } catch {
            keyError = String(localized: "Не удалось сохранить ключ в Keychain")
        }
    }

    private func commitURL() {
        urlInvalid = !model.commitBaseURL(urlText, for: kind)
    }

    private func check() {
        commitKey(); commitURL()
        guard !urlInvalid else { return }
        checking = true
        status = ""
        Task {
            do {
                let checked = try await model.checkProvider(kind)
                status = String(localized: "✓ Доступно моделей: \(checked.models.count)")
                checking = false
                // The check is done; choosing a default happens after, without holding the button.
                await model.suggestDefaultModel(for: kind, from: checked.models, using: checked.provider)
            } catch {
                status = UserMessages.detailedText(for: error, provider: kind)
                checking = false
            }
        }
    }
}

/// Under the custom provider: routers that give free API keys.
private struct FreeRoutersNote: View {
    private static let routers = [
        ("OpenRouter", "https://openrouter.ai"),
        ("Token Harbor", "https://tokenharbor.ai"),
        ("OrcaRouter", "https://orcarouter.ai"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Бесплатные API-ключи можно получить здесь:")
                .foregroundStyle(.secondary)
            HStack(spacing: 16) {
                ForEach(Self.routers, id: \.0) { name, site in
                    Link(name, destination: URL(string: site)!)
                }
            }
        }
    }
}
