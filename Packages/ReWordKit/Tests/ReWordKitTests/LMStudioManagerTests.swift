import Foundation
import Testing
@testable import ReWordKit

private func fixture(_ name: String) throws -> String {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try String(contentsOf: url, encoding: .utf8)
}

private let base = URL(string: "http://localhost:1234/v1")!

private func ok() -> MockHTTPClient { MockHTTPClient(responses: [(200, Data("{}".utf8))]) }

private func manager(_ runner: MockCommandRunner, _ http: MockHTTPClient,
                     poll: Duration = .milliseconds(1), timeout: Duration = .milliseconds(50)) -> LMStudioManager {
    LMStudioManager(lmsPath: "~/.lmstudio/bin/lms", baseURL: base, idleMinutes: 15,
                    runner: runner, http: http, pollInterval: poll, startTimeout: timeout)
}

private func ps(_ items: [(String, String)]) -> CommandResult {
    let body = items.map { "{\"identifier\":\"\($0.0)\",\"modelKey\":\"\($0.1)\"}" }.joined(separator: ",")
    return CommandResult(status: 0, stdout: "[\(body)]")
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var v = false
    var value: Bool { lock.withLock { v } }
    func set() { lock.withLock { v = true } }
}

@Test func parsesDownloadedLLMsOnly() async throws {
    let runner = MockCommandRunner([["ls"]: [CommandResult(status: 0, stdout: try fixture("lms-ls"))]])
    let models = try await manager(runner, ok()).downloadedModels()
    #expect(models.contains(LMModel(modelKey: "google/gemma-4-e4b", displayName: "Gemma 4 E4B")))
    #expect(!models.contains { $0.modelKey.contains("embed") })
    #expect(runner.calls == [["ls", "--json"]])
}

@Test func parsesLoadedModelsFromRealFixture() async throws {
    let runner = MockCommandRunner([["ps"]: [CommandResult(status: 0, stdout: try fixture("lms-ps"))]])
    let loaded = try await manager(runner, ok()).loadedModels()
    #expect(loaded == [LMLoadedModel(identifier: "google/gemma-4-e4b", modelKey: "google/gemma-4-e4b")])
}

@Test func isServerRunningUsesModelsEndpointWithShortTimeout() async {
    let http = ok()
    #expect(await manager(MockCommandRunner(), http).isServerRunning())
    #expect(http.requests.first?.url?.absoluteString == "http://localhost:1234/v1/models")
    #expect(http.requests.first?.timeoutInterval == 2)
    let bad = MockHTTPClient(responses: [(500, Data())])
    #expect(await manager(MockCommandRunner(), bad).isServerRunning() == false)
}

@Test func prepareSkipsWhenAlreadyLoaded() async throws {
    let runner = MockCommandRunner([["ps"]: [ps([("google/gemma-4-e4b", "google/gemma-4-e4b")])]])
    let flag = Flag()
    try await manager(runner, ok()).prepare(model: "google/gemma-4-e4b") { flag.set() }
    #expect(!runner.calls.contains { $0.first == "load" })
    #expect(!flag.value)
}

@Test func prepareStartsServerWhenDown() async throws {
    let http = MockHTTPClient(replies: [.failure(URLError(.cannotConnectToHost)), .response(status: 200, body: Data())])
    let runner = MockCommandRunner([["ps"]: [ps([("m", "m")])]])
    let starting = Flag()
    try await manager(runner, http).prepare(model: "m", onServerStarting: { starting.set() }, onLoadingStarted: {})
    #expect(runner.calls.first == ["server", "start"])
    #expect(starting.value)
}

@Test func runningServerIsNotAnnounced() async throws {
    let runner = MockCommandRunner([["ps"]: [ps([("m", "m")])]])
    let starting = Flag()
    try await manager(runner, ok()).prepare(model: "m", onServerStarting: { starting.set() }, onLoadingStarted: {})
    #expect(!starting.value)
}

@Test func startServerFailsWhenNeverResponds() async {
    let http = MockHTTPClient(error: URLError(.cannotConnectToHost))
    let runner = MockCommandRunner([["server", "start"]: [CommandResult(status: 0, stderr: "boom")]])
    await #expect(throws: LMStudioError.serverStartFailed("boom")) {
        try await manager(runner, http).startServer()
    }
}

@Test func startServerFailsOnNonZeroExit() async {
    let runner = MockCommandRunner([["server", "start"]: [CommandResult(status: 1, stderr: "nope")]])
    await #expect(throws: LMStudioError.serverStartFailed("nope")) {
        try await manager(runner, MockHTTPClient()).startServer()
    }
}

@Test func prepareUnloadsOnlyOwnedModel() async throws {
    let runner = MockCommandRunner()
    runner.set(["ls"], CommandResult(status: 0, stdout: try fixture("lms-ls")))
    runner.set(["ps"],
               ps([]),
               ps([("other", "other"), ("google/gemma-4-12b", "google/gemma-4-12b")]))
    let http = MockHTTPClient(replies: [.response(status: 200, body: Data()), .response(status: 200, body: Data())])
    let m = manager(runner, http)
    try await m.prepare(model: "google/gemma-4-12b") {}
    try await m.prepare(model: "google/gemma-4-e4b") {}
    let calls = runner.calls
    #expect(calls.contains(["unload", "google/gemma-4-12b"]))
    #expect(!calls.contains(["unload", "other"]))
    #expect(calls.last == ["load", "google/gemma-4-e4b", "--identifier", "google/gemma-4-e4b", "-y", "--ttl", "900"])
}

@Test func prepareCallsOnLoadingStartedBeforeLoad() async throws {
    let runner = MockCommandRunner()
    runner.set(["ls"], CommandResult(status: 0, stdout: try fixture("lms-ls")))
    runner.set(["ps"], ps([]))
    let flag = Flag()
    try await manager(runner, ok()).prepare(model: "google/gemma-4-e4b") { flag.set() }
    #expect(flag.value)
}

@Test func manualLoadHasNoTTLAndIsNotOwned() async throws {
    let runner = MockCommandRunner()
    runner.set(["ls"], CommandResult(status: 0, stdout: try fixture("lms-ls")))
    runner.set(["ps"], ps([("google/gemma-4-12b", "google/gemma-4-12b")]))
    let http = MockHTTPClient(replies: [.response(status: 200, body: Data())])
    let m = manager(runner, http)
    try await m.load("google/gemma-4-12b", auto: false)
    #expect(runner.calls[0] == ["load", "google/gemma-4-12b", "--identifier", "google/gemma-4-12b", "-y"])
    try await m.prepare(model: "google/gemma-4-e4b") {}
    #expect(!runner.calls.contains { $0.first == "unload" })
}

@Test func unloadRemovesOwnership() async throws {
    let runner = MockCommandRunner()
    runner.set(["ls"], CommandResult(status: 0, stdout: try fixture("lms-ls")))
    runner.set(["ps"], ps([("google/gemma-4-12b", "google/gemma-4-12b")]))
    let http = MockHTTPClient(replies: [.response(status: 200, body: Data())])
    let m = manager(runner, http)
    try await m.load("google/gemma-4-12b", auto: true)
    try await m.unload("google/gemma-4-12b")
    let before = runner.calls.count
    try await m.prepare(model: "google/gemma-4-e4b") {}
    #expect(!runner.calls[before...].contains { $0.first == "unload" })
}

@Test func updateAffectsSubsequentLoads() async throws {
    let runner = MockCommandRunner()
    let m = manager(runner, ok())
    await m.update(lmsPath: "/opt/lms", idleMinutes: 5)
    try await m.load("x", auto: true)
    #expect(runner.calls.last?.suffix(2) == ["--ttl", "300"])
}

@Test func zeroIdleMinutesLoadsWithoutTTL() async throws {
    let runner = MockCommandRunner()
    let m = manager(runner, ok())
    await m.update(lmsPath: "/opt/lms", idleMinutes: 0)
    try await m.load("x", auto: true)
    #expect(runner.calls.last == ["load", "x", "--identifier", "x", "-y"])
}

@Test func updateBaseURLAffectsServerCheck() async {
    let http = ok()
    let m = manager(MockCommandRunner(), http)
    await m.update(lmsPath: "~/.lmstudio/bin/lms", idleMinutes: 15, baseURL: URL(string: "http://localhost:9999/v1")!)
    _ = await m.isServerRunning()
    #expect(http.requests.first?.url?.absoluteString == "http://localhost:9999/v1/models")
}

@Test func unknownModelThrows() async throws {
    let runner = MockCommandRunner()
    runner.set(["ls"], CommandResult(status: 0, stdout: try fixture("lms-ls")))
    runner.set(["ps"], ps([]))
    await #expect(throws: LMStudioError.modelNotDownloaded("nope")) {
        try await manager(runner, ok()).prepare(model: "nope") {}
    }
    #expect(!runner.calls.contains { $0.first == "load" })
}

@Test func loadFailureSurfacesStderr() async {
    let runner = MockCommandRunner([["load"]: [CommandResult(status: 1, stderr: "OOM")]])
    await #expect(throws: LMStudioError.loadFailed(model: "m", details: "OOM")) {
        try await manager(runner, ok()).load("m", auto: true)
    }
}

@Test func missingCLIThrows() async {
    let m = LMStudioManager(lmsPath: "/nonexistent/lms", baseURL: base, idleMinutes: 15,
                            runner: ProcessCommandRunner(), http: ok())
    await #expect(throws: LMStudioError.cliNotFound("/nonexistent/lms")) {
        try await m.downloadedModels()
    }
}

@Test func processRunnerCapturesOutputAndStatus() async throws {
    let r = try await ProcessCommandRunner().run(URL(fileURLWithPath: "/bin/sh"),
                                                 ["-c", "echo out; echo err 1>&2; exit 3"])
    #expect(r == CommandResult(status: 3, stdout: "out\n", stderr: "err\n"))
}

@Test func processRunnerHandlesLargeOutput() async throws {
    let r = try await ProcessCommandRunner().run(URL(fileURLWithPath: "/bin/sh"),
                                                 ["-c", "yes x | head -c 500000; yes y | head -c 500000 1>&2"])
    #expect(r.stdout.count == 500000)
    #expect(r.stderr.count == 500000)
}

@Test func processRunnerCancellationTerminates() async throws {
    let start = ContinuousClock.now
    let task = Task { try await ProcessCommandRunner().run(URL(fileURLWithPath: "/bin/sleep"), ["30"]) }
    try await Task.sleep(for: .milliseconds(200))
    task.cancel()
    _ = try? await task.value
    #expect(ContinuousClock.now - start < .seconds(10))
}

@Test func processRunnerIgnoresDaemonHoldingPipes() async throws {
    let start = ContinuousClock.now
    let r = try await ProcessCommandRunner().run(URL(fileURLWithPath: "/bin/sh"),
                                                 ["-c", "sleep 30 & echo hi"])
    #expect(r.stdout == "hi\n")
    #expect(ContinuousClock.now - start < .seconds(5))
}

@Test func processRunnerTimeoutTerminates() async {
    let start = ContinuousClock.now
    await #expect(throws: LMStudioError.self) {
        _ = try await ProcessCommandRunner().run(URL(fileURLWithPath: "/bin/sleep"), ["30"],
                                                 timeout: .milliseconds(200))
    }
    #expect(ContinuousClock.now - start < .seconds(5))
}

@Test func timeoutsArePassedToRunner() async throws {
    let runner = MockCommandRunner()
    runner.set(["ls"], CommandResult(status: 0, stdout: "[]"))
    let m = manager(runner, ok())
    _ = try await m.downloadedModels()
    try await m.load("x", auto: true)
    try await m.startServer()
    #expect(runner.timeouts == [.seconds(10), nil, .seconds(20)])
}

@Test func startServerDetailsFallBack() async {
    let r1 = MockCommandRunner([["server", "start"]: [CommandResult(status: 1, stdout: "from stdout", stderr: "")]])
    await #expect(throws: LMStudioError.serverStartFailed("from stdout")) {
        try await manager(r1, MockHTTPClient()).startServer()
    }
    let r2 = MockCommandRunner([["server", "start"]: [CommandResult(status: 0)]])
    await #expect(throws: LMStudioError.serverStartFailed(L10n.string("сервер не ответил за 15 с"))) {
        try await manager(r2, MockHTTPClient(error: URLError(.cannotConnectToHost))).startServer()
    }
}

@Test func prepareDropsStaleOwnership() async throws {
    let runner = MockCommandRunner()
    runner.set(["ls"], CommandResult(status: 0, stdout: try fixture("lms-ls")))
    // 1st prepare: nothing loaded -> owns 12b. TTL expires; user then loads 12b by hand.
    runner.set(["ps"], ps([]), ps([]), ps([("google/gemma-4-12b", "google/gemma-4-12b")]))
    let http = MockHTTPClient(replies: [.response(status: 200, body: Data()), .response(status: 200, body: Data()), .response(status: 200, body: Data())])
    let m = manager(runner, http)
    try await m.prepare(model: "google/gemma-4-12b") {}
    // second prepare sees empty ps (expired) -> prunes ownership
    try await m.prepare(model: "google/gemma-4-e4b") {}
    let before = runner.calls.count
    try await m.prepare(model: "google/gemma-4-e4b") {} // ps now shows 12b only (user's); e4b not loaded
    #expect(!runner.calls[before...].contains { $0.first == "unload" })
}

// MARK: Passive status (no `lms` — the CLI wakes the LM Studio service)

private func reply(_ body: String, status: Int = 200) -> MockHTTPClient.Reply {
    .response(status: status, body: Data(body.utf8))
}

@Test func loadedModelsViaRESTParsesLoadedEntriesOnly() async throws {
    let runner = MockCommandRunner()
    let http = MockHTTPClient(replies: [reply(try fixture("lms-api-v0-models"))])
    let loaded = try await manager(runner, http).loadedModelsViaREST()
    #expect(loaded == [LMLoadedModel(identifier: "google/gemma-4-e4b", modelKey: "google/gemma-4-e4b")])
    #expect(http.requests.map { $0.url?.absoluteString } == ["http://localhost:1234/api/v0/models"])
    #expect(http.requests.first?.timeoutInterval == 2)
    #expect(runner.calls.isEmpty)
}

@Test func loadedModelsViaRESTSkipsMalformedEntries() async throws {
    let body = #"{"data":[{"id":"a","state":"loaded"},{"state":"loaded"},{"id":"b"},"x",{"id":"c","state":"not-loaded"},{"id":"d","state":"LOADED"}]}"#
    let loaded = try await manager(MockCommandRunner(), MockHTTPClient(replies: [reply(body)])).loadedModelsViaREST()
    #expect(loaded.map(\.identifier) == ["a", "d"])
}

@Test func loadedModelsViaRESTThrowsOnUnexpectedShape() async {
    await #expect(throws: (any Error).self) {
        try await manager(MockCommandRunner(), MockHTTPClient(replies: [reply(#"{"nope":1}"#)])).loadedModelsViaREST()
    }
    await #expect(throws: (any Error).self) {
        try await manager(MockCommandRunner(), MockHTTPClient(replies: [reply("Not Found", status: 404)])).loadedModelsViaREST()
    }
}

@Test func restURLIsDerivedFromBaseURL() async throws {
    for (configured, expected) in [("http://127.0.0.1:9999/v1/", "http://127.0.0.1:9999/api/v0/models"),
                                   ("http://host:1234", "http://host:1234/api/v0/models")] {
        let http = MockHTTPClient(replies: [reply(#"{"data":[]}"#)])
        let m = manager(MockCommandRunner(), http)
        await m.update(lmsPath: "lms", idleMinutes: 15, baseURL: URL(string: configured)!)
        _ = try await m.loadedModelsViaREST()
        #expect(http.requests.first?.url?.absoluteString == expected)
    }
}

@Test func passiveStatusWithServerDownMakesNoCLIOrRESTCalls() async {
    let runner = MockCommandRunner()
    let http = MockHTTPClient(error: URLError(.cannotConnectToHost))
    let status = await manager(runner, http).passiveStatus()
    #expect(status == LMStudioStatus(serverRunning: false, loaded: []))
    #expect(http.requests.count == 1)
    #expect(runner.calls.isEmpty)
}

@Test func passiveStatusWithServerUpUsesRESTNotCLI() async throws {
    let runner = MockCommandRunner()
    let http = MockHTTPClient(replies: [reply("{}"), reply(try fixture("lms-api-v0-models"))])
    let status = await manager(runner, http).passiveStatus()
    #expect(status == LMStudioStatus(serverRunning: true,
                                     loaded: [LMLoadedModel(identifier: "google/gemma-4-e4b", modelKey: "google/gemma-4-e4b")]))
    #expect(runner.calls.isEmpty)
}

@Test func passiveStatusLeavesLoadedUnknownWhenRESTFails() async {
    let runner = MockCommandRunner()
    let http = MockHTTPClient(replies: [reply("{}"), reply("", status: 404)])
    let status = await manager(runner, http).passiveStatus()
    #expect(status == LMStudioStatus(serverRunning: true, loaded: nil))
    #expect(runner.calls.isEmpty)
}

@Test func currentLoadedModelsPrefersRESTWhenServerIsUp() async throws {
    let runner = MockCommandRunner([["ps"]: [ps([("x", "x")])]])
    let http = MockHTTPClient(replies: [reply("{}"), reply(#"{"data":[{"id":"r","state":"loaded"}]}"#)])
    #expect(try await manager(runner, http).currentLoadedModels().map(\.identifier) == ["r"])
    #expect(runner.calls.isEmpty)
}

@Test func currentLoadedModelsFallsBackToCLI() async throws {
    let runner = MockCommandRunner([["ps"]: [ps([("x", "x")])]])
    let upButRESTFails = MockHTTPClient(replies: [reply("{}"), reply("", status: 404)])
    #expect(try await manager(runner, upButRESTFails).currentLoadedModels().map(\.identifier) == ["x"])
    let down = MockHTTPClient(error: URLError(.cannotConnectToHost))
    #expect(try await manager(runner, down).currentLoadedModels().map(\.identifier) == ["x"])
    #expect(runner.calls == [["ps", "--json"], ["ps", "--json"]])
}

@Test func serverNotRunningMessage() {
    #expect(UserMessages.text(for: LMStudioError.serverNotRunning, provider: .lmStudio) == L10n.string("Сервер LM Studio не запущен"))
}
