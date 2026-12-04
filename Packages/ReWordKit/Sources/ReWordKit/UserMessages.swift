import Foundation

public enum UserMessages {
    public static let noSelection = "Нет выделенного текста"
    public static let savedToHistory = "Окно сменилось — результат сохранён в истории"
    public static let copied = "Результат скопирован в буфер обмена"
    public static let accessibilityMissing = "Нет доступа к Универсальному доступу — выдайте его в меню ReWord"

    public static func corruptFile(_ savedAs: String) -> String {
        "Файл настроек ReWord повреждён и сохранён как \(savedAs); загружены значения по умолчанию"
    }

    public static func text(for error: Error, provider: ProviderKind) -> String {
        let p = provider.displayName
        if let e = error as? LLMError {
            switch e {
            case .missingAPIKey: return "Не задан API-ключ для \(p). Откройте Настройки → Провайдеры."
            case .missingBaseURL: return "Не задан адрес для \(p)."
            case .unauthorized: return "\(p) не принял ключ. Проверьте его в настройках."
            case .rateLimited: return "\(p): превышен лимит запросов. Попробуйте позже."
            case .timeout: return "\(p) не ответил вовремя."
            case .network(let m): return "Нет связи с \(p): \(m)"
            case .http(let s, let m): return "\(p) вернул ошибку \(s): \(m)"
            case .emptyResponse: return "Модель вернула пустой ответ."
            case .truncated: return "Ответ модели обрезан — текст не изменён"
            case .decoding: return "Не удалось разобрать ответ \(p)."
            }
        }
        if let e = error as? LMStudioError {
            switch e {
            case .serverNotRunning: return "Сервер LM Studio не запущен"
            case .cliNotFound(let path): return "Не найдена утилита lms: \(path)"
            case .serverStartFailed(let d): return "Не удалось запустить сервер LM Studio: \(d)"
            case .modelNotDownloaded(let m): return "Модель \(m) не скачана в LM Studio."
            case .loadFailed(let m, let d): return "LM Studio не загрузил \(m): \(d)"
            case .commandFailed(let m): return "Ошибка LM Studio: \(m)"
            }
        }
        return error.localizedDescription
    }
}
