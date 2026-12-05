import Foundation
import Testing
@testable import ReWordKit

private func json(_ s: String) -> Data { s.data(using: .utf8)! }
private let base = URL(string: "https://api.openai.com/v1")!
private let req = CompletionRequest(system: "S", user: "U", model: "gpt-x", temperature: nil)

private func provider(_ http: MockHTTPClient, key: String? = "sk-1") -> OpenAICompatibleProvider {
    OpenAICompatibleProvider(baseURL: base, apiKey: key, timeout: 60, http: http)
}

@Test func buildsChatRequest() async throws {
    let http = MockHTTPClient(responses: [(200, json(#"{"choices":[{"message":{"content":"Привет"}}]}"#))])
    let out = try await provider(http).complete(.init(system: "S", user: "U", model: "gpt-x", temperature: nil))
    #expect(out == "Привет")
    let r = http.requests[0]
    #expect(r.httpMethod == "POST")
    #expect(r.url?.absoluteString == "https://api.openai.com/v1/chat/completions")
    #expect(r.value(forHTTPHeaderField: "Authorization") == "Bearer sk-1")
    #expect(r.timeoutInterval == 60)
    let body = try JSONSerialization.jsonObject(with: r.httpBody!) as! [String: Any]
    #expect(body["temperature"] == nil)
    #expect(body["model"] as? String == "gpt-x")
    let messages = body["messages"] as! [[String: String]]
    #expect(messages.map { $0["role"]! } == ["system", "user"])
    #expect(messages.map { $0["content"]! } == ["S", "U"])
}

@Test func includesTemperatureWhenSet() async throws {
    let http = MockHTTPClient(responses: [(200, json(#"{"choices":[{"message":{"content":"x"}}]}"#))])
    _ = try await provider(http).complete(.init(system: "S", user: "U", model: "m", temperature: 0.3))
    let body = try JSONSerialization.jsonObject(with: http.requests[0].httpBody!) as! [String: Any]
    #expect(body["temperature"] as? Double == 0.3)
}

@Test func omitsAuthWithoutKey() async throws {
    for key in [nil, ""] as [String?] {
        let http = MockHTTPClient(responses: [(200, json(#"{"choices":[{"message":{"content":"x"}}]}"#))])
        _ = try await provider(http, key: key).complete(req)
        #expect(http.requests[0].value(forHTTPHeaderField: "Authorization") == nil)
    }
}

@Test func maps401ToUnauthorized() async {
    let http = MockHTTPClient(responses: [(401, json("{}"))])
    await #expect(throws: LLMError.unauthorized()) { try await provider(http).complete(req) }
}

@Test func maps429ToRateLimited() async {
    let http = MockHTTPClient(responses: [(429, json("{}"))])
    await #expect(throws: LLMError.rateLimited()) { try await provider(http).complete(req) }
}

@Test func mapsOtherErrorWithMessage() async {
    let http = MockHTTPClient(responses: [(500, json(#"{"error":{"message":"boom"}}"#))])
    await #expect(throws: LLMError.http(status: 500, message: "boom")) { try await provider(http).complete(req) }
}

@Test func nonJSONErrorBodyIsTruncatedTo200() {
    let long = String(repeating: "a", count: 500)
    #expect(mapHTTPStatus(502, body: json(long)) == .http(status: 502, message: String(repeating: "a", count: 200)))
    #expect(mapHTTPStatus(204, body: Data()) == nil)
    #expect(mapHTTPStatus(403, body: Data()) == .unauthorized())
}

@Test func mapsTimeout() async {
    let http = MockHTTPClient(error: URLError(.timedOut))
    await #expect(throws: LLMError.timeout) { try await provider(http).complete(req) }
}

@Test func mapsOtherURLErrorToNetwork() async {
    let http = MockHTTPClient(error: URLError(.notConnectedToInternet))
    do {
        _ = try await provider(http).complete(req)
        Issue.record("expected throw")
    } catch let LLMError.network(msg) {
        #expect(!msg.isEmpty)
    } catch {
        Issue.record("wrong error \(error)")
    }
}

@Test func urlErrorCancelledSurfacesCancellationError() async {
    let http = MockHTTPClient(error: URLError(.cancelled))
    http.enqueue(.failure(URLError(.cancelled)))
    await #expect(throws: CancellationError.self) { try await provider(http).complete(req) }
    await #expect(throws: CancellationError.self) { try await provider(http).listModels() }
}

@Test func cancellationErrorIsPreserved() async {
    let http = MockHTTPClient(error: CancellationError())
    await #expect(throws: CancellationError.self) { try await provider(http).complete(req) }
}

@Test func emptyContentIsEmptyResponse() async {
    let http = MockHTTPClient(responses: [(200, json(#"{"choices":[{"message":{"content":""}}]}"#))])
    await #expect(throws: LLMError.emptyResponse()) { try await provider(http).complete(req) }
}

@Test func malformedBodyIsDecoding() async {
    let http = MockHTTPClient(responses: [(200, json(#"{"nope":1}"#))])
    await #expect(throws: LLMError.decoding(detail: #"{"nope":1}"#)) { try await provider(http).complete(req) }
}

@Test func errorInsideA200ReplyKeepsTheProviderMessage() async {
    // Top-level error (some routers answer 200) and an upstream failure inside the choice (OpenRouter).
    let top = MockHTTPClient(responses: [(200, json(#"{"error":{"message":"Upstream overloaded"}}"#))])
    await #expect(throws: LLMError.decoding(detail: "Upstream overloaded")) { try await provider(top).complete(req) }
    let inChoice = MockHTTPClient(responses: [(200, json(#"{"choices":[{"error":{"code":502,"message":"Provider returned error"},"finish_reason":"error"}]}"#))])
    await #expect(throws: LLMError.decoding(detail: "Provider returned error")) { try await provider(inChoice).complete(req) }
}

@Test func emptyContentReportsRefusalOrFinishReason() async {
    let refusal = MockHTTPClient(responses: [(200, json(#"{"choices":[{"message":{"content":null,"refusal":"I can't help with that."},"finish_reason":"stop"}]}"#))])
    await #expect(throws: LLMError.emptyResponse(reason: "I can't help with that.")) { try await provider(refusal).complete(req) }
    let filtered = MockHTTPClient(responses: [(200, json(#"{"choices":[{"message":{"content":""},"finish_reason":"content_filter"}]}"#))])
    await #expect(throws: LLMError.emptyResponse(reason: "content_filter")) { try await provider(filtered).complete(req) }
}

@Test func authAndRateLimitErrorsKeepTheProviderMessage() {
    #expect(mapHTTPStatus(401, body: json(#"{"error":{"message":"Incorrect API key provided"}}"#)) == .unauthorized(detail: "Incorrect API key provided"))
    #expect(mapHTTPStatus(429, body: json(#"{"error":"Quota exceeded"}"#)) == .rateLimited(detail: "Quota exceeded"))
    #expect(mapHTTPStatus(429, body: Data()) == .rateLimited())
}

@Test func providerDetailIsTrimmedAndCapped() {
    #expect(clippedDetail("  hi \n") == "hi")
    #expect(clippedDetail(" ") == nil)
    #expect(clippedDetail(nil) == nil)
    let long = String(repeating: "a", count: providerDetailLimit + 50)
    #expect(clippedDetail(long) == String(repeating: "a", count: providerDetailLimit) + "…")
}

@Test func listsModelsSorted() async throws {
    let http = MockHTTPClient(responses: [(200, json(#"{"data":[{"id":"b","created":1700000000},{"id":"a"}]}"#))])
    let models = try await provider(http).listModels()
    #expect(models == [ModelInfo(id: "a", created: nil), ModelInfo(id: "b", created: Date(timeIntervalSince1970: 1_700_000_000))])
    #expect(http.requests[0].httpMethod == "GET")
    #expect(http.requests[0].url?.absoluteString == "https://api.openai.com/v1/models")
}

@Test func lengthFinishReasonIsTruncated() async {
    let http = MockHTTPClient(responses: [(200, json(#"{"choices":[{"message":{"content":"Half a sen"},"finish_reason":"length"}]}"#))])
    await #expect(throws: LLMError.truncated) { try await provider(http).complete(req) }
}

@Test func stopFinishReasonIsNotTruncated() async throws {
    let http = MockHTTPClient(responses: [(200, json(#"{"choices":[{"message":{"content":"Done."},"finish_reason":"stop"}]}"#))])
    #expect(try await provider(http).complete(req) == "Done.")
}
