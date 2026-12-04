import Foundation

public enum ActionTemplates {
    public static var all: [Action] {
        [
            (String.LocalizationValue("Перефразировать"), "Rephrase the text using different wording while keeping the exact meaning, tone and language of the original. Keep roughly the same length."),
            (String.LocalizationValue("Исправить ошибки"), "Fix spelling, grammar and punctuation errors. Do not change wording, style or meaning beyond what is required to fix errors. If there are no errors, return the text unchanged."),
            (String.LocalizationValue("Перевести RU↔EN"), "If the text is mainly in Russian, translate it into English. Otherwise translate it into Russian. Keep the tone and formatting."),
            (String.LocalizationValue("Официальнее"), "Rewrite the text in a more formal, polite and professional tone. Keep the same language and meaning."),
        ].map { key, instruction in
            Action(id: UUID(), name: L10n.string(key), instruction: instruction, provider: .lmStudio, model: "google/gemma-4-e4b", temperature: nil)
        }
    }
}
