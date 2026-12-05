import Foundation
import Testing
@testable import ReWordKit

/// Suspends callers until `open()`; deliberately ignores Task cancellation.
final class AsyncGate: @unchecked Sendable {
    private let lock = NSLock()
    private var isOpen = false
    private var entered = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    var hasEntered: Bool { lock.withLock { entered } }

    func pass() async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            let resume: Bool = lock.withLock {
                entered = true
                if isOpen { return true }
                waiters.append(c)
                return false
            }
            if resume { c.resume() }
        }
    }

    func open() {
        let ws: [CheckedContinuation<Void, Never>] = lock.withLock {
            isOpen = true
            defer { waiters = [] }
            return waiters
        }
        ws.forEach { $0.resume() }
    }

    func waitEntered() async {
        while !hasEntered { await Task.yield() }
    }
}

final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var _events: [String] = []
    var events: [String] { lock.withLock { _events } }
    func add(_ e: String) { lock.withLock { _events.append(e) } }
}

@MainActor
final class FakeBridge: TextBridging {
    var selection: CapturedSelection?
    var focusUnchanged = true
    var replaced: [String] = []
    var copied: [String] = []
    var replaceError: Error?
    var replaceOutcome: PasteOutcome = .pasted
    var replaceGate: AsyncGate?

    func captureSelection() async -> CapturedSelection? { selection }
    func isFocusUnchanged(since: CapturedSelection) -> Bool { focusUnchanged }
    func replaceSelection(with text: String, in selection: CapturedSelection) async throws -> PasteOutcome {
        if let replaceGate { await replaceGate.pass() }
        try Task.checkCancellation()  // a cancelled caller must not interrupt a committed paste
        if let replaceError { throw replaceError }
        if replaceOutcome == .pasted { replaced.append(text) }
        return replaceOutcome
    }
    func copyToClipboard(_ text: String) { copied.append(text) }
}

@MainActor
final class FakeNotifier: UserNotifying {
    var messages: [String] = []
    var titles: [String?] = []
    func notify(_ body: String, title: String?) { messages.append(body); titles.append(title) }
}

final class FakePreparer: LocalModelPreparing, @unchecked Sendable {
    private let lock = NSLock()
    private var _models: [String] = []
    var models: [String] { lock.withLock { _models } }
    var error: Error?
    var gate: AsyncGate?
    var announceLoading = false
    var announceServerStart = false
    let log: EventLog

    init(log: EventLog) { self.log = log }

    func prepare(model: String, onServerStarting: @escaping @Sendable () async -> Void,
                 onLoadingStarted: @escaping @Sendable () async -> Void) async throws {
        log.add("prepare")
        lock.withLock { _models.append(model) }
        if announceServerStart { await onServerStarting() }
        if announceLoading { await onLoadingStarted() }
        if let gate { await gate.pass() }  // ignores cancellation, like the lms subprocess runner
        if let error { throw error }
    }
}

final class FakeProvider: LLMProvider, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls = 0
    var calls: Int { lock.withLock { _calls } }
    private var _requests: [CompletionRequest] = []
    private var _listCalls = 0
    var requests: [CompletionRequest] { lock.withLock { _requests } }
    var listCalls: Int { lock.withLock { _listCalls } }
    var result: Result<String, Error> = .success("ok")
    /// Replies used (in order) before falling back to `result`.
    var script: [Result<String, Error>] = []
    var models: [ModelInfo] = []
    var listError: Error?
    var listGate: AsyncGate?
    var gate: AsyncGate?
    let log: EventLog

    init(log: EventLog) { self.log = log }

    func complete(_ request: CompletionRequest) async throws -> String {
        log.add("complete")
        lock.withLock { _calls += 1; _requests.append(request) }
        if let gate { await gate.pass() }
        let next: Result<String, Error> = lock.withLock { script.isEmpty ? result : script.removeFirst() }
        return try next.get()
    }
    func listModels() async throws -> [ModelInfo] {
        lock.withLock { _listCalls += 1 }
        if let listGate { await listGate.pass() }
        if let listError { throw listError }
        return models
    }
}

@MainActor
struct Harness {
    let bridge = FakeBridge()
    let notifier = FakeNotifier()
    let log = EventLog()
    let preparer: FakePreparer
    let provider: FakeProvider
    let history = HistoryBox()
    let states = StateBox()
    let events = EventBox()
    let remembered = RememberedBox()
    let runner: ActionRunner

    @MainActor final class HistoryBox { var entries: [HistoryEntry] = [] }
    @MainActor final class StateBox { var seen: [RunnerState] = [] }
    @MainActor final class RememberedBox { var entries: [(ProviderKind, String, String?)] = [] }
    @MainActor final class EventBox { var seen: [RunEvent] = [] }
    /// Controls the (async) provider factory: optional gate and error, call count.
    @MainActor final class FactoryBox {
        var gate: AsyncGate?
        var error: Error?
        var calls = 0
    }
    let factory = FactoryBox()

    init(maxLength: Int = 20_000, text: String = "Привет", bundleID: String? = "com.example.app", provider result: String = "ok", defaultModels: [ProviderKind: String] = [:], models: [ModelInfo] = [], systemPrompt: String? = nil) {
        preparer = FakePreparer(log: log)
        provider = FakeProvider(log: log)
        bridge.selection = CapturedSelection(text: text, pid: 1, bundleID: bundleID)
        provider.result = .success(result)
        provider.models = models
        let provider = self.provider
        let history = self.history
        let remembered = self.remembered
        runner = ActionRunner(
            bridge: bridge, notifier: notifier, localModels: preparer,
            makeProvider: { [factory] _ in
                factory.calls += 1
                if let gate = factory.gate { await gate.pass() }
                if let error = factory.error { throw error }
                return provider
            },
            settings: {
                var s = AppSettings(maxTextLength: maxLength, defaultModels: defaultModels)
                s.systemPrompt = systemPrompt
                return s
            },
            record: { history.entries.append($0) },
            rememberDefaultModel: { remembered.entries.append(($0, $1, $2)) })
        let states = self.states
        runner.onStateChange = { states.seen.append($0) }
        let events = self.events
        runner.onEvent = { events.seen.append($0) }
    }

    /// Lets already-runnable work finish without wall-clock waits.
    func drain() async {
        for _ in 0..<200 { await Task.yield() }
    }
}

private func action(_ provider: ProviderKind = .anthropic, model: String = "m") -> Action {
    Action(name: "Test", instruction: "Fix", provider: provider, model: model)
}

@Suite @MainActor struct RunEventTests {
    @Test func successEmitsStartedThenSucceeded() async {
        let h = Harness()
        await h.runner.run(action())
        #expect(h.events.seen == [.started, .succeeded])
    }

    @Test func savedOrCopiedResultsCountAsSuccess() async {
        let terminal = Harness(bundleID: "com.apple.Terminal")
        await terminal.runner.run(action())
        #expect(terminal.events.seen == [.started, .succeeded])

        let moved = Harness()
        moved.bridge.focusUnchanged = false
        await moved.runner.run(action())
        #expect(moved.events.seen == [.started, .succeeded])
    }

    @Test func noSelectionEmitsOnlyFailed() async {
        let h = Harness()
        h.bridge.selection = nil
        await h.runner.run(action())
        #expect(h.events.seen == [.failed(message: UserMessages.noSelection)])
    }

    @Test func providerErrorEmitsStartedThenFailed() async {
        let h = Harness()
        h.provider.result = .failure(LLMError.unauthorized())
        await h.runner.run(action())
        #expect(h.events.seen == [.started, .failed(message: UserMessages.text(for: LLMError.unauthorized(), provider: .anthropic))])
    }

    @Test func tooLongTextEmitsOnlyFailed() async {
        let h = Harness(maxLength: 1_000, text: String(repeating: "я", count: 1_001))
        await h.runner.run(action())
        #expect(h.events.seen == [.failed(message: UserMessages.textTooLong(1_001, limit: 1_000))])
    }

    @Test func cancelEmitsNoEndEvent() async {
        let h = Harness()
        let gate = AsyncGate()
        h.provider.gate = gate
        let a = action()
        h.runner.trigger(a)
        await gate.waitEntered()
        h.runner.cancel()
        gate.open()
        await h.drain()
        #expect(h.events.seen == [.started])
    }
}

@Suite @MainActor struct ActionRunnerTests {
    @Test func replacesCleanedResult() async {
        let h = Harness(provider: "«Hello»")
        await h.runner.run(action())
        #expect(h.bridge.replaced == ["Hello"])
        #expect(h.history.entries.map(\.outcome) == [.replaced])
        #expect(h.runner.state == .idle)
        #expect(h.notifier.messages.isEmpty)
    }

    @Test func noSelectionNotifiesAndSkipsProvider() async {
        let h = Harness()
        h.bridge.selection = nil
        await h.runner.run(action())
        #expect(h.notifier.messages == [UserMessages.noSelection])
        #expect(h.provider.calls == 0)
    }

    @Test func customSystemPromptIsSent() async {
        let h = Harness(systemPrompt: "Be terse.")
        await h.runner.run(action())
        #expect(h.provider.requests.first?.system == "Be terse.\n\nInstruction: Fix")
    }

    @Test func tooLongTextIsNeverSent() async {
        let h = Harness(maxLength: 1_000, text: String(repeating: "я", count: 1_001))
        await h.runner.run(action())
        #expect(h.factory.calls == 0)
        #expect(h.provider.calls == 0)
        #expect(h.history.entries.isEmpty)
        #expect(h.notifier.messages == [UserMessages.textTooLong(1_001, limit: 1_000)])
        #expect(h.runner.state == .idle)
    }

    @Test func textAtTheLimitIsSent() async {
        let h = Harness(maxLength: 1_000, text: String(repeating: "я", count: 1_000))
        await h.runner.run(action())
        #expect(h.provider.calls == 1)
    }

    @Test func focusChangedSavesToHistoryOnly() async {
        let h = Harness()
        h.bridge.focusUnchanged = false
        await h.runner.run(action())
        #expect(h.bridge.replaced.isEmpty)
        #expect(h.history.entries.map(\.outcome) == [.savedOnly])
        #expect(h.notifier.messages == [UserMessages.savedToHistory])
    }

    @Test func focusChangedAtPasteTimeSavesToHistory() async {
        let h = Harness(provider: "late focus")
        h.bridge.replaceOutcome = .focusChanged
        await h.runner.run(action())
        #expect(h.bridge.replaced.isEmpty)
        #expect(h.history.entries.map(\.outcome) == [.savedOnly])
        #expect(h.history.entries.map(\.result) == ["late focus"])
        #expect(h.notifier.messages == [UserMessages.savedToHistory])
    }

    @Test func focusChangedAtPasteTimeAfterCancelRecordsSilently() async {
        let h = Harness(provider: "late focus")
        let gate = AsyncGate()
        h.bridge.replaceGate = gate
        h.bridge.replaceOutcome = .focusChanged
        let t = Task { await h.runner.run(action()) }
        await gate.waitEntered()
        h.runner.cancel()
        t.cancel()
        gate.open()
        await t.value
        #expect(h.history.entries.map(\.outcome) == [.savedOnly])
        #expect(h.notifier.messages.isEmpty)
        #expect(h.runner.state == .idle)
    }

    @Test func replaceErrorNotifiesWithoutRecording() async {
        struct PasteFailed: LocalizedError { var errorDescription: String? { "paste failed" } }
        let h = Harness()
        h.bridge.replaceError = PasteFailed()
        await h.runner.run(action())
        #expect(h.bridge.replaced.isEmpty)
        #expect(h.history.entries.isEmpty)
        #expect(h.notifier.messages == ["paste failed"])
    }

    @Test func terminalCopiesInsteadOfPasting() async {
        let h = Harness(bundleID: "com.apple.Terminal", provider: "done")
        await h.runner.run(action())
        #expect(h.bridge.copied == ["done"])
        #expect(h.bridge.replaced.isEmpty)
        #expect(h.history.entries.map(\.outcome) == [.copiedToClipboard])
        #expect(h.notifier.messages == [UserMessages.copied])
    }

    @Test func providerErrorNotifiesWithoutTouchingText() async {
        let h = Harness()
        h.provider.result = .failure(LLMError.unauthorized())
        await h.runner.run(action())
        #expect(h.bridge.replaced.isEmpty)
        #expect(h.history.entries.isEmpty)
        #expect(h.notifier.messages == [UserMessages.text(for: LLMError.unauthorized(), provider: .anthropic)])
    }

    @Test func providerErrorNotificationShowsActionAndProviderMessage() async {
        let h = Harness()
        let error = LLMError.unauthorized(detail: "Invalid x-api-key")
        h.provider.result = .failure(error)
        let a = action()
        await h.runner.run(a)
        let detailed = UserMessages.detailedText(for: error, provider: .anthropic)
        #expect(detailed.hasSuffix("Invalid x-api-key"))
        #expect(h.notifier.messages == [detailed])
        #expect(h.notifier.titles == [UserMessages.errorTitle(action: a.name)])
        #expect(h.events.seen.last == .failed(message: detailed))
    }

    @Test func emptyResultIsError() async {
        let h = Harness(provider: "   ")
        await h.runner.run(action())
        #expect(h.bridge.replaced.isEmpty)
        #expect(h.history.entries.isEmpty)
        #expect(h.notifier.messages == [UserMessages.text(for: LLMError.emptyResponse(), provider: .anthropic)])
    }

    @Test func serverStartIsAnnounced() async {
        let h = Harness()
        h.preparer.announceServerStart = true
        await h.runner.run(action(.lmStudio, model: "google/gemma-4-e4b"))
        #expect(h.notifier.messages == [UserMessages.startingLMStudio])
        #expect(h.events.seen == [.started, .succeeded])

        let running = Harness()
        await running.runner.run(action(.lmStudio, model: "google/gemma-4-e4b"))
        #expect(running.notifier.messages.isEmpty)
    }

    @Test func lmStudioPreparesModelFirst() async {
        let h = Harness()
        h.preparer.announceLoading = true
        await h.runner.run(action(.lmStudio, model: "google/gemma-4-e4b"))
        #expect(h.preparer.models == ["google/gemma-4-e4b"])
        #expect(h.log.events == ["prepare", "complete"])
        #expect(h.states.seen.contains { if case .loadingModel(_, "google/gemma-4-e4b") = $0 { true } else { false } })
        #expect(h.states.seen.last == .idle)

        let cloud = Harness()
        await cloud.runner.run(action(.openAI))
        #expect(cloud.preparer.models.isEmpty)
        #expect(cloud.log.events == ["complete"])
    }

    @Test func lmStudioErrorNotifies() async {
        let h = Harness()
        h.preparer.error = LMStudioError.modelNotDownloaded("x")
        await h.runner.run(action(.lmStudio, model: "x"))
        #expect(h.provider.calls == 0)
        #expect(h.notifier.messages == [L10n.string("Модель \("x") не скачана в LM Studio.")])
    }

    /// `viaRunner`: cancel through runner.cancel() (stale token); otherwise cancel the Task (Task.isCancelled).
    @Test(arguments: [true, false]) func cancelDuringPrepareIsSilentWhenPrepareThrowsOtherError(viaRunner: Bool) async {
        let h = Harness()
        let gate = AsyncGate()
        h.preparer.gate = gate
        h.preparer.error = LMStudioError.commandFailed("killed")
        let a = action(.lmStudio, model: "x")
        let t = Task { await h.runner.run(a) }
        await gate.waitEntered()
        if viaRunner { h.runner.cancel() } else { t.cancel() }
        gate.open()
        await t.value
        #expect(h.notifier.messages.isEmpty)
        #expect(h.history.entries.isEmpty)
        #expect(h.provider.calls == 0)
        #expect(h.runner.state == .idle)
    }

    @Test(arguments: [true, false]) func providerSuccessAfterCancelDoesNotPaste(viaRunner: Bool) async {
        let h = Harness(provider: "late")
        let gate = AsyncGate()
        h.provider.gate = gate
        let a = action()
        let t = Task { await h.runner.run(a) }
        await gate.waitEntered()
        if viaRunner { h.runner.cancel() } else { t.cancel() }
        gate.open()
        await t.value
        #expect(h.bridge.replaced.isEmpty)
        #expect(h.bridge.copied.isEmpty)
        #expect(h.history.entries.isEmpty)
        #expect(h.notifier.messages.isEmpty)
        #expect(h.runner.state == .idle)
    }

    @Test(arguments: [true, false]) func prepareSuccessAfterCancelSkipsProvider(viaRunner: Bool) async {
        let h = Harness()
        let gate = AsyncGate()
        h.preparer.gate = gate
        let t = Task { await h.runner.run(action(.lmStudio, model: "x")) }
        await gate.waitEntered()
        if viaRunner { h.runner.cancel() } else { t.cancel() }
        gate.open()
        await t.value
        #expect(h.provider.calls == 0)
        #expect(h.notifier.messages.isEmpty)
        #expect(h.runner.state == .idle)
    }

    @Test func providerErrorAfterCancelIsSilent() async {
        let h = Harness()
        let gate = AsyncGate()
        h.provider.gate = gate
        h.provider.result = .failure(LLMError.network("boom"))
        let t = Task { await h.runner.run(action()) }
        await gate.waitEntered()
        t.cancel()
        gate.open()
        await t.value
        #expect(h.notifier.messages.isEmpty)
    }

    @Test func cancelDuringPasteDoesNotInterruptIt() async {
        let h = Harness(provider: "final")
        let gate = AsyncGate()
        h.bridge.replaceGate = gate
        let t = Task { await h.runner.run(action()) }
        await gate.waitEntered()
        h.runner.cancel()
        t.cancel()
        gate.open()
        await t.value
        #expect(h.bridge.replaced == ["final"])
        #expect(h.history.entries.map(\.outcome) == [.replaced])
        #expect(h.notifier.messages.isEmpty)
        #expect(h.runner.state == .idle)
    }

    @Test func sameTriggerCancels() async {
        let h = Harness()
        let gate = AsyncGate()
        h.provider.gate = gate
        let a = action()
        h.runner.trigger(a)
        await gate.waitEntered()
        #expect(h.runner.state == .working(actionID: a.id))
        h.runner.trigger(a)
        #expect(h.runner.state == .idle)
        gate.open()
        await h.drain()
        #expect(h.bridge.replaced.isEmpty)
        #expect(h.notifier.messages.isEmpty)
        #expect(h.history.entries.isEmpty)
        #expect(h.runner.state == .idle)
    }

    @Test func otherTriggerWhileBusyIsIgnored() async {
        let h = Harness()
        let gate = AsyncGate()
        h.provider.gate = gate
        h.runner.trigger(action())
        await gate.waitEntered()
        h.runner.trigger(action())
        gate.open()
        await h.drain()
        #expect(h.provider.calls == 1)
        #expect(h.bridge.replaced.count == 1)
    }

    @Test func triggerAfterCancelWorksImmediately() async {
        let h = Harness(provider: "fresh")
        let first = AsyncGate()
        h.provider.gate = first
        let a = action()
        h.runner.trigger(a)
        await first.waitEntered()
        h.runner.cancel()
        #expect(h.runner.state == .idle)
        h.provider.gate = nil
        h.runner.trigger(a)
        first.open()
        await h.drain()
        #expect(h.provider.calls == 2)
        #expect(h.bridge.replaced == ["fresh"])
        #expect(h.history.entries.count == 1)
        #expect(h.notifier.messages.isEmpty)
        #expect(h.runner.state == .idle)
    }

    @Test func stateChangesAreReported() async {
        let h = Harness()
        let a = action()
        await h.runner.run(a)
        #expect(h.states.seen == [.working(actionID: a.id), .idle])
    }

    @Test func userMessagesForLMStudioErrors() {
        #expect(UserMessages.text(for: LMStudioError.commandFailed("boom"), provider: .lmStudio) == L10n.string("Ошибка LM Studio: \("boom")"))
        #expect(UserMessages.text(for: LMStudioError.serverStartFailed("d"), provider: .lmStudio) == L10n.string("Не удалось запустить сервер LM Studio: \("d")"))
        #expect(UserMessages.text(for: LMStudioError.loadFailed(model: "m", details: "d"), provider: .lmStudio) == L10n.string("LM Studio не загрузил \("m"): \("d")"))
        #expect(UserMessages.text(for: LMStudioError.cliNotFound("/p"), provider: .lmStudio) == L10n.string("Не найдена утилита lms: \("/p")"))
        #expect(UserMessages.text(for: LLMError.http(status: 500, message: "x"), provider: .openAI) == L10n.string("\("OpenAI") вернул ошибку \(500)"))
        #expect(UserMessages.text(for: LLMError.truncated, provider: .gemini) == L10n.string("Ответ модели обрезан — текст не изменён"))
    }
}

@Suite @MainActor struct AsyncFactoryTests {
    @Test func providerIsMadeOncePerRun() async {
        let h = Harness(models: [ModelInfo(id: "gemini-2.5-flash")])
        h.provider.script = [.success("gemini-2.5-flash")]
        await h.runner.run(action(.gemini, model: ""))
        #expect(h.factory.calls == 1)
        #expect(h.provider.calls == 2) // the one question about the default model + the request
    }

    @Test func factoryErrorNotifies() async {
        let h = Harness()
        h.factory.error = LLMError.keychainAccessDenied
        await h.runner.run(action(.openAI))
        let message = UserMessages.text(for: LLMError.keychainAccessDenied, provider: .openAI)
        #expect(message.contains("OpenAI"))
        #expect(h.notifier.messages == [message])
        #expect(h.events.seen == [.started, .failed(message: message)])
        #expect(h.provider.calls == 0)
    }

    /// The factory may wait on a Keychain prompt; a cancel meanwhile frees the runner at once
    /// and the late result (provider or error) is ignored.
    @Test(arguments: [false, true]) func cancelWhileMakingProviderIsSilent(factoryFails: Bool) async {
        let h = Harness()
        let gate = AsyncGate()
        h.factory.gate = gate
        if factoryFails { h.factory.error = LLMError.keychainAccessDenied }
        let a = action(.openAI)
        h.runner.trigger(a)
        await gate.waitEntered()
        #expect(h.runner.state == .working(actionID: a.id))
        h.runner.cancel()
        #expect(h.runner.state == .idle)
        gate.open()
        await h.drain()
        #expect(h.provider.calls == 0)
        #expect(h.notifier.messages.isEmpty)
        #expect(h.events.seen == [.started])
        #expect(h.history.entries.isEmpty)
        #expect(h.runner.state == .idle)
    }

    @Test func timeoutMessageNamesModelAndLimit() async {
        let h = Harness()
        h.provider.result = .failure(LLMError.timeout)
        await h.runner.run(action(.openAI, model: "slow-thinker"))
        let message = UserMessages.text(for: LLMError.timeout, provider: .openAI, model: "slow-thinker")
        #expect(message == L10n.string("\("OpenAI") не ответил за \(180) с — модель \("slow-thinker") может долго думать; выберите более быструю"))
        #expect(h.notifier.messages == [message])
        // Without a model (e.g. listing models) the generic text is used.
        #expect(UserMessages.text(for: LLMError.timeout, provider: .openAI) == L10n.string("\("OpenAI") не ответил вовремя."))
    }
}

@Suite @MainActor struct EffectiveModelTests {
    @Test func explicitModelIsUsed() async {
        let h = Harness(defaultModels: [.anthropic: "saved"])
        await h.runner.run(action(.anthropic, model: "explicit"))
        #expect(h.provider.requests.map(\.model) == ["explicit"])
        #expect(h.provider.listCalls == 0)
    }

    @Test func savedDefaultIsUsedForEmptyModel() async {
        let h = Harness(defaultModels: [.anthropic: "saved"])
        await h.runner.run(action(.anthropic, model: ""))
        #expect(h.provider.requests.map(\.model) == ["saved"])
        #expect(h.provider.listCalls == 0)
        #expect(h.remembered.entries.isEmpty)
    }

    @Test func autoPickAsksTheNewestModelAndRemembersAfterSuccess() async {
        let h = Harness(models: [ModelInfo(id: "gemini-2.5-flash"), ModelInfo(id: "gemini-3.0-pro")])
        h.provider.script = [.success("gemini-2.5-flash")]
        await h.runner.run(action(.gemini, model: ""))
        #expect(h.provider.listCalls == 1)
        #expect(h.provider.requests.map(\.model) == ["gemini-3.0-pro", "gemini-2.5-flash"])
        #expect(h.remembered.entries.count == 1)
        #expect(h.remembered.entries.first?.0 == .gemini)
        #expect(h.remembered.entries.first?.1 == "gemini-2.5-flash")
        #expect(h.remembered.entries.first?.2 == nil)
        #expect(h.events.seen == [.started, .succeeded])
    }

    @Test func goneDefaultIsReplacedAndRetriedOnce() async {
        let h = Harness(defaultModels: [.anthropic: "claude-haiku-4-5"],
                        models: [ModelInfo(id: "claude-haiku-4-5", created: Date(timeIntervalSince1970: 1)),
                                 ModelInfo(id: "claude-haiku-5-5", created: Date(timeIntervalSince1970: 2))])
        h.provider.script = [.failure(LLMError.http(status: 404, message: "model not found")), .success("claude-haiku-5-5")]
        await h.runner.run(action(.anthropic, model: ""))
        // The failed request, the question about a replacement, the retried request.
        #expect(h.provider.requests.map(\.model) == ["claude-haiku-4-5", "claude-haiku-5-5", "claude-haiku-5-5"])
        #expect(h.remembered.entries.count == 1)
        #expect(h.remembered.entries.first?.1 == "claude-haiku-5-5")
        #expect(h.remembered.entries.first?.2 == "claude-haiku-4-5")
        #expect(h.notifier.messages == [UserMessages.modelReplaced(provider: .anthropic, old: "claude-haiku-4-5", new: "claude-haiku-5-5")])
        #expect(h.bridge.replaced == ["ok"])
        #expect(h.events.seen == [.started, .succeeded])
    }

    @Test func replacementThatAlsoFailsIsReportedAndNotRemembered() async {
        let gone = LLMError.http(status: 404, message: "model not found")
        let h = Harness(defaultModels: [.anthropic: "claude-haiku-4-5"],
                        models: [ModelInfo(id: "claude-haiku-4-5"), ModelInfo(id: "claude-haiku-5-5")])
        h.provider.result = .failure(gone)
        await h.runner.run(action(.anthropic, model: ""))
        // Request, question (fails too → the rule decides), one retry only.
        #expect(h.provider.requests.map(\.model) == ["claude-haiku-4-5", "claude-haiku-5-5", "claude-haiku-5-5"])
        #expect(h.remembered.entries.isEmpty)
        #expect(h.notifier.messages == [UserMessages.detailedText(for: gone, provider: .anthropic, model: "claude-haiku-5-5")])
    }

    @Test func noReplacementAvailableReportsTheOriginalError() async {
        let gone = LLMError.http(status: 404, message: "model not found")
        let h = Harness(defaultModels: [.anthropic: "claude-haiku-4-5"], models: [ModelInfo(id: "claude-haiku-4-5")])
        h.provider.result = .failure(gone)
        await h.runner.run(action(.anthropic, model: ""))
        #expect(h.provider.requests.map(\.model) == ["claude-haiku-4-5"])
        #expect(h.notifier.messages == [UserMessages.detailedText(for: gone, provider: .anthropic, model: "claude-haiku-4-5")])
    }

    @Test func explicitModelIsNeverReplaced() async {
        let h = Harness(models: [ModelInfo(id: "claude-new")])
        let gone = LLMError.http(status: 404, message: "model not found")
        h.provider.result = .failure(gone)
        await h.runner.run(action(.anthropic, model: "claude-mine"))
        #expect(h.provider.listCalls == 0)
        #expect(h.provider.requests.map(\.model) == ["claude-mine"])
        #expect(h.remembered.entries.isEmpty)
        #expect(h.notifier.messages == [UserMessages.detailedText(for: gone, provider: .anthropic, model: "claude-mine")])
    }

    @Test func otherErrorsDoNotTriggerReplacement() async {
        let h = Harness(defaultModels: [.anthropic: "claude-old"], models: [ModelInfo(id: "claude-new")])
        h.provider.result = .failure(LLMError.rateLimited())
        await h.runner.run(action(.anthropic, model: ""))
        #expect(h.provider.listCalls == 0)
        #expect(h.remembered.entries.isEmpty)
    }

    @Test func autoPickIsRememberedOnlyAfterSuccess() async {
        let h = Harness(models: [ModelInfo(id: "gemini-2.5-flash")])
        h.provider.result = .failure(LLMError.unauthorized())
        await h.runner.run(action(.gemini, model: ""))
        #expect(h.remembered.entries.isEmpty)
        #expect(h.events.seen.last == .failed(message: UserMessages.text(for: LLMError.unauthorized(), provider: .gemini)))

        let ok = Harness(models: [ModelInfo(id: "gemini-2.5-flash")])
        await ok.runner.run(action(.gemini, model: ""))
        #expect(ok.remembered.entries.count == 1)
    }

    @Test func listModelsFailureSurfacesAndRemembersNothing() async {
        let h = Harness(models: [ModelInfo(id: "gemini-2.5-flash")])
        h.provider.listError = LLMError.timeout
        await h.runner.run(action(.gemini, model: ""))
        let message = UserMessages.text(for: LLMError.timeout, provider: .gemini)
        #expect(h.notifier.messages == [message])
        #expect(h.events.seen == [.started, .failed(message: message)])
        #expect(h.remembered.entries.isEmpty)
        #expect(h.provider.calls == 0)
    }

    @Test func cancelDuringAutoPickIsSilentAndRemembersNothing() async {
        let h = Harness(models: [ModelInfo(id: "gemini-2.5-flash")])
        let gate = AsyncGate()
        h.provider.listGate = gate
        h.runner.trigger(action(.gemini, model: ""))
        await gate.waitEntered()
        h.runner.cancel()
        gate.open()
        await h.drain()
        #expect(h.events.seen == [.started])
        #expect(h.notifier.messages.isEmpty)
        #expect(h.remembered.entries.isEmpty)
        #expect(h.provider.calls == 0)
    }

    @Test func noModelAvailableFailsWithMessage() async {
        let h = Harness(models: [])
        await h.runner.run(action(.openAI, model: ""))
        let message = UserMessages.text(for: LLMError.noModelSelected, provider: .openAI)
        #expect(message.contains("OpenAI"))
        #expect(h.notifier.messages == [message])
        #expect(h.events.seen == [.started, .failed(message: message)])
        #expect(h.provider.calls == 0)
        #expect(h.remembered.entries.isEmpty)
    }

    @Test func lmStudioWithoutModelFailsBeforePrepare() async {
        let h = Harness()
        await h.runner.run(action(.lmStudio, model: ""))
        let message = UserMessages.text(for: LLMError.noModelSelected, provider: .lmStudio)
        #expect(h.notifier.messages == [message])
        #expect(h.preparer.models.isEmpty)
        #expect(h.provider.calls == 0)
        #expect(h.provider.listCalls == 0)
        #expect(h.events.seen == [.started, .failed(message: message)])
    }

    @Test func customWithoutModelSendsEmptyModel() async {
        let h = Harness()
        await h.runner.run(action(.custom, model: ""))
        #expect(h.provider.requests.map(\.model) == [""])
        #expect(h.provider.listCalls == 0)
        #expect(h.remembered.entries.isEmpty)
        #expect(h.events.seen == [.started, .succeeded])
    }

    @Test func lmStudioPreparesSavedDefault() async {
        let h = Harness(defaultModels: [.lmStudio: "local/model"])
        await h.runner.run(action(.lmStudio, model: ""))
        #expect(h.preparer.models == ["local/model"])
        #expect(h.provider.requests.map(\.model) == ["local/model"])
    }
}
