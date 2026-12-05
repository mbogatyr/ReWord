import Foundation
import Observation
import os

@MainActor
public final class CapturedSelection {
    public let text: String
    public let pid: pid_t
    public let bundleID: String?
    /// App-owned context (e.g. the AX element the text was read from).
    public let context: AnyObject?

    public init(text: String, pid: pid_t, bundleID: String?, context: AnyObject? = nil) {
        self.text = text
        self.pid = pid
        self.bundleID = bundleID
        self.context = context
    }
}

public enum PasteOutcome: Equatable, Sendable {
    case pasted
    /// Focus moved away right before pasting; nothing was pasted.
    case focusChanged
}

@MainActor
public protocol TextBridging: AnyObject {
    func captureSelection() async -> CapturedSelection?
    func isFocusUnchanged(since: CapturedSelection) -> Bool
    func replaceSelection(with text: String, in selection: CapturedSelection) async throws -> PasteOutcome
    func copyToClipboard(_ text: String)
}

@MainActor
public protocol UserNotifying: AnyObject {
    func notify(_ body: String)
}

@MainActor
public protocol LongTextConfirming: AnyObject {
    func confirmLongText(count: Int, returnFocusTo pid: pid_t) async -> Bool
}

public enum RunnerState: Equatable, Sendable {
    case idle
    case working(actionID: UUID)
    case loadingModel(actionID: UUID, model: String)
}

/// Audible milestones of a run. A cancelled run ends without `succeeded`/`failed`.
public enum RunEvent: Equatable, Sendable {
    /// Selection captured (and long text confirmed); the model is about to be asked.
    case started
    /// A result was produced: pasted, saved to history or copied.
    case succeeded
    /// The run ended with a user-visible problem (no selection, provider error, …).
    /// `message` is the text shown to the user (the same as the notification).
    case failed(message: String)
}

@MainActor @Observable
public final class ActionRunner {
    public private(set) var state: RunnerState = .idle
    @ObservationIgnored public var onStateChange: ((RunnerState) -> Void)?
    @ObservationIgnored public var onEvent: ((RunEvent) -> Void)?

    @ObservationIgnored private let bridge: TextBridging
    @ObservationIgnored private let notifier: UserNotifying
    @ObservationIgnored private let confirmer: LongTextConfirming
    @ObservationIgnored private let localModels: LocalModelPreparing
    @ObservationIgnored private let makeProvider: (ProviderKind) async throws -> any LLMProvider
    @ObservationIgnored private let settings: () -> AppSettings
    @ObservationIgnored private let record: (HistoryEntry) -> Void
    @ObservationIgnored private let rememberDefaultModel: (ProviderKind, String) -> Void
    @ObservationIgnored private let log = Logger(subsystem: "com.reword.app", category: "run")

    /// Invalidates in-flight runs: only the run holding the current token may change state.
    @ObservationIgnored private var runToken = 0
    @ObservationIgnored private var triggerToken = 0
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var activeActionID: UUID?

    public init(bridge: TextBridging,
                notifier: UserNotifying,
                confirmer: LongTextConfirming,
                localModels: LocalModelPreparing,
                /// May wait on a Keychain prompt: must not block the main actor (see `ProviderFactory.makeInBackground`).
                makeProvider: @escaping (ProviderKind) async throws -> any LLMProvider,
                settings: @escaping () -> AppSettings,
                record: @escaping (HistoryEntry) -> Void,
                rememberDefaultModel: @escaping (ProviderKind, String) -> Void) {
        self.bridge = bridge
        self.notifier = notifier
        self.confirmer = confirmer
        self.localModels = localModels
        self.makeProvider = makeProvider
        self.settings = settings
        self.record = record
        self.rememberDefaultModel = rememberDefaultModel
    }

    // MARK: Public control

    public func trigger(_ action: Action) {
        if let active = activeActionID {
            if active == action.id { cancel() }
            return
        }
        activeActionID = action.id
        triggerToken += 1
        let mine = triggerToken
        task = Task { [weak self] in
            await self?.run(action)
            guard let self, self.triggerToken == mine else { return }
            self.task = nil
            self.activeActionID = nil
        }
    }

    public func cancel() {
        task?.cancel()
        task = nil
        activeActionID = nil
        triggerToken += 1
        runToken += 1 // detach the in-flight run so a new trigger can start at once
        setState(.idle)
    }

    // MARK: Run

    public func run(_ action: Action) async {
        runToken += 1
        let token = runToken
        func isStale() -> Bool { Task.isCancelled || runToken != token }
        func update(_ s: RunnerState) { if runToken == token { setState(s) } }
        defer { update(.idle) }

        if Task.isCancelled { return }
        update(.working(actionID: action.id))

        guard let selection = await bridge.captureSelection() else {
            if !isStale() {
                log.error("run failed: no selection")
                notifier.notify(UserMessages.noSelection)
                onEvent?(.failed(message: UserMessages.noSelection))
            }
            return
        }
        if isStale() { return }

        let config = settings()
        if selection.text.count > config.longTextThreshold {
            let ok = await confirmer.confirmLongText(count: selection.text.count, returnFocusTo: selection.pid)
            if !ok || isStale() { return }
        }
        onEvent?(.started)

        let started = ContinuousClock.now
        func elapsedMs() -> Int {
            let c = ContinuousClock.now - started
            return Int(c.components.seconds * 1000 + c.components.attoseconds / 1_000_000_000_000_000)
        }
        let providerName = action.provider.rawValue

        var madeProvider: (any LLMProvider)?
        func provider() async throws -> any LLMProvider {
            if let madeProvider { return madeProvider }
            let p = try await makeProvider(action.provider)
            madeProvider = p
            return p
        }
        var usedModel: String?

        do {
            let (model, picked) = try await effectiveModel(for: action, settings: config, provider: provider)
            if isStale() { return }
            usedModel = model
            log.notice("run start: action=\(action.name, privacy: .public) provider=\(providerName, privacy: .public) model=\(model, privacy: .public)")

            if action.provider == .lmStudio {
                let id = action.id
                try await localModels.prepare(model: model) { [weak self] in
                    await MainActor.run {
                        guard let self, self.runToken == token else { return }
                        self.setState(.loadingModel(actionID: id, model: model))
                    }
                }
                if isStale() { return }
                update(.working(actionID: action.id))
            }

            let llm = try await provider()
            if isStale() { return }
            log.notice("request sent: provider=\(providerName, privacy: .public)")
            let requestStart = ContinuousClock.now
            let raw = try await llm.complete(CompletionRequest(
                system: PromptBuilder.system(for: action),
                user: selection.text,
                model: model,
                temperature: action.temperature))
            if isStale() { return }
            let requestMs = Int((ContinuousClock.now - requestStart) / .milliseconds(1))
            log.notice("response received: \(requestMs, privacy: .public) ms")
            // An auto-picked model becomes the default only once it has actually worked.
            if picked { rememberDefaultModel(action.provider, model) }

            let result = ResponseCleaner.clean(raw, original: selection.text)
            if result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw LLMError.emptyResponse
            }

            func entry(_ outcome: Outcome) -> HistoryEntry {
                HistoryEntry(actionName: action.name, original: selection.text, result: result, outcome: outcome)
            }

            if let bundleID = selection.bundleID, TerminalApps.bundleIDs.contains(bundleID) {
                bridge.copyToClipboard(result)
                record(entry(.copiedToClipboard))
                notifier.notify(UserMessages.copied)
            } else if !bridge.isFocusUnchanged(since: selection) {
                record(entry(.savedOnly))
                notifier.notify(UserMessages.savedToHistory)
            } else {
                // Committed to pasting: cancellation must not interrupt it (the bridge restores
                // the user's clipboard afterwards). An unstructured Task does not inherit cancellation.
                let paste = Task { try await bridge.replaceSelection(with: result, in: selection) }
                switch try await paste.value {
                case .pasted:
                    record(entry(.replaced))
                case .focusChanged:
                    record(entry(.savedOnly))
                    if !isStale() { notifier.notify(UserMessages.savedToHistory) }
                }
            }
            if !isStale() { onEvent?(.succeeded) }
        } catch {
            // Cancellation is silent, including errors surfaced by a cancelled subprocess.
            if error is CancellationError || isStale() {
                log.notice("run cancelled after \(elapsedMs(), privacy: .public) ms")
                return
            }
            let message = UserMessages.text(for: error, provider: action.provider, model: usedModel)
            log.error("run failed after \(elapsedMs(), privacy: .public) ms: \(String(describing: type(of: error)), privacy: .public): \(message, privacy: .public)")
            notifier.notify(message)
            onEvent?(.failed(message: message))
        }
    }

    /// The action's own model; else the provider's saved default; else (cloud providers) one picked
    /// from the provider's model list (`picked` = true; the caller remembers it after a successful
    /// request). A custom server gets "" (many ignore the field). Throws `noModelSelected` when none can be found.
    private func effectiveModel(for action: Action, settings config: AppSettings,
                                provider: () async throws -> any LLMProvider) async throws -> (model: String, picked: Bool) {
        if !action.model.isEmpty { return (action.model, false) }
        if let saved = config.defaultModels[action.provider], !saved.isEmpty { return (saved, false) }
        switch action.provider {
        case .openAI, .anthropic, .gemini:
            log.notice("no model set, listing models for \(action.provider.rawValue, privacy: .public)")
            let models = try await provider().listModels()
            guard let picked = DefaultModelPicker.pick(for: action.provider, models: models) else {
                throw LLMError.noModelSelected
            }
            return (picked, true)
        case .custom:
            log.notice("no model set for custom provider, sending an empty model")
            return ("", false)
        case .lmStudio:
            log.notice("no model set for LM Studio")
            throw LLMError.noModelSelected
        }
    }

    private func setState(_ new: RunnerState) {
        guard state != new else { return }
        state = new
        onStateChange?(new)
    }
}
