import Foundation

public struct AnthropicProvider: LLMProvider {
    let baseURL: URL
    let apiKey: String
    let timeout: TimeInterval
    let http: HTTPClient

    public init(baseURL: URL, apiKey: String, timeout: TimeInterval, http: HTTPClient) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.timeout = timeout
        self.http = http
    }

    public func complete(_ request: CompletionRequest) async throws -> String {
        var payload: [String: Any] = [
            "model": request.model,
            "max_tokens": 8192,
            "system": request.system,
            "messages": [["role": "user", "content": request.user]],
        ]
        if let t = request.temperature { payload["temperature"] = t }

        var req = makeRequest(path: "messages", method: "POST")
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let data = try await http.perform(req)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let content = obj["content"] as? [[String: Any]]
        else { throw decodingError(data) }
        let stop = obj["stop_reason"] as? String
        if stop == "max_tokens" { throw LLMError.truncated }
        let text = content
            .filter { $0["type"] as? String == "text" }
            .compactMap { $0["text"] as? String }
            .joined()
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw LLMError.emptyResponse(reason: clippedDetail(stop == "end_turn" ? nil : stop)) }
        return text
    }

    public func listModels() async throws -> [ModelInfo] {
        let data = try await http.perform(makeRequest(path: "models", method: "GET", query: [URLQueryItem(name: "limit", value: "1000")]))
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = obj["data"] as? [[String: Any]]
        else { throw decodingError(data) }
        return items.compactMap { item -> ModelInfo? in
            guard let id = item["id"] as? String else { return nil }
            return ModelInfo(id: id, created: (item["created_at"] as? String).flatMap(Self.parseDate))
        }.sorted { $0.id < $1.id }
    }

    private static func parseDate(_ s: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = fractional.date(from: s) { return d }
        return ISO8601DateFormatter().date(from: s)
    }

    private func makeRequest(path: String, method: String, query: [URLQueryItem] = []) -> URLRequest {
        var url = baseURL.appendingPathComponent(path)
        if !query.isEmpty { url.append(queryItems: query) }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = timeout
        req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        return req
    }
}
