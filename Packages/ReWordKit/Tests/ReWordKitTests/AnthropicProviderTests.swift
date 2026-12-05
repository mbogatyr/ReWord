import Foundation
import Testing
@testable import ReWordKit

private func json(_ s: String) -> Data { s.data(using: .utf8)! }
private let base = URL(string: "https://api.anthropic.com/v1")!
private let req = CompletionRequest(system: "S", user: "U", model: "claude-x", temperature: nil)

private func provider(_ http: MockHTTPClient) -> AnthropicProvider {
    AnthropicProvider(baseURL: base, apiKey: "ak-1", timeout: 60, http: http)
}

@Test func anthropicBuildsMessagesRequest() async throws {
    let http = MockHTTPClient(responses: [(200, json(#"{"content":[{"type":"text","text":"Привет"}]}"#))])
    let out = try await provider(http).complete(req)
    #expect(out == "Привет")
    let r = http.requests[0]
    #expect(r.httpMethod == "POST")
    #expect(r.url?.absoluteString == "https://api.anthropic.com/v1/messages")
    #expect(r.value(forHTTPHeaderField: "x-api-key") == "ak-1")
    #expect(r.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
    #expect(r.value(forHTTPHeaderField: "content-type") == "application/json")
    #expect(r.timeoutInterval == 60)
    let body = try JSONSerialization.jsonObject(with: r.httpBody!) as! [String: Any]
    #expect(body["model"] as? String == "claude-x")
    #expect(body["max_tokens"] as? Int == 8192)
    #expect(body["system"] as? String == "S")
    #expect(body["temperature"] == nil)
    let messages = body["messages"] as! [[String: String]]
    #expect(messages == [["role": "user", "content": "U"]])
}

@Test func anthropicIncludesTemperatureWhenSet() async throws {
    let http = MockHTTPClient(responses: [(200, json(#"{"content":[{"type":"text","text":"x"}]}"#))])
    _ = try await provider(http).complete(.init(system: "S", user: "U", model: "m", temperature: 0.3))
    let body = try JSONSerialization.jsonObject(with: http.requests[0].httpBody!) as! [String: Any]
    #expect(body["temperature"] as? Double == 0.3)
}

@Test func anthropicConcatenatesTextBlocksSkippingOthers() async throws {
    let http = MockHTTPClient(responses: [(200, json(#"{"content":[{"type":"text","text":"A"},{"type":"thinking","text":"no"},{"type":"text","text":"B"}]}"#))])
    #expect(try await provider(http).complete(req) == "AB")
}

@Test func anthropicWhitespaceOnlyIsEmptyResponse() async {
    let http = MockHTTPClient(responses: [(200, json(#"{"content":[{"type":"text","text":" \n"}]}"#))])
    await #expect(throws: LLMError.emptyResponse()) { try await provider(http).complete(req) }
}

@Test func anthropicMalformedIsDecoding() async {
    let http = MockHTTPClient(responses: [(200, json(#"{"nope":1}"#))])
    await #expect(throws: LLMError.decoding(detail: #"{"nope":1}"#)) { try await provider(http).complete(req) }
}

@Test func anthropicEmptyReplyReportsTheStopReason() async {
    let refusal = MockHTTPClient(responses: [(200, json(#"{"content":[],"stop_reason":"refusal"}"#))])
    await #expect(throws: LLMError.emptyResponse(reason: "refusal")) { try await provider(refusal).complete(req) }
    let normal = MockHTTPClient(responses: [(200, json(#"{"content":[],"stop_reason":"end_turn"}"#))])
    await #expect(throws: LLMError.emptyResponse()) { try await provider(normal).complete(req) }
}

@Test func anthropicMaps401() async {
    let http = MockHTTPClient(responses: [(401, json("{}"))])
    await #expect(throws: LLMError.unauthorized()) { try await provider(http).complete(req) }
}

@Test func anthropicMapsErrorMessage() async {
    let http = MockHTTPClient(responses: [(400, json(#"{"type":"error","error":{"type":"invalid_request_error","message":"bad"}}"#))])
    await #expect(throws: LLMError.http(status: 400, message: "bad")) { try await provider(http).complete(req) }
}

@Test func anthropicCancellationBecomesCancellationError() async {
    let http = MockHTTPClient(error: URLError(.cancelled))
    await #expect(throws: CancellationError.self) { try await provider(http).complete(req) }
}

@Test func anthropicListsModels() async throws {
    let http = MockHTTPClient(responses: [(200, json(#"{"data":[{"id":"b","created_at":"2025-10-15T00:00:00Z"},{"id":"a","created_at":"2025-02-19T00:00:00.5Z"},{"id":"c"}]}"#))])
    let models = try await provider(http).listModels()
    #expect(models.map(\.id) == ["a", "b", "c"])
    #expect(models[1].created == Date(timeIntervalSince1970: 1_760_486_400))
    #expect(models[0].created != nil)
    #expect(models[2].created == nil)
    let r = http.requests[0]
    #expect(r.httpMethod == "GET")
    #expect(r.url?.absoluteString == "https://api.anthropic.com/v1/models?limit=1000")
    #expect(r.value(forHTTPHeaderField: "x-api-key") == "ak-1")
    #expect(r.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
}

@Test func anthropicListModelsCancellation() async {
    let http = MockHTTPClient(error: URLError(.cancelled))
    await #expect(throws: CancellationError.self) { try await provider(http).listModels() }
}

@Test func stringValuedErrorBodyYieldsMessage() {
    #expect(mapHTTPStatus(500, body: json(#"{"error":"some text"}"#)) == .http(status: 500, message: "some text"))
}

@Test func anthropicMaxTokensStopReasonIsTruncated() async {
    let http = MockHTTPClient(responses: [(200, json(#"{"content":[{"type":"text","text":"Half"}],"stop_reason":"max_tokens"}"#))])
    await #expect(throws: LLMError.truncated) { try await provider(http).complete(req) }
}

@Test func anthropicEndTurnIsNotTruncated() async throws {
    let http = MockHTTPClient(responses: [(200, json(#"{"content":[{"type":"text","text":"Done"}],"stop_reason":"end_turn"}"#))])
    #expect(try await provider(http).complete(req) == "Done")
}
