import Foundation

/// Translations of the current language. Keys are the Russian texts, so a missing translation shows Russian.
public enum L10n {
    nonisolated(unsafe) public static var table: [String: String] = [:]

    /// Texts the launcher may show. It has no access to Dolly's files, so the builder stores their translations
    /// in the config of each clone.
    public static let launcherKeys = [
        "Не удалось запустить клон",
        "В клоне не указан исполняемый файл.",
        "Не удалось скопировать %1$@ в клон: %2$@",
        "Приложение не найдено. Его переместили или удалили?",
        "Не удалось запустить %1$@: %2$@",
        "Не удалось создать папку данных %1$@: %2$@",
        "Файл не найден: %@",
        "Не удалось открыть: %@",
        "Исполняемый файл не найден: %@",
        "Не удалось перейти в папку %@",
    ]
}

/// The text in the current language; `args` fill in %@, %1$@...
public func L(_ key: String, _ args: CVarArg...) -> String {
    let format = L10n.table[key] ?? key
    return args.isEmpty ? format : String(format: format, arguments: args)
}
