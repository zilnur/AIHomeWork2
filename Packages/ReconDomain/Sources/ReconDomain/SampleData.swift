import Foundation

/// Демонстрационные данные для превью и заглушек.
///
/// Только для разработки и SwiftUI-превью. В расчётах и тестах правил
/// использовать не нужно — тесты строят свои данные явно.
public enum SampleData {
    /// Демонстрационная сумма.
    ///
    /// `try!` здесь уместен и безопасен: значения записаны рядом, в этом же
    /// файле, и заведомо корректны. Если кто-то испортит их при правке —
    /// падение произойдёт сразу и громко, а не уедет в демоданные.
    private static func money(_ amount: String, _ currency: String) -> Money {
        Money.literal(Decimal(string: amount)!, currency)
    }

    public static func date(_ iso: String) -> Date {
        let formatter = ISO8601DateFormatter()
        return formatter.date(from: iso) ?? Date(timeIntervalSince1970: 0)
    }

    public static let gateway: [Transaction] = [
        Transaction(
            externalId: "TX-1001",
            amount: money("150.00", "USD"),
            date: date("2026-08-25T10:15:00Z"),
            description: "Оплата заказа 5521",
            side: .gateway
        ),
        Transaction(
            externalId: "TX-1002",
            amount: money("-42.50", "USD"),
            date: date("2026-08-25T11:02:00Z"),
            description: "Возврат по заказу 5490",
            side: .gateway
        ),
        Transaction(
            externalId: "TX-1003",
            amount: money("99.99", "EUR"),
            date: date("2026-08-25T12:40:00Z"),
            description: "Оплата заказа 5530",
            side: .gateway
        )
    ]

    public static let bank: [Transaction] = [
        Transaction(
            externalId: "TX-1001",
            amount: money("150.00", "USD"),
            date: date("2026-08-25T10:17:00Z"),
            description: "ORDER 5521",
            side: .bank
        ),
        Transaction(
            externalId: "TX-1002",
            amount: money("-42.00", "USD"),
            date: date("2026-08-25T11:02:00Z"),
            description: "REFUND 5490",
            side: .bank
        )
    ]

    /// Готовый результат для превью: сдвиг по времени, расхождение сумм
    /// и одна операция, которой нет в банке.
    public static let result: ReconciliationResult = {
        let discrepancies = [
            Discrepancy(
                kind: .timeShift,
                gateway: gateway[0],
                bank: bank[0],
                note: "Разница 2 минуты"
            ),
            Discrepancy(
                kind: .amountMismatch,
                gateway: gateway[1],
                bank: bank[1],
                note: "Шлюз −42.50 USD, банк −42.00 USD"
            ),
            Discrepancy(
                kind: .missingInBank,
                gateway: gateway[2],
                note: "Операции нет в выписке"
            )
        ]
        let summary = ReconciliationSummary(
            gatewayCount: gateway.count,
            bankCount: bank.count,
            matchedCount: 2,
            countsByKind: [.timeShift: 1, .amountMismatch: 1, .missingInBank: 1],
            deltaByCurrency: [
                "USD": Decimal(string: "-0.50")!,
                "EUR": Decimal(string: "99.99")!
            ]
        )
        return ReconciliationResult(summary: summary, discrepancies: discrepancies)
    }()
}
