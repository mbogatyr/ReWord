import Foundation
import Testing
@testable import ReWordKit

@MainActor
final class FakeBridge: TextBridging {
    var selection: CapturedSelection?
    var focusUnchanged = true
    var replaced: [String] = []
    var copied: [String] = []
    var replaceError: Error?

    func captureSelection() async -> CapturedSelection? { selection }
    func isFocusUnchanged(since: CapturedSelection) -> Bool { focusUnchanged }
    func replaceSelection(with text: String, in selection: CapturedSelection) async throws {
        if let replaceError { throw replaceError }
        replaced.append(text)
    }
    func copyToClipboard(_ text: String) { copied.append(text) }
}

@MainActor
final class FakeNotifier: UserNotifying {
    var messages: [String] = []
    func notify(_ body: String) { messages.append(body) }
}

@MainActor
final class FakeConfirmer: LongTextConfirming {
    var answer = true
    var calls = 0
    func confirmLongText(count: Int, returnFocusTo pid: pid_t) async -> Bool { calls += 1; return answer }
}

final class FakePreparer: LocalModelPreparing, @unchecked Sendable {
    private let lock = NSLock()
    private var _models: [String] = []
    var models: [String] { lock.withLock { _models } }
    var error: Error?
    var delay: Duration?
    var announceLoading = false

    func prepare(model: String, onLoadingStarted: @escaping @Sendable () async -> Void) async throws {
        lock.withLock { _models.append(model) }
        if announceLoading { await onLoadingStarted() }
        if let delay { try await Task.sleep(for: delay) }
        if let error { throw error }
    }
}

final class FakeProvider: LLMProvider, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls = 0
    var calls: Int { lock.withLock { _calls } }
    var result: Result<String, Error> = .success("ok")
    var delay: Duration?

    func complete(_ request: CompletionRequest) async throws -> String {
        lock.withLock { _calls += 1 }
        if let delay { try await Task.sleep(for: delay) }
        return try result.get()
    }
    func listModels() async throws -> [String] { [] }
}

@MainActor
struct Harness {
    let bridge = FakeBridge()
    let notifier = FakeNotifier()
    let confirmer = FakeConfirmer()
    let preparer = FakePreparer()
    let provider = FakeProvider()
    let history = HistoryBox()
    let states = StateBox()
    let runner: ActionRunner

    @MainActor final class HistoryBox { var entries: [HistoryEntry] = [] }
    @MainActor final class StateBox { var seen: [RunnerState] = [] }

    init(threshold: Int = 20_000, text: String = "Привет", bundleID: String? = "com.example.app", provider result: String = "ok") {
        bridge.selection = CapturedSelection(text: text, pid: 1, bundleID: bundleID)
        provider.result = .success(result)
        let provider = self.provider
        let history = self.history
        runner = ActionRunner(
            bridge: bridge, notifier: notifier, confirmer: confirmer, localModels: preparer,
            makeProvider: { _ in provider },
            settings: { AppSettings(longTextThreshold: threshold) },
            record: { history.entries.append($0) })
        let states = self.states
        runner.onStateChange = { states.seen.append($0) }
    }

    func settle() async {
        for _ in 0..<500 {
            if runner.state == .idle { try? await Task.sleep(for: .milliseconds(5)); if runner.state == .idle { return } }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }
}

private func action(_ provider: ProviderKind = .anthropic, model: String = "m") -> Action {
    Action(name: "Test", instruction: "Fix", provider: provider, model: model)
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

    @Test func longTextDeclinedSkipsProvider() async {
        let h = Harness(threshold: 5, text: "123456")
        h.confirmer.answer = false
        await h.runner.run(action())
        #expect(h.confirmer.calls == 1)
        #expect(h.provider.calls == 0)
        #expect(h.notifier.messages.isEmpty)
        #expect(h.runner.state == .idle)
    }

    @Test func focusChangedSavesToHistoryOnly() async {
        let h = Harness()
        h.bridge.focusUnchanged = false
        await h.runner.run(action())
        #expect(h.bridge.replaced.isEmpty)
        #expect(h.history.entries.map(\.outcome) == [.savedOnly])
        #expect(h.notifier.messages == [UserMessages.savedToHistory])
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
        h.provider.result = .failure(LLMError.unauthorized)
        await h.runner.run(action())
        #expect(h.bridge.replaced.isEmpty)
        #expect(h.history.entries.isEmpty)
        #expect(h.notifier.messages == [UserMessages.text(for: LLMError.unauthorized, provider: .anthropic)])
    }

    @Test func emptyResultIsError() async {
        let h = Harness(provider: "   ")
        await h.runner.run(action())
        #expect(h.bridge.replaced.isEmpty)
        #expect(h.history.entries.isEmpty)
        #expect(h.notifier.messages == [UserMessages.text(for: LLMError.emptyResponse, provider: .anthropic)])
    }

    @Test func lmStudioPreparesModelFirst() async {
        let h = Harness()
        h.preparer.announceLoading = true
        await h.runner.run(action(.lmStudio, model: "google/gemma-4-e4b"))
        #expect(h.preparer.models == ["google/gemma-4-e4b"])
        #expect(h.provider.calls == 1)
        #expect(h.states.seen.contains { if case .loadingModel(_, "google/gemma-4-e4b") = $0 { true } else { false } })
        #expect(h.states.seen.last == .idle)

        let cloud = Harness()
        await cloud.runner.run(action(.openAI))
        #expect(cloud.preparer.models.isEmpty)
    }

    @Test func lmStudioErrorNotifies() async {
        let h = Harness()
        h.preparer.error = LMStudioError.modelNotDownloaded("x")
        await h.runner.run(action(.lmStudio, model: "x"))
        #expect(h.provider.calls == 0)
        #expect(h.notifier.messages == ["Модель x не скачана в LM Studio."])
    }

    @Test func cancelDuringPrepareIsSilentEvenWhenPrepareThrowsOtherError() async {
        let h = Harness()
        h.preparer.delay = .milliseconds(100)
        h.preparer.error = LMStudioError.commandFailed("killed")
        h.runner.trigger(action(.lmStudio, model: "x"))
        try? await Task.sleep(for: .milliseconds(20))
        h.runner.cancel()
        await h.settle()
        try? await Task.sleep(for: .milliseconds(150))
        #expect(h.notifier.messages.isEmpty)
        #expect(h.history.entries.isEmpty)
        #expect(h.provider.calls == 0)
        #expect(h.runner.state == .idle)
    }

    @Test func sameTriggerCancels() async {
        let h = Harness()
        h.provider.delay = .milliseconds(200)
        let a = action()
        h.runner.trigger(a)
        try? await Task.sleep(for: .milliseconds(30))
        #expect(h.runner.state == .working(actionID: a.id))
        h.runner.trigger(a)
        await h.settle()
        try? await Task.sleep(for: .milliseconds(250))
        #expect(h.bridge.replaced.isEmpty)
        #expect(h.notifier.messages.isEmpty)
        #expect(h.history.entries.isEmpty)
        #expect(h.runner.state == .idle)
    }

    @Test func otherTriggerWhileBusyIsIgnored() async {
        let h = Harness()
        h.provider.delay = .milliseconds(100)
        h.runner.trigger(action())
        try? await Task.sleep(for: .milliseconds(20))
        h.runner.trigger(action())
        await h.settle()
        #expect(h.provider.calls == 1)
        #expect(h.bridge.replaced.count == 1)
    }

    @Test func triggerAfterCancelWorksImmediately() async {
        let h = Harness(provider: "fresh")
        h.provider.delay = .milliseconds(150)
        let a = action()
        h.runner.trigger(a)
        try? await Task.sleep(for: .milliseconds(20))
        h.runner.cancel()
        #expect(h.runner.state == .idle)
        h.runner.trigger(a)
        await h.settle()
        try? await Task.sleep(for: .milliseconds(200))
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
        #expect(UserMessages.text(for: LMStudioError.commandFailed("boom"), provider: .lmStudio) == "Ошибка LM Studio: boom")
        #expect(UserMessages.text(for: LMStudioError.serverStartFailed("d"), provider: .lmStudio) == "Не удалось запустить сервер LM Studio: d")
        #expect(UserMessages.text(for: LMStudioError.loadFailed(model: "m", details: "d"), provider: .lmStudio) == "LM Studio не загрузил m: d")
        #expect(UserMessages.text(for: LMStudioError.cliNotFound("/p"), provider: .lmStudio) == "Не найдена утилита lms: /p")
        #expect(UserMessages.text(for: LLMError.http(status: 500, message: "x"), provider: .openAI) == "OpenAI вернул ошибку 500: x")
    }
}
