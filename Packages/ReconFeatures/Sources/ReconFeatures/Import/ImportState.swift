import Foundation

/// Состояние экрана импорта.
///
/// Пять состояний из брифа: файлы не выбраны, готово к запуску, идёт сверка,
/// разбор сорвался, сверка закончена. Результат хранится отдельно от состояния
/// — так его проще сравнивать в тестах и не приходится тащить в каждое `case`.
public enum ImportState: Equatable, Sendable {
    /// Выбран один файл или ни одного.
    case awaitingFiles
    /// Выбраны оба, можно запускать.
    case ready
    /// Сверка идёт прямо сейчас.
    case reconciling
    /// Разбор или сверка сорвались целиком. Текст — для человека.
    case failed(String)
    /// Сверка закончилась, результат лежит в `ImportViewModel.result`.
    case finished

    /// Показывать ли индикатор и блокировать ли кнопку.
    public var isBusy: Bool { self == .reconciling }

    /// Текст ошибки, если состояние — ошибка.
    public var failureMessage: String? {
        if case let .failed(message) = self { return message }
        return nil
    }
}
