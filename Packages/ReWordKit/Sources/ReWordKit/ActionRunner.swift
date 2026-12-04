import Foundation
import Observation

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
    case failed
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
    @ObservationIgnored private let makeProvider: (ProviderKind) throws -> any LLMProvider
    @ObservationIgnored private let settings: () -> AppSettings
    @ObservationIgnored private let record: (HistoryEntry) -> Void

    /// Invalidates in-flight runs: only the run holding the current token may change state.
    @ObservationIgnored private var runToken = 0
    @ObservationIgnored private var triggerToken = 0
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var activeActionID: UUID?

    public init(bridge: TextBridging,
                notifier: UserNotifying,
                confirmer: LongTextConfirming,
                localModels: LocalModelPreparing,
                makeProvider: @escaping (ProviderKind) throws -> any LLMProvider,
                settings: @escaping () -> AppSettings,
                record: @escaping (HistoryEntry) -> Void) {
        self.bridge = bridge
        self.notifier = notifier
        self.confirmer = confirmer
        self.localModels = localModels
        self.makeProvider = makeProvider
        self.settings = settings
        self.record = record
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
                notifier.notify(UserMessages.noSelection)
                onEvent?(.failed)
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

        do {
            if action.provider == .lmStudio {
                let id = action.id
                let model = action.model
                try await localModels.prepare(model: model) { [weak self] in
                    await MainActor.run {
                        guard let self, self.runToken == token else { return }
                        self.setState(.loadingModel(actionID: id, model: model))
                    }
                }
                if isStale() { return }
                update(.working(actionID: action.id))
            }

            let provider = try makeProvider(action.provider)
            let raw = try await provider.complete(CompletionRequest(
                system: PromptBuilder.system(for: action),
                user: selection.text,
                model: action.model,
                temperature: action.temperature))
            if isStale() { return }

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
            if error is CancellationError || isStale() { return }
            notifier.notify(UserMessages.text(for: error, provider: action.provider))
            onEvent?(.failed)
        }
    }

    private func setState(_ new: RunnerState) {
        guard state != new else { return }
        state = new
        onStateChange?(new)
    }
}
