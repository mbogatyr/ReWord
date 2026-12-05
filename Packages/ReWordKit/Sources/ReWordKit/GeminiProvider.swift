import Foundation

public struct GeminiProvider: LLMProvider {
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
            "systemInstruction": ["parts": [["text": request.system]]],
            "contents": [["role": "user", "parts": [["text": request.user]]]],
        ]
        if let t = request.temperature { payload["generationConfig"] = ["temperature": t] }

        var req = makeRequest(path: "models/\(request.model):generateContent", method: "POST")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let data = try await http.perform(req)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw decodingError(data) }
        guard let candidates = obj["candidates"] as? [[String: Any]], let first = candidates.first else {
            // The prompt itself was blocked: no candidates, only the reason.
            if let feedback = obj["promptFeedback"] as? [String: Any],
               let block = clippedDetail(feedback["blockReason"] as? String) {
                throw LLMError.emptyResponse(reason: block)
            }
            throw decodingError(data)
        }
        let finish = first["finishReason"] as? String
        if finish == "MAX_TOKENS" { throw LLMError.truncated }
        let parts = (first["content"] as? [String: Any])?["parts"] as? [[String: Any]]
        let text = parts?.compactMap { $0["text"] as? String }.joined() ?? ""
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            // No parts and no reason why: not a reply we understand.
            if parts == nil, finish == nil || finish == "STOP" { throw decodingError(data) }
            throw LLMError.emptyResponse(reason: clippedDetail(finish == "STOP" ? nil : finish))
        }
        return text
    }

    public func listModels() async throws -> [ModelInfo] {
        let data = try await http.perform(makeRequest(path: "models", method: "GET", query: [URLQueryItem(name: "pageSize", value: "1000")]))
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = obj["models"] as? [[String: Any]]
        else { throw decodingError(data) }
        return items.compactMap { item -> ModelInfo? in
            guard let name = item["name"] as? String,
                  let methods = item["supportedGenerationMethods"] as? [String],
                  methods.contains("generateContent")
            else { return nil }
            return ModelInfo(id: name.hasPrefix("models/") ? String(name.dropFirst("models/".count)) : name, created: nil)
        }.sorted { $0.id < $1.id }
    }

    private func makeRequest(path: String, method: String, query: [URLQueryItem] = []) -> URLRequest {
        var url = baseURL.appendingPathComponent(path)
        if !query.isEmpty { url.append(queryItems: query) }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = timeout
        req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        return req
    }
}
