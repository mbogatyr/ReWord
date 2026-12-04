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

        let data = try await perform(req)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = obj["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any]
        else { throw LLMError.decoding }
        guard let content = message["content"] as? String,
              !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw LLMError.emptyResponse }
        return content
    }

    public func listModels() async throws -> [String] {
        let data = try await perform(makeRequest(path: "models", method: "GET"))
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = obj["data"] as? [[String: Any]]
        else { throw LLMError.decoding }
        return items.compactMap { $0["id"] as? String }.sorted()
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

    private func perform(_ req: URLRequest) async throws -> Data {
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await http.send(req)
        } catch {
            throw try mapTransportError(error)
        }
        if let err = mapHTTPStatus(response.statusCode, body: data) { throw err }
        return data
    }
}
