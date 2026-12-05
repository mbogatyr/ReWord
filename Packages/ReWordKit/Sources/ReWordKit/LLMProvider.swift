import Foundation

public struct CompletionRequest: Sendable, Equatable {
    public var system: String
    public var user: String
    public var model: String
    public var temperature: Double?

    public init(system: String, user: String, model: String, temperature: Double? = nil) {
        self.system = system
        self.user = user
        self.model = model
        self.temperature = temperature
    }
}

public struct ModelInfo: Equatable, Sendable {
    public var id: String
    /// Creation date reported by the provider; nil when it reports none (Gemini).
    public var created: Date?

    public init(id: String, created: Date? = nil) {
        self.id = id
        self.created = created
    }
}

public protocol LLMProvider: Sendable {
    func complete(_ request: CompletionRequest) async throws -> String
    func listModels() async throws -> [ModelInfo]
}

public enum LLMError: Error, Equatable {
    case missingAPIKey
    case missingBaseURL
    /// `detail`: what the provider said (error message from the reply), if anything.
    case unauthorized(detail: String? = nil)
    case rateLimited(detail: String? = nil)
    case http(status: Int, message: String)
    case timeout
    case network(String)
    /// `reason`: why the model gave no text (finish/stop/block reason, refusal), if reported.
    case emptyResponse(reason: String? = nil)
    /// The model hit its output-token limit; the text is incomplete.
    case truncated
    /// `detail`: the provider's error message found in the unexpected reply, if any.
    case decoding(detail: String? = nil)
    /// No model in the action, none saved as the provider default, and none could be picked.
    case noModelSelected
    /// The API key exists in the Keychain but reading it was denied or cancelled.
    case keychainAccessDenied
}

/// Longest provider text kept for the user (notification, menu).
let providerDetailLimit = 300

/// Trims and caps a provider-supplied text; nil when nothing is left.
func clippedDetail(_ text: String?) -> String? {
    guard let t = text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
    return t.count > providerDetailLimit ? String(t.prefix(providerDetailLimit)) + "…" : t
}

/// The error message in a JSON reply: `{"error": {"message": …}}` or `{"error": "…"}`.
func providerErrorMessage(in body: Data) -> String? {
    guard let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return nil }
    return providerErrorMessage(in: obj)
}

func providerErrorMessage(in obj: [String: Any]) -> String? {
    if let err = obj["error"] as? [String: Any], let message = err["message"] as? String {
        return clippedDetail(message)
    }
    return clippedDetail(obj["error"] as? String)
}

/// A 2xx reply that isn't in the expected shape. Its detail is the provider's error message if it
/// sent one (some routers report failures inside a 200 reply) — never the reply itself: that is
/// the model's output, i.e. the rewritten selection, and notifications are kept on disk.
func decodingError(_ body: Data) -> LLMError {
    .decoding(detail: providerErrorMessage(in: body))
}

/// nil for 2xx; otherwise the mapped error, carrying the provider's message when there is one.
func mapHTTPStatus(_ status: Int, body: Data) -> LLMError? {
    if (200..<300).contains(status) { return nil }
    let message = providerErrorMessage(in: body)
    if status == 401 || status == 403 { return .unauthorized(detail: message) }
    if status == 429 { return .rateLimited(detail: message) }
    if let message { return .http(status: status, message: message) }
    let text = String(decoding: body, as: UTF8.self)
    return .http(status: status, message: String(text.prefix(200)))
}

/// Maps a transport-level error. Cancellation (CancellationError or URLError.cancelled)
/// is rethrown as CancellationError so a user cancel never becomes an error notification.
func mapTransportError(_ error: Error) throws -> LLMError {
    if let llm = error as? LLMError { return llm }
    if error is CancellationError { throw CancellationError() }
    if let url = error as? URLError {
        switch url.code {
        case .cancelled: throw CancellationError()
        case .timedOut: return .timeout
        default: return .network(url.localizedDescription)
        }
    }
    return .network(error.localizedDescription)
}

extension HTTPClient {
    /// Sends the request and returns the body of a 2xx reply. Transport errors and non-2xx
    /// statuses are mapped to `LLMError`; cancellation surfaces as `CancellationError`.
    func perform(_ req: URLRequest) async throws -> Data {
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await send(req)
        } catch {
            throw try mapTransportError(error)
        }
        if let err = mapHTTPStatus(response.statusCode, body: data) { throw err }
        return data
    }
}
