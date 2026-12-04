import Foundation

/// Post-processes raw LLM output before it replaces the user's selection.
public enum ResponseCleaner {
    private static let quotePairs: [(Character, Character)] = [("\"", "\""), ("«", "»"), ("“", "”"), ("'", "'")]

    public static func clean(_ output: String, original: String) -> String {
        let originalTrimmed = original.trimmingCharacters(in: .whitespacesAndNewlines)
        var text = output.trimmingCharacters(in: .whitespacesAndNewlines)

        if !originalTrimmed.localizedCaseInsensitiveContains("<think>") { text = stripThinkBlock(text) }
        if !originalTrimmed.hasPrefix("```") { text = stripFence(text) }
        let withoutPreamble = dropPreamble(text)
        if withoutPreamble != text {
            text = withoutPreamble
            if !originalTrimmed.hasPrefix("```") { text = stripFence(text) }
        }
        text = stripQuotes(text, original: originalTrimmed)
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)

        let isBlank = originalTrimmed.isEmpty
        if isBlank { return text }
        let leading = String(original.prefix(while: \.isWhitespace))
        let trailing = String(String(original.reversed().prefix(while: \.isWhitespace)).reversed())
        return leading + text + trailing
    }

    /// Reasoning models may prefix the answer with `<think>…</think>`.
    private static func stripThinkBlock(_ text: String) -> String {
        let block = #/<think>.*?</think>/#.ignoresCase().dotMatchesNewlines()
        guard let match = text.prefixMatch(of: block) else { return text }
        return text[match.range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func stripFence(_ text: String) -> String {
        guard text.hasPrefix("```"), text.hasSuffix("```"),
              let firstNewline = text.firstIndex(where: \.isNewline) else { return text }
        let body = text[text.index(after: firstNewline)...]
        guard body.hasSuffix("```") else { return text }
        return String(body.dropLast(3)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func dropPreamble(_ text: String) -> String {
        guard let newline = text.firstIndex(where: \.isNewline) else { return text }
        let firstLine = String(text[..<newline])
        let rest = text[text.index(after: newline)...].trimmingCharacters(in: .whitespacesAndNewlines)
        let preamble = #/^(here is|here's|sure|certainly|вот|конечно)[^\n]{0,80}:\s*$/#.ignoresCase()
        guard !rest.isEmpty, firstLine.wholeMatch(of: preamble) != nil else { return text }
        return rest
    }

    private static func stripQuotes(_ text: String, original: String) -> String {
        guard text.count >= 2, let first = text.first, let last = text.last else { return text }
        for (open, close) in quotePairs where first == open && last == close {
            if original.count >= 2, original.first == open, original.last == close { return text }
            // Only a single wrapping pair: `"A" and "B"` starts and ends with quotes but isn't wrapped.
            guard text.count(where: { $0 == open || $0 == close }) == 2 else { return text }
            return String(text.dropFirst().dropLast())
        }
        return text
    }
}
