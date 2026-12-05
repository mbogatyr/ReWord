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
}

@Test func detailedTextWithoutDetailsIsTheShortText() {
    for error in [LLMError.unauthorized(), .rateLimited(), .emptyResponse(), .decoding(), .timeout] {
        #expect(UserMessages.detailedText(for: error, provider: .openAI) == UserMessages.text(for: error, provider: .openAI))
    }
}

@Test func shortTextNeverCarriesProviderDetails() {
    // The short text goes to the log, so it must not include provider text that may quote the selection.
    for error in [LLMError.unauthorized(detail: "SECRET"), .rateLimited(detail: "SECRET"),
                  .emptyResponse(reason: "SECRET"), .decoding(detail: "SECRET")] {
        #expect(!UserMessages.text(for: error, provider: .anthropic).contains("SECRET"))
    }
}

@Test func errorTitleNamesTheAction() {
    #expect(UserMessages.errorTitle(action: "Перефразировать").contains("Перефразировать"))
    #expect(UserMessages.errorTitle(action: "") == "ReWord")
}
