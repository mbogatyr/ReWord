import Foundation

public struct LMModel: Equatable, Sendable {
    public var modelKey: String
    public var displayName: String

    public init(modelKey: String, displayName: String) {
        self.modelKey = modelKey
        self.displayName = displayName
    }
}

public struct LMLoadedModel: Equatable, Sendable {
    public var identifier: String
    public var modelKey: String

    public init(identifier: String, modelKey: String) {
        self.identifier = identifier
        self.modelKey = modelKey
    }
}

/// Server state read without the `lms` CLI.
public struct LMStudioStatus: Equatable, Sendable {
    public var serverRunning: Bool
    /// nil when the server answered but its model list couldn't be read.
    public var loaded: [LMLoadedModel]?

    public init(serverRunning: Bool, loaded: [LMLoadedModel]?) {
        self.serverRunning = serverRunning
        self.loaded = loaded
    }
}

public enum LMStudioError: Error, Equatable {
    case serverNotRunning
    case cliNotFound(String)
    case serverStartFailed(String)
    case modelNotDownloaded(String)
    case loadFailed(model: String, details: String)
    case commandFailed(String)
}

public protocol LocalModelPreparing: Sendable {
    /// `onServerStarting`: the server is down and is being started (this can take seconds).
    /// `onLoadingStarted`: the model is about to be loaded.
    func prepare(model: String,
                 onServerStarting: @escaping @Sendable () async -> Void,
                 onLoadingStarted: @escaping @Sendable () async -> Void) async throws
}

extension LocalModelPreparing {
    public func prepare(model: String, onLoadingStarted: @escaping @Sendable () async -> Void) async throws {
        try await prepare(model: model, onServerStarting: {}, onLoadingStarted: onLoadingStarted)
    }
}

public actor LMStudioManager: LocalModelPreparing {
    private var lmsPath: String
    private var baseURL: URL
    private var idleMinutes: Int
    private let runner: CommandRunner
    private let http: HTTPClient
    private let pollInterval: Duration
    private let startTimeout: Duration
    private var ownedIdentifiers: Set<String> = []

    public init(lmsPath: String, baseURL: URL, idleMinutes: Int,
                runner: CommandRunner, http: HTTPClient,
                pollInterval: Duration = .milliseconds(500),
                startTimeout: Duration = .seconds(15)) {
        self.lmsPath = lmsPath
        self.baseURL = baseURL
        self.idleMinutes = idleMinutes
        self.runner = runner
        self.http = http
        self.pollInterval = pollInterval
        self.startTimeout = startTimeout
    }

    /// Affects subsequent operations only.
    public func update(lmsPath: String, idleMinutes: Int, baseURL: URL? = nil) {
        self.lmsPath = lmsPath
        self.idleMinutes = idleMinutes
        if let baseURL { self.baseURL = baseURL }
    }

    private var executable: URL {
        URL(fileURLWithPath: (lmsPath as NSString).expandingTildeInPath)
    }

    // MARK: Server

    public func isServerRunning() async -> Bool {
        var request = URLRequest(url: baseURL.appendingPathComponent("models"))
        request.httpMethod = "GET"
        request.timeoutInterval = 2
        guard let (_, response) = try? await http.send(request) else { return false }
        return (200..<300).contains(response.statusCode)
    }

    public func startServer() async throws {
        let result: CommandResult
        do {
            result = try await runner.run(executable, ["server", "start"], timeout: .seconds(20))
        } catch LMStudioError.commandFailed(let details) {
            throw LMStudioError.serverStartFailed(details)
        }
        let details = Self.firstNonEmpty(result.stderr, result.stdout) ?? L10n.string("сервер не ответил за 15 с")
        guard result.status == 0 else {
            throw LMStudioError.serverStartFailed(details)
        }
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: startTimeout)
        while true {
            if await isServerRunning() { return }
            if clock.now >= deadline { break }
            try await Task.sleep(for: pollInterval)
        }
        throw LMStudioError.serverStartFailed(details)
    }

    private static func firstNonEmpty(_ values: String...) -> String? {
        values.first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    public func stopServer() async throws {
        let result = try await runner.run(executable, ["server", "stop"], timeout: .seconds(10))
        guard result.status == 0 else { throw LMStudioError.commandFailed(result.stderr) }
    }

    // MARK: Models

    private struct LSEntry: Decodable {
        var type: String
        var modelKey: String
        var displayName: String?
    }

    private struct PSEntry: Decodable {
        var identifier: String
        var modelKey: String
    }

    public func downloadedModels() async throws -> [LMModel] {
        let result = try await runner.run(executable, ["ls", "--json"], timeout: .seconds(10))
        guard result.status == 0 else { throw LMStudioError.commandFailed(result.stderr) }
        do {
            let entries = try JSONDecoder().decode([LSEntry].self, from: Data(result.stdout.utf8))
            return entries.filter { $0.type == "llm" }
                .map { LMModel(modelKey: $0.modelKey, displayName: $0.displayName ?? $0.modelKey) }
        } catch {
            throw LMStudioError.commandFailed(L10n.string("Не удалось разобрать вывод lms ls"))
        }
    }

    // MARK: Without the CLI
    //
    // Every `lms` invocation wakes the LM Studio background service, so background refreshes use
    // HTTP only; `lms` runs solely for explicit user actions and `prepare`.

    /// Running state and loaded models over HTTP: never runs `lms`, never starts anything.
    public func passiveStatus() async -> LMStudioStatus {
        guard await isServerRunning() else { return LMStudioStatus(serverRunning: false, loaded: []) }
        return LMStudioStatus(serverRunning: true, loaded: try? await loadedModelsViaREST())
    }

    /// Loaded models from LM Studio's REST API (`GET {root}/api/v0/models`, entries with `state == "loaded"`).
    public func loadedModelsViaREST() async throws -> [LMLoadedModel] {
        var root = baseURL
        if root.lastPathComponent == "v1" { root = root.deletingLastPathComponent() }
        var request = URLRequest(url: root.appendingPathComponent("api/v0/models"))
        request.httpMethod = "GET"
        request.timeoutInterval = 2
        let data = try await http.perform(request)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = obj["data"] as? [Any]
        else { throw LMStudioError.commandFailed(L10n.string("Не удалось разобрать ответ сервера LM Studio")) }
        return items.compactMap { item in
            guard let entry = item as? [String: Any], let id = entry["id"] as? String,
                  (entry["state"] as? String)?.lowercased() == "loaded" else { return nil }
            return LMLoadedModel(identifier: id, modelKey: id)
        }
    }

    /// For explicit refreshes: REST when the server is up, otherwise (or if that fails) `lms ps`.
    public func currentLoadedModels() async throws -> [LMLoadedModel] {
        if await isServerRunning(), let loaded = try? await loadedModelsViaREST() { return loaded }
        return try await loadedModels()
    }

    // MARK: With the CLI

    public func loadedModels() async throws -> [LMLoadedModel] {
        let result = try await runner.run(executable, ["ps", "--json"], timeout: .seconds(10))
        guard result.status == 0 else { throw LMStudioError.commandFailed(result.stderr) }
        do {
            let entries = try JSONDecoder().decode([PSEntry].self, from: Data(result.stdout.utf8))
            return entries.map { LMLoadedModel(identifier: $0.identifier, modelKey: $0.modelKey) }
        } catch {
            throw LMStudioError.commandFailed(L10n.string("Не удалось разобрать вывод lms ps"))
        }
    }

    public func load(_ modelKey: String, auto: Bool) async throws {
        var args = ["load", modelKey, "--identifier", modelKey, "-y"]
        // idleMinutes 0 = never unload: no TTL, the model stays until ReWord or the user unloads it.
        if auto, idleMinutes > 0 { args += ["--ttl", String(idleMinutes * 60)] }
        let result = try await runner.run(executable, args, timeout: nil)
        guard result.status == 0 else {
            throw LMStudioError.loadFailed(model: modelKey, details: result.stderr)
        }
        if auto { ownedIdentifiers.insert(modelKey) }
    }

    public func unload(_ identifier: String) async throws {
        let result = try await runner.run(executable, ["unload", identifier], timeout: .seconds(10))
        guard result.status == 0 else { throw LMStudioError.commandFailed(result.stderr) }
        ownedIdentifiers.remove(identifier)
    }

    // MARK: Prepare

    public func prepare(model: String,
                        onServerStarting: @escaping @Sendable () async -> Void,
                        onLoadingStarted: @escaping @Sendable () async -> Void) async throws {
        if !(await isServerRunning()) {
            await onServerStarting()
            try await startServer()
        }

        let loaded = try await loadedModels()
        if loaded.contains(where: { $0.identifier == model || $0.modelKey == model }) { return }

        let downloaded = try await downloadedModels()
        guard downloaded.contains(where: { $0.modelKey == model }) else {
            throw LMStudioError.modelNotDownloaded(model)
        }

        ownedIdentifiers.formIntersection(loaded.map(\.identifier))
        for item in loaded where ownedIdentifiers.contains(item.identifier) {
            try await unload(item.identifier)
        }
        await onLoadingStarted()
        try await load(model, auto: true)
    }
}
