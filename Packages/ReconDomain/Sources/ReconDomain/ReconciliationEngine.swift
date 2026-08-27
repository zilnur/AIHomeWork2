import Foundation

/// Ошибки сверки.
public enum ReconciliationError: Error, Equatable, Sendable {
    /// Окно допуска не является конечным неотрицательным числом.
    ///
    /// `nan` молча выключал фолбэк целиком, `infinity` сводил операции,
    /// разошедшиеся на сто лет, отрицательное окно отменяло даже совпадение
    /// секунда-в-секунду. Настройка приходит извне, поэтому проверяется.
    case invalidTolerance(TimeInterval)
    /// Операция подана не с той стороны, за которую себя выдаёт.
    case sideMismatch(expected: Side, got: Side, externalId: String)
}

/// Настройки сверки.
public struct ReconciliationOptions: Hashable, Sendable {
    /// Окно допуска по времени для сопоставления по сумме и дате.
    public var timeTolerance: TimeInterval

    public init(timeTolerance: TimeInterval = 300) {
        self.timeTolerance = timeTolerance
    }

    /// Значения по умолчанию: окно 5 минут.
    public static let `default` = ReconciliationOptions()
}

/// Движок сверки.
///
/// **Контракт.** Реализуется в `ReconDomain`, используется в `ReconFeatures`.
/// Менять сигнатуру нельзя без согласования — на неё опираются параллельные
/// ветки (см. `AGENTS.md`, раздел «Контракты»).
public protocol ReconciliationEngine: Sendable {
    /// Сопоставляет две стороны и возвращает расхождения со сводкой.
    ///
    /// - Parameters:
    ///   - gateway: операции со стороны платёжного шлюза.
    ///   - bank: операции со стороны банка.
    ///   - options: настройки, в первую очередь окно допуска по времени.
    func reconcile(
        gateway: [Transaction],
        bank: [Transaction],
        options: ReconciliationOptions
    ) throws -> ReconciliationResult
}

public extension ReconciliationEngine {
    /// Сверка с настройками по умолчанию.
    func reconcile(gateway: [Transaction], bank: [Transaction]) throws -> ReconciliationResult {
        try reconcile(gateway: gateway, bank: bank, options: .default)
    }
}
