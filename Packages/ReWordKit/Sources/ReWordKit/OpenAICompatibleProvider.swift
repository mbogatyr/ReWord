import Foundation

public struct OpenAICompatibleProvider: LLMProvider {
    let baseURL: URL
    let apiKey: String?
    let timeout: TimeInterval
    let http: HTTPClient

    public init(baseURL: URL, apiKey: String?, timeout: TimeInterval, http: HTTPClient) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.timeout = timeout
        self.http = http
    }

    public func complete(_ request: CompletionRequest) async throws -> String {
        var payload: [String: Any] = [
            "model": request.model,
            "messages": [
                ["role": "system", "content": request.system],
                ["role": "user", "content": request.user],
            ],
        ]
        if let t = request.temperature { payload["temperature"] = t }

        var req = makeRequest(path: "chat/completions", method: "POST")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let data = try await http.perform(req)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = obj["choices"] as? [[String: Any]],
              let first = choices.first
        else { throw decodingError(data) }
        // Routers (e.g. OpenRouter) report an upstream failure inside the choice of a 200 reply.
        if let failure = providerErrorMessage(in: first) { throw LLMError.decoding(detail: failure) }
        let finish = first["finish_reason"] as? String
        if finish == "length" { throw LLMError.truncated }
        guard let message = first["message"] as? [String: Any] else { throw decodingError(data) }
        guard let content = message["content"] as? String,
              !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            let reason = clippedDetail(message["refusal"] as? String) ?? clippedDetail(finish == "stop" ? nil : finish)
            throw LLMError.emptyResponse(reason: reason)
        }
        return content
    }

    public func listModels() async throws -> [ModelInfo] {
        let data = try await http.perform(makeRequest(path: "models", method: "GET"))
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = obj["data"] as? [[String: Any]]
        else { throw decodingError(data) }
        return items.compactMap { item -> ModelInfo? in
            guard let id = item["id"] as? String else { return nil }
            let created = (item["created"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
            return ModelInfo(id: id, created: created)
        }.sorted { $0.id < $1.id }
    }

    private func makeRequest(path: String, method: String) -> URLRequest {
        var req = URLRequest(url: baseURL.appendingPathComponent(path))
        req.httpMethod = method
        req.timeoutInterval = timeout
        if let key = apiKey, !key.isEmpty {
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        return req
    }
}
