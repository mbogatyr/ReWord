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
    /// `title`: nil means the app name.
    func notify(_ body: String, title: String?)
}

public extension UserNotifying {
    func notify(_ body: String) { notify(body, title: nil) }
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
    @ObservationIgnored private let localModels: LocalModelPreparing
    @ObservationIgnored private let makeProvider: (ProviderKind) async throws -> any LLMProvider
    @ObservationIgnored private let settings: () -> AppSettings
    @ObservationIgnored private let record: (HistoryEntry) -> Void
    /// (provider, model, replacing): store `model` as the provider's default. `replacing` nil = only if
    /// no default is set; otherwise only if the default is still `replacing` (self-healing swap).
    @ObservationIgnored private let rememberDefaultModel: (ProviderKind, String, String?) -> Void
    @ObservationIgnored private let log = Logger(subsystem: "com.reword.app", category: "run")

    /// Invalidates in-flight runs: only the run holding the current token may change state.
    @ObservationIgnored private var runToken = 0
    @ObservationIgnored private var triggerToken = 0
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var activeActionID: UUID?

    public init(bridge: TextBridging,
                notifier: UserNotifying,
                localModels: LocalModelPreparing,
                /// May wait on a Keychain prompt: must not block the main actor (see `ProviderFactory.makeInBackground`).
                makeProvider: @escaping (ProviderKind) async throws -> any LLMProvider,
                settings: @escaping () -> AppSettings,
                record: @escaping (HistoryEntry) -> Void,
                rememberDefaultModel: @escaping (ProviderKind, String, String?) -> Void) {
        self.bridge = bridge
        self.notifier = notifier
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
                notifier.notify(UserMessages.noSelection, title: UserMessages.errorTitle(action: action.name))
                onEvent?(.failed(message: UserMessages.noSelection))
            }
            return
        }
        if isStale() { return }

        let config = settings()
        let length = selection.text.count
        if length > config.maxTextLength {
            let message = UserMessages.textTooLong(length, limit: config.maxTextLength)
            log.error("run failed: selection too long (\(length, privacy: .public) > \(config.maxTextLength, privacy: .public))")
            notifier.notify(message, title: UserMessages.errorTitle(action: action.name))
            onEvent?(.failed(message: message))
            return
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
            let (resolved, source) = try await effectiveModel(for: action, settings: config, provider: provider)
            if isStale() { return }
            var model = resolved
            usedModel = model
            log.notice("run start: action=\(action.name, privacy: .public) provider=\(providerName, privacy: .public) model=\(model, privacy: .public)")

            if action.provider == .lmStudio {
                let id = action.id
                try await localModels.prepare(model: model, onServerStarting: { [weak self] in
                    // Starting the server takes a while: say what's going on (shown if notifications are allowed).
                    await MainActor.run {
                        guard let self, self.runToken == token else { return }
                        self.notifier.notify(UserMessages.startingLMStudio)
                    }
                }, onLoadingStarted: { [weak self] in
                    await MainActor.run {
                        guard let self, self.runToken == token else { return }
                        self.setState(.loadingModel(actionID: id, model: model))
                    }
                })
                if isStale() { return }
                update(.working(actionID: action.id))
            }

            let llm = try await provider()
            if isStale() { return }
            func send(_ model: String) async throws -> String {
                log.notice("request sent: provider=\(providerName, privacy: .public) model=\(model, privacy: .public)")
                let requestStart = ContinuousClock.now
                let reply = try await llm.complete(CompletionRequest(
                    system: PromptBuilder.system(for: action, base: config.systemPrompt),
                    user: selection.text,
                    model: model,
                    temperature: action.temperature))
                let requestMs = Int((ContinuousClock.now - requestStart) / .milliseconds(1))
                log.notice("response received: \(requestMs, privacy: .public) ms")
                return reply
            }
            // A model that came from a default (not chosen in the action) becomes the default only
            // once it has actually worked.
            var remember: (model: String, replacing: String?)? = source == .picked ? (model, nil) : nil
            let raw: String
            do {
                raw = try await send(model)
            } catch let gone as LLMError where gone.isModelNotFound && source != .action && action.provider.isCloud {
                // Self-healing: the default model is gone (renamed, retired). Choose a new one from
                // the provider's current list and try once more.
                if isStale() { return }
                log.notice("model \(model, privacy: .public) not found, choosing a new default")
                let fresh: String
                do {
                    let list = try await llm.listModels()
                    if isStale() { return }
                    guard let pick = try await ModelAdvisor.chooseDefault(for: action.provider, models: list,
                                                                          provider: llm, excluding: [model]),
                          pick != model else { throw gone }
                    fresh = pick
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    // Couldn't choose a replacement: report the original "model not found".
                    log.error("choosing a replacement failed: \(String(describing: type(of: error)), privacy: .public): \(UserMessages.text(for: error, provider: action.provider), privacy: .public)")
                    throw gone
                }
                if isStale() { return }
                let previous = model
                model = fresh
                usedModel = fresh
                raw = try await send(fresh)
                remember = (fresh, source == .savedDefault ? previous : nil)
                // Only a saved default was "the model in use"; an auto-pick that failed was never stored.
                if source == .savedDefault, !isStale() {
                    notifier.notify(UserMessages.modelReplaced(provider: action.provider, old: previous, new: fresh))
                }
            }
            if isStale() { return }
            if let remember { rememberDefaultModel(action.provider, remember.model, remember.replacing) }

            let result = ResponseCleaner.clean(raw, original: selection.text)
            if result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw LLMError.emptyResponse()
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
            // The log gets the short text; the provider's own words (which may quote the
            // selection) go only to the user.
            let summary = UserMessages.text(for: error, provider: action.provider, model: usedModel)
            let message = UserMessages.detailedText(for: error, provider: action.provider, model: usedModel)
            log.error("run failed after \(elapsedMs(), privacy: .public) ms: \(String(describing: type(of: error)), privacy: .public): \(summary, privacy: .public)")
            notifier.notify(message, title: UserMessages.errorTitle(action: action.name))
            onEvent?(.failed(message: message))
        }
    }

    /// Where the run's model came from: the action itself; the provider's saved default; or picked
    /// now by asking the provider's newest model (`ModelAdvisor`) — remembered after it works.
    enum ModelSource: Equatable { case action, savedDefault, picked }

    private func effectiveModel(for action: Action, settings config: AppSettings,
                                provider: () async throws -> any LLMProvider) async throws -> (model: String, source: ModelSource) {
        if !action.model.isEmpty { return (action.model, .action) }
        if let saved = config.defaultModels[action.provider], !saved.isEmpty { return (saved, .savedDefault) }
        switch action.provider {
        case .openAI, .anthropic, .gemini:
            log.notice("no model set, choosing one for \(action.provider.rawValue, privacy: .public)")
            let llm = try await provider()
            let models = try await llm.listModels()
            guard let picked = try await ModelAdvisor.chooseDefault(for: action.provider, models: models, provider: llm) else {
                throw LLMError.noModelSelected
            }
            log.notice("chosen default model: \(picked, privacy: .public)")
            return (picked, .picked)
        case .custom:
            log.notice("no model set for custom provider, sending an empty model")
            return ("", .action)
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
