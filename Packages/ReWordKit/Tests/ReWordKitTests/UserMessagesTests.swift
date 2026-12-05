import Foundation
import Testing
@testable import ReWordKit

@Test func detailedTextAddsWhatTheProviderSaid() {
    let p = ProviderKind.gemini
    let unauthorized = UserMessages.detailedText(for: LLMError.unauthorized(detail: "API key not valid"), provider: p)
    #expect(unauthorized.hasPrefix(UserMessages.text(for: LLMError.unauthorized(), provider: p) + "\n"))
    #expect(unauthorized.hasSuffix("API key not valid"))
    #expect(UserMessages.detailedText(for: LLMError.rateLimited(detail: "Quota"), provider: p).hasSuffix("Quota"))
    #expect(UserMessages.detailedText(for: LLMError.emptyResponse(reason: "SAFETY"), provider: p).contains("SAFETY"))
    #expect(UserMessages.detailedText(for: LLMError.decoding(detail: "<html>"), provider: p).hasSuffix("<html>"))
    let http = UserMessages.detailedText(for: LLMError.http(status: 400, message: "Invalid argument"), provider: p)
    #expect(http.hasPrefix(UserMessages.text(for: LLMError.http(status: 400, message: ""), provider: p) + "\n"))
    #expect(http.hasSuffix("Invalid argument"))
}

@Test func unparseableReplyNeverShowsTheReplyItself() {
    // A 200 body is the model's output (the rewritten selection): only an error message may surface.
    #expect(decodingError(Data(#"{"output":[{"text":"rewritten secret"}]}"#.utf8)) == .decoding())
    #expect(decodingError(Data("<html>rewritten secret</html>".utf8)) == .decoding())
    #expect(decodingError(Data(#"{"error":{"message":"Upstream overloaded"}}"#.utf8)) == .decoding(detail: "Upstream overloaded"))
}

@Test func detailedTextWithoutDetailsIsTheShortText() {
    for error in [LLMError.unauthorized(), .rateLimited(), .emptyResponse(), .decoding(), .timeout] {
        #expect(UserMessages.detailedText(for: error, provider: .openAI) == UserMessages.text(for: error, provider: .openAI))
    }
}

@Test func shortTextNeverCarriesProviderDetails() {
    // The short text goes to the log, so it must not include provider text that may quote the selection.
    for error in [LLMError.unauthorized(detail: "SECRET"), .rateLimited(detail: "SECRET"),
                  .emptyResponse(reason: "SECRET"), .decoding(detail: "SECRET"),
                  .http(status: 400, message: "SECRET")] {
        #expect(!UserMessages.text(for: error, provider: .anthropic).contains("SECRET"))
    }
}

@Test func errorTitleNamesTheAction() {
    #expect(UserMessages.errorTitle(action: "Перефразировать").contains("Перефразировать"))
    #expect(UserMessages.errorTitle(action: "") == "ReWord")
}
