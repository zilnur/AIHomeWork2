import Foundation

/// Заглушка движка сверки.
///
/// Нужна, чтобы ветка интерфейса собиралась и рисовала превью до того, как
/// готова настоящая реализация в `ReconDomain`. Всегда возвращает
/// `SampleData.result` и ничего не считает.
public struct StubReconciliationEngine: ReconciliationEngine {
    public init() {}

    public func reconcile(
        gateway: [Transaction],
        bank: [Transaction],
        options: ReconciliationOptions
    ) throws -> ReconciliationResult {
        SampleData.result
    }
}

/// Заглушка источника операций.
///
/// Нужна по той же причине: ветка интерфейса не ждёт готовности парсера.
/// Файл не читает, возвращает демонстрационные данные.
public struct StubTransactionSource: TransactionSource {
    public init() {}

    public func load(from data: Data, side: Side) throws -> ImportResult {
        switch side {
        case .gateway: ImportResult(transactions: SampleData.gateway)
        case .bank: ImportResult(transactions: SampleData.bank)
        }
    }
}
