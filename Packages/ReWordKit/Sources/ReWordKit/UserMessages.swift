import Foundation

public enum UserMessages {
    public static let noSelection = L10n.string("Нет выделенного текста")
    public static let savedToHistory = L10n.string("Окно сменилось — результат сохранён в истории")
    public static let copied = L10n.string("Результат скопирован в буфер обмена")
    public static let accessibilityMissing = L10n.string("Нет доступа к Универсальному доступу — выдайте его в меню ReWord")

    public static func corruptFile(_ savedAs: String) -> String {
        L10n.string("Файл настроек ReWord повреждён и сохранён как \(savedAs); загружены значения по умолчанию")
    }

    public static func text(for error: Error, provider: ProviderKind) -> String {
        let p = provider.displayName
        if let e = error as? LLMError {
            switch e {
            case .missingAPIKey: return L10n.string("Не задан API-ключ для \(p). Откройте Настройки → Провайдеры.")
            case .missingBaseURL: return L10n.string("Не задан адрес для \(p).")
            case .unauthorized: return L10n.string("\(p) не принял ключ. Проверьте его в настройках.")
            case .rateLimited: return L10n.string("\(p): превышен лимит запросов. Попробуйте позже.")
            case .timeout: return L10n.string("\(p) не ответил вовремя.")
            case .network(let m): return L10n.string("Нет связи с \(p): \(m)")
            case .http(let s, let m): return L10n.string("\(p) вернул ошибку \(s): \(m)")
            case .emptyResponse: return L10n.string("Модель вернула пустой ответ.")
            case .truncated: return L10n.string("Ответ модели обрезан — текст не изменён")
            case .noModelSelected: return L10n.string("Для \(p) не выбрана модель — выберите её в действии или в Настройках → Провайдеры")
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
