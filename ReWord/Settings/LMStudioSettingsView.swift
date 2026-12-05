import ReWordKit
import SwiftUI

/// Order follows setup: where `lms` is, where the server listens, whether it runs; then the model.
struct LMStudioSettingsView: View {
    @Bindable var model: AppModel

    @State private var urlText = ""
    @State private var urlInvalid = false
    @State private var checking = false
    /// Result of the last «Проверить»: the model count, or the error text.
    @State private var checkResult: Result<Int, CheckFailure>?
    @FocusState private var urlFocused: Bool

    struct CheckFailure: Error { let message: String }

    /// Offered idle times (0 = never, listed last); a stored value outside the list is shown too.
    private static let idleChoices = [5, 10, 15, 30, 60, 120, 240, 0]

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Локальные модели — бесплатно и без интернета").font(.headline)
                    Text("ReWord может работать с моделями прямо на вашем Mac: без платных API-ключей, и текст никуда не отправляется. Для этого установите LM Studio и скачайте в ней модель, например Gemma 4 E4B. Затем выберите её ниже как модель по умолчанию. Автоматический запуск сервера LM Studio и загрузку нужной модели ReWord берёт на себя.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Link("Скачать LM Studio → lmstudio.ai", destination: URL(string: "https://lmstudio.ai")!)
                }
                .padding(.vertical, 2)
            }
            Section {
                LabeledContent {
                    TextField("Путь к lms", text: $model.settings.lmsPath)
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                } label: {
                    HStack(spacing: 4) {
                        Text("Путь к lms")
                        InfoButton(text: String(localized: "lms — консольная утилита LM Studio. Через неё ReWord запускает сервер, загружает и выгружает модели. LM Studio ставит её в ~/.lmstudio/bin/lms при первом запуске; если файл лежит в другом месте, укажите здесь полный путь к нему."))
                    }
                }
                LabeledContent {
                    TextField("Адрес", text: $urlText)
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .focused($urlFocused)
                        .onSubmit(commitURL)
                        .onChange(of: urlFocused) { _, f in if !f { commitURL() } }
                } label: {
                    HStack(spacing: 4) {
                        Text("Адрес")
                        InfoButton(text: String(localized: "Адрес сервера LM Studio, которому ReWord отправляет тексты. По умолчанию это http://localhost:1234/v1 — сервер на этом Mac. Порт виден в LM Studio на вкладке Developer. Меняйте адрес, если сервер работает на другом порту или на другом компьютере; в конце должно быть /v1."))
                    }
                }
                if urlInvalid { Text("Неверный адрес").font(.caption).foregroundStyle(.red) }
                serverRow
                if case .failure(let failure) = checkResult {
                    Text(failure.message).font(.caption).foregroundStyle(.red)
                }
            }
            Section {
                LabeledContent("Модель по умолчанию") {
                    ModelChooser(kind: .lmStudio, selection: model.defaultModelBinding(for: .lmStudio),
                                 emptyTitle: String(localized: "Не выбрана"),
                                 load: { try await model.listModels(for: $0) })
                }
                Picker("Выгружать модель при простое", selection: $model.settings.lmIdleMinutes) {
                    ForEach(idleOptions, id: \.self) { Text(idleLabel($0)).tag($0) }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            // The address shows its real value (the default included), like the lms path above it.
            urlText = model.settings.baseURL(for: .lmStudio)?.absoluteString ?? ""
            model.registerFlusher("lmstudio-url") { commitURL() }
        }
        .onChange(of: model.settings.lmIdleMinutes) { _, _ in model.scheduleSettingsSave() }
        .onChange(of: model.settings.lmsPath) { _, _ in model.scheduleSettingsSave() }
        .onDisappear {
            commitURL()
            model.unregisterFlusher("lmstudio-url")
            model.flushPendingEdits()
        }
        .task { await model.refreshLMStudio() }
    }

    /// A small ⓘ next to a label; a click shows what the field expects.
    private struct InfoButton: View {
        let text: String
        @State private var shown = false

        var body: some View {
            Button { shown.toggle() } label: {
                Image(systemName: "info.circle").foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help(String(localized: "Подробнее"))
            .accessibilityLabel(String(localized: "Подробнее"))
            .popover(isPresented: $shown, arrowEdge: .bottom) {
                Text(text)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 300, alignment: .leading)
                    .padding(12)
            }
        }
    }

    private var serverRow: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(model.lmServerRunning ? Color.green : Color.red)
                .frame(width: 8, height: 8)
            Text(model.lmServerRunning ? "Сервер: работает" : "Сервер: остановлен")
            if checking {
                ProgressView().controlSize(.small)
            } else if case .success(let count) = checkResult {
                Text("✓ Доступно моделей: \(count)").font(.callout).foregroundStyle(.green)
            }
            Spacer()
            Button("Проверить", action: check).disabled(checking)
            Button(model.lmServerRunning ? "Остановить сервер" : "Запустить сервер") {
                checkResult = nil
                model.toggleServer()
            }
        }
    }

    private var idleOptions: [Int] {
        let current = model.settings.lmIdleMinutes
        guard !Self.idleChoices.contains(current) else { return Self.idleChoices }
        return (Self.idleChoices.filter { $0 > 0 } + [current]).sorted() + [0]
    }

    private func idleLabel(_ minutes: Int) -> String {
        if minutes == 0 { return String(localized: "Никогда") }
        return minutes >= 60 && minutes % 60 == 0
            ? String(localized: "через \(minutes / 60) ч")
            : String(localized: "через \(minutes) мин")
    }

    private func commitURL() {
        urlInvalid = !model.commitBaseURL(urlText, for: .lmStudio)
    }

    private func check() {
        commitURL()
        guard !urlInvalid else { return }
        checking = true
        checkResult = nil
        Task {
            do {
                checkResult = .success(try await model.checkProvider(.lmStudio).models.count)
            } catch {
                checkResult = .failure(CheckFailure(message: UserMessages.detailedText(for: error, provider: .lmStudio)))
            }
            await model.refreshLMStudio()
            checking = false
        }
    }
}
