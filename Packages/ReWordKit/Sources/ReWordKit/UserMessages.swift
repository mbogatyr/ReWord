import Foundation

public enum UserMessages {
    public static let noSelection = L10n.string("Нет выделенного текста")
    public static let savedToHistory = L10n.string("Окно сменилось — результат сохранён в истории")
    public static let copied = L10n.string("Результат скопирован в буфер обмена")
    public static let startingLMStudio = L10n.string("Запускается сервер LM Studio — это может занять несколько секунд")
    public static let accessibilityMissing = L10n.string("Нет доступа к Универсальному доступу — выдайте его в меню ReWord")

    public static func modelReplaced(provider: ProviderKind, old: String, new: String) -> String {
        L10n.string("\(provider.displayName): модель \(old) больше недоступна, теперь используется \(new)")
    }

    public static func textTooLong(_ length: Int, limit: Int) -> String {
        L10n.string("Текст слишком длинный (\(length)) — можно не больше \(limit) символов. Лимит меняется в Настройках → Общие")
    }

    public static func corruptFile(_ savedAs: String) -> String {
        L10n.string("Файл настроек ReWord повреждён и сохранён как \(savedAs); загружены значения по умолчанию")
    }

    /// Notification title for a failed action.
    public static func errorTitle(action: String) -> String {
        action.isEmpty ? "ReWord" : L10n.string("Не удалось выполнить «\(action)»")
    }

    /// What the user sees (notification, menu, Settings): `text(for:)` plus what the provider
    /// said, when it said anything. Provider text may echo the selection: never log it.
    public static func detailedText(for error: Error, provider: ProviderKind, model: String? = nil) -> String {
        let summary = text(for: error, provider: provider, model: model)
        guard let e = error as? LLMError else { return summary }
        let p = provider.displayName
        switch e {
        case .unauthorized(let detail?), .rateLimited(let detail?):
            return summary + "\n" + L10n.string("Ответ \(p): \(detail)")
        case .http(_, let message) where clippedDetail(message) != nil:
            return summary + "\n" + L10n.string("Ответ \(p): \(clippedDetail(message)!)")
        case .emptyResponse(let reason?):
            return L10n.string("Модель вернула пустой ответ (причина: \(reason))")
        case .decoding(let detail?):
            return L10n.string("Не удалось разобрать ответ \(p): \(detail)")
        default:
            return summary
        }
    }

    /// The short text without provider-supplied details (safe for logs).
    /// `model`: the model the request used, if known; it makes the timeout text more specific.
    public static func text(for error: Error, provider: ProviderKind, model: String? = nil) -> String {
        let p = provider.displayName
        if let e = error as? LLMError {
            switch e {
            case .missingAPIKey: return L10n.string("Не задан API-ключ для \(p). Откройте Настройки → AI-провайдеры.")
            case .missingBaseURL: return L10n.string("Не задан адрес для \(p).")
            case .unauthorized: return L10n.string("\(p) не принял ключ. Проверьте его в настройках.")
            case .rateLimited: return L10n.string("\(p): превышен лимит запросов. Попробуйте позже.")
            case .timeout:
                guard let model, !model.isEmpty else { return L10n.string("\(p) не ответил вовремя.") }
                let seconds = Int(ProviderFactory.timeout(for: provider))
                return L10n.string("\(p) не ответил за \(seconds) с — модель \(model) может долго думать; выберите более быструю")
            case .network(let m): return L10n.string("Нет связи с \(p): \(m)")
            case .http(let s, _): return L10n.string("\(p) вернул ошибку \(s)")
            case .emptyResponse: return L10n.string("Модель вернула пустой ответ.")
            case .truncated: return L10n.string("Ответ модели обрезан — текст не изменён")
            case .noModelSelected: return L10n.string("Для \(p) не выбрана модель — выберите её в действии или в Настройках → AI-провайдеры")
            case .keychainAccessDenied: return L10n.string("Нет доступа к ключу \(p) в связке ключей — разрешите доступ (Настройки → AI-провайдеры)")
            case .decoding: return L10n.string("Не удалось разобрать ответ \(p).")
            }
        }
        if let e = error as? LMStudioError {
            switch e {
            case .serverNotRunning: return L10n.string("Сервер LM Studio не запущен")
            case .cliNotFound(let path): return L10n.string("Не найдена утилита lms: \(path)")
            case .serverStartFailed(let d): return L10n.string("Не удалось запустить сервер LM Studio: \(d)")
            case .modelNotDownloaded(let m): return L10n.string("Модель \(m) не скачана в LM Studio.")
            case .loadFailed(let m, let d): return L10n.string("LM Studio не загрузил \(m): \(d)")
            case .commandFailed(let m): return L10n.string("Ошибка LM Studio: \(m)")
            }
        }
        return error.localizedDescription
    }
}
