import Foundation
import Testing
@testable import ReWordKit

private func json(_ s: String) -> Data { s.data(using: .utf8)! }
private let base = URL(string: "https://generativelanguage.googleapis.com/v1beta")!
private let req = CompletionRequest(system: "S", user: "U", model: "gemini-x", temperature: nil)

private func provider(_ http: MockHTTPClient) -> GeminiProvider {
    GeminiProvider(baseURL: base, apiKey: "gk-1", timeout: 60, http: http)
}

@Test func geminiBuildsGenerateContentRequest() async throws {
    let http = MockHTTPClient(responses: [(200, json(#"{"candidates":[{"content":{"parts":[{"text":"Привет"}]}}]}"#))])
    let out = try await provider(http).complete(req)
    #expect(out == "Привет")
    let r = http.requests[0]
    #expect(r.httpMethod == "POST")
    #expect(r.url?.absoluteString == "https://generativelanguage.googleapis.com/v1beta/models/gemini-x:generateContent")
    #expect(r.value(forHTTPHeaderField: "x-goog-api-key") == "gk-1")
    #expect(r.value(forHTTPHeaderField: "Content-Type") == "application/json")
    #expect(r.timeoutInterval == 60)
    let body = try JSONSerialization.jsonObject(with: r.httpBody!) as! [String: Any]
    let sys = body["systemInstruction"] as! [String: Any]
    #expect(((sys["parts"] as! [[String: String]])[0])["text"] == "S")
    let contents = body["contents"] as! [[String: Any]]
    #expect(contents[0]["role"] as? String == "user")
    #expect(((contents[0]["parts"] as! [[String: String]])[0])["text"] == "U")
    #expect(body["generationConfig"] == nil)
}

@Test func geminiIncludesTemperatureWhenSet() async throws {
    let http = MockHTTPClient(responses: [(200, json(#"{"candidates":[{"content":{"parts":[{"text":"x"}]}}]}"#))])
    _ = try await provider(http).complete(.init(system: "S", user: "U", model: "m", temperature: 0.3))
    let body = try JSONSerialization.jsonObject(with: http.requests[0].httpBody!) as! [String: Any]
    #expect((body["generationConfig"] as! [String: Any])["temperature"] as? Double == 0.3)
}

@Test func geminiConcatenatesParts() async throws {
    let http = MockHTTPClient(responses: [(200, json(#"{"candidates":[{"content":{"parts":[{"text":"A"},{"text":"B"}]}}]}"#))])
    #expect(try await provider(http).complete(req) == "AB")
}

@Test func geminiWhitespaceOnlyIsEmptyResponse() async {
    let http = MockHTTPClient(responses: [(200, json(#"{"candidates":[{"content":{"parts":[{"text":"  "}]}}]}"#))])
    await #expect(throws: LLMError.emptyResponse()) { try await provider(http).complete(req) }
}

@Test func geminiMalformedIsDecoding() async {
    let http = MockHTTPClient(responses: [(200, json(#"{"candidates":[]}"#))])
    await #expect(throws: LLMError.decoding(detail: #"{"candidates":[]}"#)) { try await provider(http).complete(req) }
}

@Test func geminiBlockedPromptReportsTheReason() async {
    let http = MockHTTPClient(responses: [(200, json(#"{"promptFeedback":{"blockReason":"SAFETY"}}"#))])
    await #expect(throws: LLMError.emptyResponse(reason: "SAFETY")) { try await provider(http).complete(req) }
}

@Test func geminiCandidateWithoutTextReportsTheFinishReason() async {
    let http = MockHTTPClient(responses: [(200, json(#"{"candidates":[{"finishReason":"RECITATION"}]}"#))])
    await #expect(throws: LLMError.emptyResponse(reason: "RECITATION")) { try await provider(http).complete(req) }
}

@Test func geminiMaps401() async {
    let http = MockHTTPClient(responses: [(401, json("{}"))])
    await #expect(throws: LLMError.unauthorized()) { try await provider(http).complete(req) }
}

@Test func geminiCancellationBecomesCancellationError() async {
    let http = MockHTTPClient(error: URLError(.cancelled))
    await #expect(throws: CancellationError.self) { try await provider(http).complete(req) }
}

@Test func geminiListsGenerateContentModelsOnly() async throws {
    let body = #"{"models":[{"name":"models/gemini-b","supportedGenerationMethods":["generateContent","countTokens"]},{"name":"models/embed","supportedGenerationMethods":["embedContent"]},{"name":"models/gemini-a","supportedGenerationMethods":["generateContent"]}]}"#
    let http = MockHTTPClient(responses: [(200, json(body))])
    #expect(try await provider(http).listModels() == [ModelInfo(id: "gemini-a"), ModelInfo(id: "gemini-b")])
    let r = http.requests[0]
    #expect(r.httpMethod == "GET")
    #expect(r.url?.absoluteString == "https://generativelanguage.googleapis.com/v1beta/models?pageSize=1000")
    #expect(r.value(forHTTPHeaderField: "x-goog-api-key") == "gk-1")
}

@Test func geminiMaxTokensFinishReasonIsTruncated() async {
    let http = MockHTTPClient(responses: [(200, json(#"{"candidates":[{"content":{"parts":[{"text":"Half"}]},"finishReason":"MAX_TOKENS"}]}"#))])
    await #expect(throws: LLMError.truncated) { try await provider(http).complete(req) }
}

@Test func geminiStopFinishReasonIsNotTruncated() async throws {
    let http = MockHTTPClient(responses: [(200, json(#"{"candidates":[{"content":{"parts":[{"text":"Done"}]},"finishReason":"STOP"}]}"#))])
    #expect(try await provider(http).complete(req) == "Done")
}
