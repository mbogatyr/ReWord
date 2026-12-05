import AppKit
import Foundation
import Observation
import os
import ReWordKit

@MainActor @Observable
final class AppModel {
    var actions: [Action]
    var settings: AppSettings
    var history: HistoryLog
    var lmServerRunning = false
    var lmDownloaded: [LMModel] = []
    var lmLoaded: [LMLoadedModel] = []
    var accessibilityGranted = AccessibilityPermission.isGranted
    /// Bumped whenever a stored hotkey changes, so the menu re-reads shortcut labels.
    var shortcutsRevision = 0
    /// The most recent failed run (or blocked start); cleared by the next success or by the user.
    private(set) var lastError: LastError?
    /// Incremented on every failure so the menu-bar icon can flash.
    private(set) var errorFlashToken = 0

    struct LastError: Equatable {
        var message: String
        var date: Date
    }

    @ObservationIgnored let runner: ActionRunner
    @ObservationIgnored let lmStudio: LMStudioManager
    @ObservationIgnored let secrets: SecretStore
    @ObservationIgnored let notifier: UserNotifier
    @ObservationIgnored let sounds = SoundPlayer()
    @ObservationIgnored let hotkeys = HotkeyCenter()
    @ObservationIgnored private let quickMenu = QuickMenuPresenter()

    @ObservationIgnored private let actionsStore: JSONFileStore<[Action]>
    @ObservationIgnored private let settingsStore: JSONFileStore<AppSettings>
    @ObservationIgnored private let historyStore: JSONFileStore<HistoryLog>
    @ObservationIgnored private var saveErrorNotified = false
    @ObservationIgnored private let log = Logger(subsystem: "com.reword.app", category: "persistence")
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var actionsSaveTask: Task<Void, Never>?
    @ObservationIgnored private var settingsSaveTask: Task<Void, Never>?
    @ObservationIgnored private var flushers: [String: @MainActor () -> Void] = [:]

    init() {
        let dir = AppPaths.supportDirectory
        actionsStore = JSONFileStore(url: dir.appendingPathComponent("actions.json"))
        settingsStore = JSONFileStore(url: dir.appendingPathComponent("settings.json"))
        historyStore = JSONFileStore(url: dir.appendingPathComponent("history.json"))

        // A file that exists but can't be read is moved aside (never overwritten) and defaults are used.
        let log = self.log
        var damaged: [String] = []
        func load<V>(_ store: JSONFileStore<V>) -> V? {
            switch store.loadOrQuarantine() {
            case .loaded(let value): return value
            case .missing: return nil
            case .quarantined(let copy):
                log.error("unreadable \(store.url.lastPathComponent, privacy: .public) moved to \(copy.lastPathComponent, privacy: .public)")
                damaged.append(copy.lastPathComponent)
                return nil
            case .failed(let error):
                log.error("unreadable \(store.url.lastPathComponent, privacy: .public), not moved: \(error.localizedDescription, privacy: .public)")
                damaged.append(store.url.lastPathComponent)
                return nil
            }
        }
        let loadedSettings = load(settingsStore) ?? AppSettings()
        settings = loadedSettings
        var loadedHistory = load(historyStore) ?? HistoryLog()
        let storedCount = loadedHistory.entries.count
        loadedHistory.trim(to: loadedSettings.historyLimit)
        let needsHistorySave = loadedHistory.entries.count != storedCount
        history = loadedHistory
        var needsSeedSave = false
        if let saved = load(actionsStore) {
            actions = saved
        } else {
            actions = ActionTemplates.all
            // Seed only when the file is gone (missing or moved aside), never over one we couldn't move.
            needsSeedSave = !FileManager.default.fileExists(atPath: actionsStore.url.path)
        }

        let secrets = KeychainSecretStore()
        self.secrets = secrets
        let http = URLSessionHTTPClient()
        let notifier = UserNotifier()
        self.notifier = notifier

        let lm = LMStudioManager(
            lmsPath: loadedSettings.lmsPath,
            baseURL: loadedSettings.baseURL(for: .lmStudio) ?? ProviderKind.lmStudio.defaultBaseURL!,
            idleMinutes: loadedSettings.lmIdleMinutes,
            runner: ProcessCommandRunner(),
            http: http)
        lmStudio = lm

        // The closures below capture `self` weakly through a box assigned after init.
        let box = ModelBox()
        runner = ActionRunner(
            bridge: AXTextBridge(),
            notifier: notifier,
            confirmer: LongTextConfirmer(),
            localModels: lm,
            makeProvider: { kind in
                // The Keychain read may wait on a system prompt: keep it off the main actor.
                let current = box.model?.settings ?? AppSettings()
                return try await ProviderFactory(settings: current, secrets: secrets, http: http).makeInBackground(kind)
            },
            settings: { box.model?.settings ?? AppSettings() },
            record: { entry in box.model?.record(entry) },
            rememberDefaultModel: { kind, model, replacing in
                // Never overwrite a default the user set while the run was in flight.
                guard let appModel = box.model,
                      appModel.settings.setDefaultModel(model, for: kind, replacing: replacing) else { return }
                appModel.saveSettings()
            })
        box.model = self

        runner.onStateChange = { [weak self] state in
            self?.hotkeys.setCancelEnabled(state != .idle)
            if state == .idle { Task { await self?.refreshLMStudioPassively() } }
        }
        runner.onEvent = { [weak self] event in
            guard let self else { return }
            switch event {
            case .failed(let message): self.reportFailure(message)
            case .succeeded:
                self.lastError = nil
                if self.settings.soundsEnabled { self.sounds.play(for: event) }
            case .started:
                if self.settings.soundsEnabled { self.sounds.play(for: event) }
            }
        }

        // Floating aliases (gemini-flash-latest) give way to a concrete model chosen on the next run.
        let aliasFree = ActionMigration.dropAliasDefaults(settings.defaultModels)
        if aliasFree.changed {
            settings.defaultModels = aliasFree.models
            saveSettings()
        }

        let migrated = ActionMigration.resetForeignModels(actions)
        if migrated.changed {
            actions = migrated.actions
            needsSeedSave = true
        }
        if needsSeedSave { saveActions() }
        if needsHistorySave { persist { try historyStore.save(history) } }
        if !damaged.isEmpty {
            let message = UserMessages.corruptFile(damaged.joined(separator: ", "))
            notifier.notify(message)
            reportFailure(message)
        }
        syncHotkeys()
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refreshAccessibility() }
        }
        for name in [NSApplication.willTerminateNotification, NSWindow.willCloseNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.flushPendingEdits() } // synchronous: must finish before exit
            }
        }
        // KeyboardShortcuts' (internal) change notification; posted by the Settings recorders.
        NotificationCenter.default.addObserver(forName: Notification.Name("KeyboardShortcuts_shortcutByNameDidChange"),
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.shortcutsRevision += 1 }
        }
        Task { await refreshLMStudioPassively() }
        startPolling()
    }

    // MARK: Pending edits

    /// Views register work that commits in-progress edits (text fields); run on window close and quit.
    func registerFlusher(_ key: String, _ work: @escaping @MainActor () -> Void) { flushers[key] = work }
    func unregisterFlusher(_ key: String) { flushers[key] = nil }

    func scheduleActionsSave() {
        actionsSaveTask?.cancel()
        actionsSaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let self else { return }
            self.actionsSaveTask = nil
            self.saveActions()
        }
    }

    func scheduleSettingsSave() {
        settingsSaveTask?.cancel()
        settingsSaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let self else { return }
            self.settingsSaveTask = nil
            self.saveSettings()
        }
    }

    func flushPendingEdits() {
        flushers.values.forEach { $0() }
        if actionsSaveTask != nil { actionsSaveTask?.cancel(); actionsSaveTask = nil; saveActions() }
        if settingsSaveTask != nil { settingsSaveTask?.cancel(); settingsSaveTask = nil; saveSettings() }
    }

    /// Logs a persistence failure and tells the user (notification + error menu item) once per session.
    private func persist(_ op: () throws -> Void) {
        do { try op() } catch {
            log.error("save failed: \(error.localizedDescription, privacy: .public)")
            if !saveErrorNotified {
                saveErrorNotified = true
                let message = String(localized: "Не удалось сохранить настройки ReWord: \(error.localizedDescription)")
                notifier.notify(message)
                reportFailure(message)
            }
        }
    }

    func refreshAccessibility() { accessibilityGranted = AccessibilityPermission.isGranted }

    // MARK: Running

    /// Entry point for hotkeys and menu items: checks Accessibility at the moment the action fires.
    func perform(_ action: Action) {
        refreshAccessibility()
        guard accessibilityGranted else {
            notifier.notify(UserMessages.accessibilityMissing)
            reportFailure(UserMessages.accessibilityMissing)
            return
        }
        runner.trigger(action)
    }

    /// Records a failure for the menu item, plays the error tone and bumps the icon flash token.
    /// (The notification is posted by the caller: the runner already does it for run failures.)
    private func reportFailure(_ message: String) {
        lastError = LastError(message: message, date: Date())
        errorFlashToken += 1
        if settings.soundsEnabled { sounds.play(.failure) }
    }

    func dismissLastError() { lastError = nil }

    /// Quick-menu hotkey: same Accessibility guard as actions; no menu while a run is in progress.
    func showQuickMenu() {
        guard runner.state == .idle else { return }
        refreshAccessibility()
        guard accessibilityGranted else {
            notifier.notify(UserMessages.accessibilityMissing)
            reportFailure(UserMessages.accessibilityMissing)
            return
        }
        quickMenu.show(actions: actions) { [weak self] action in
            guard let self, let current = self.actions.first(where: { $0.id == action.id }) else { return }
            self.perform(current)
        }
    }

    private func syncHotkeys() {
        hotkeys.sync(
            actions: actions,
            onAction: { [weak self] action in
                // Run the current version of the action (it may have been edited since sync).
                guard let self, let current = self.actions.first(where: { $0.id == action.id }) else { return }
                self.perform(current)
            },
            onQuickMenu: { [weak self] in self?.showQuickMenu() },
            onCancel: { [weak self] in self?.runner.cancel() })
    }

    // MARK: Actions

    func saveActions() { persist { try actionsStore.save(actions) } }

    func saveSettings() {
        persist { try settingsStore.save(settings) }
        let s = settings
        let lm = lmStudio
        let url = s.baseURL(for: .lmStudio) ?? ProviderKind.lmStudio.defaultBaseURL!
        Task { await lm.update(lmsPath: s.lmsPath, idleMinutes: s.lmIdleMinutes, baseURL: url) }
    }

    func addAction(_ a: Action) {
        actions.append(a)
        saveActions()
        syncHotkeys()
    }

    func deleteAction(id: UUID) {
        actions.removeAll { $0.id == id }
        saveActions()
        hotkeys.forget(actionID: id)
        syncHotkeys()
    }

    func duplicateAction(id: UUID) {
        guard let i = actions.firstIndex(where: { $0.id == id }) else { return }
        var copy = actions[i]
        copy.id = UUID()
        copy.name = String(localized: "\(copy.name) (копия)")
        actions.insert(copy, at: i + 1)
        saveActions()
        syncHotkeys()
    }

    // MARK: Providers (Settings)

    /// Model ids offered by a provider with the *current* settings and keychain key.
    /// For LM Studio: the downloaded models (`lms ls`), since a stopped server lists nothing.
    func listModels(for kind: ProviderKind) async throws -> [String] {
        if kind == .lmStudio {
            let downloaded = try await lmStudio.downloadedModels()
            lmDownloaded = downloaded
            return downloaded.map(\.modelKey)
        }
        return try await makeProvider(kind).listModels().map(\.id)
    }

    /// After a successful «Проверить»: fills an empty default model from the list it fetched
    /// (no second request).
    func suggestDefaultModel(for kind: ProviderKind, from models: [ModelInfo]) {
        guard let pick = DefaultModelPicker.pick(for: kind, models: models),
              settings.fillDefaultModelIfEmpty(pick, for: kind) else { return }
        saveSettings()
    }

    /// «Проверить»: the models the endpoint lists over HTTP. Never runs `lms`.
    func checkProvider(_ kind: ProviderKind) async throws -> [ModelInfo] {
        do {
            return try await makeProvider(kind).listModels()
        } catch LLMError.network where kind == .lmStudio {
            throw LMStudioError.serverNotRunning
        }
    }

    private func makeProvider(_ kind: ProviderKind) async throws -> any LLMProvider {
        try await ProviderFactory(settings: settings, secrets: secrets, http: URLSessionHTTPClient()).makeInBackground(kind)
    }

    // MARK: History

    func record(_ e: HistoryEntry) {
        guard settings.historyLimit > 0 else { return }
        history.append(e, limit: settings.historyLimit)
        persist { try historyStore.save(history) }
    }

    /// Applies a changed history limit at once: older entries beyond it are deleted from disk.
    func applyHistoryLimit() {
        let before = history.entries.count
        history.trim(to: settings.historyLimit)
        if history.entries.count != before { persist { try historyStore.save(history) } }
    }

    func clearHistory() {
        history = HistoryLog()
        persist { try historyStore.save(history) }
    }

    // MARK: LM Studio

    // `lms` wakes the LM Studio background service on every call, so it runs only for explicit
    // user actions (menu, Settings, «Обновить») and when an LM Studio action runs (`prepare`).

    /// Explicit full refresh: server status, downloaded models (`lms ls`) and loaded models.
    func refreshLMStudio() async {
        lmServerRunning = await lmStudio.isServerRunning()
        if let d = try? await lmStudio.downloadedModels() { lmDownloaded = d }
        if let l = try? await lmStudio.currentLoadedModels() { lmLoaded = l }
    }

    /// Background refresh (launch, after a run, polling): HTTP only, never `lms`.
    func refreshLMStudioPassively() async {
        let status = await lmStudio.passiveStatus()
        lmServerRunning = status.serverRunning
        if let loaded = status.loaded { lmLoaded = loaded }
    }

    private func poll() async {
        refreshAccessibility()
        await refreshLMStudioPassively()
    }

    private func startPolling() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                await self?.poll()
            }
        }
    }

    func toggleModel(_ model: LMModel) {
        runLM { lm in
            if let loaded = self.lmLoaded.first(where: { $0.modelKey == model.modelKey }) {
                try await lm.unload(loaded.identifier)
            } else {
                try await lm.load(model.modelKey, auto: false)
            }
        }
    }

    func toggleServer() {
        let running = lmServerRunning
        runLM { lm in
            if running { try await lm.stopServer() } else { try await lm.startServer() }
        }
    }

    private func runLM(_ op: @escaping @MainActor (LMStudioManager) async throws -> Void) {
        Task {
            do { try await op(lmStudio) }
            catch {
                let message = UserMessages.text(for: error, provider: .lmStudio)
                notifier.notify(message)
                reportFailure(message)
            }
            await refreshLMStudio()
        }
    }
}

@MainActor
private final class ModelBox {
    weak var model: AppModel?
}
