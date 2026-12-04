import Testing
import Foundation
@testable import ReWordKit

@Test func keepsOriginalEdgeWhitespace() {
    #expect(ResponseCleaner.clean("  Hello world  ", original: "hi there\n") == "Hello world\n")
    #expect(ResponseCleaner.clean("Hello", original: "  hi") == "  Hello")
}
@Test func stripsCodeFence() {
    #expect(ResponseCleaner.clean("```text\nПривет\n```", original: "Hi") == "Привет")
}
@Test func keepsCodeFenceWhenOriginalHadOne() {
    #expect(ResponseCleaner.clean("```\na\n```", original: "```\nb\n```") == "```\na\n```")
}
@Test func dropsPreamble() {
    #expect(ResponseCleaner.clean("Here is the rephrased text:\nNew text", original: "Old") == "New text")
    #expect(ResponseCleaner.clean("Вот исправленный текст:\n\nТекст", original: "Тект") == "Текст")
}
@Test func keepsColonLineWhenItIsTheWholeAnswer() {
    #expect(ResponseCleaner.clean("Вот так:", original: "Вот так:") == "Вот так:")
}
@Test func stripsWrappingQuotesOnlyIfOriginalUnquoted() {
    #expect(ResponseCleaner.clean("«Привет»", original: "Hello") == "Привет")
    #expect(ResponseCleaner.clean("\"Hi\"", original: "\"Привет\"") == "\"Hi\"")
}
@Test func preservesInnerNewlines() {
    #expect(ResponseCleaner.clean("a\n\nb", original: "x\n\ny") == "a\n\nb")
}
@Test func stripsCurlyAndSingleQuotes() {
    #expect(ResponseCleaner.clean("“Hi there”", original: "Привет") == "Hi there")
    #expect(ResponseCleaner.clean("'Hi'", original: "Привет") == "Hi")
}
@Test func doesNotStripMismatchedQuotes() {
    #expect(ResponseCleaner.clean("\"Hi'", original: "Привет") == "\"Hi'")
}
@Test func allWhitespaceOriginalReturnsTrimmedOutput() {
    #expect(ResponseCleaner.clean("  Hello \n", original: " \n ") == "Hello")
}
@Test func emptyOutputStaysEmptyWithEdges() {
    #expect(ResponseCleaner.clean("  ", original: "hi\n") == "\n")
}
@Test func preambleThenQuoted() {
    #expect(ResponseCleaner.clean("Sure, here's the text:\n\"Hello\"", original: "Привет") == "Hello")
}
@Test func fenceBodyIsTrimmedBeforeQuoteStep() {
    #expect(ResponseCleaner.clean("```\n\"Hi\"\n```", original: "Hi") == "Hi")
}
@Test func dropsPreambleWithCRLF() {
    #expect(ResponseCleaner.clean("Here is the text:\r\nNew", original: "Old") == "New")
}
@Test func dropsPreambleThenFence() {
    #expect(ResponseCleaner.clean("Here is the text:\n```\ncode\n```", original: "x") == "code")
}
@Test func keepsPreambleLikeLineWhenNothingFollows() {
    #expect(ResponseCleaner.clean("Вот так:\n  ", original: "Вот так:") == "Вот так:")
}
