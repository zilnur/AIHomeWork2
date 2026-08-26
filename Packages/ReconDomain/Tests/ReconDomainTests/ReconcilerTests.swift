import Foundation
import Testing
@testable import ReconDomain

// MARK: - Вспомогательные конструкторы

/// День, на котором построены все фикстуры. Само значение неважно:
/// правила смотрят только на разницу дат.
private let fixtureDay = "2026-08-25"

/// Дата по времени суток: `"10:15"` или `"10:15:30"`.
private func at(_ clock: String) -> Date {
    let time = clock.count == 5 ? clock + ":00" : clock
    let formatter = ISO8601DateFormatter()
    // Строки заданы в тестах руками; если они сломаны — падать надо сразу.
    return formatter.date(from: "\(fixtureDay)T\(time)Z")!
}

private func gatewayTx(
    _ externalId: String,
    _ amount: String,
    currency: String = "USD",
    at clock: String
) throws -> Transaction {
    Transaction(
        externalId: externalId,
        amount: try Money(amountString: amount, currency: currency),
        date: at(clock),
        side: .gateway
    )
}

private func bankTx(
    _ externalId: String,
    _ amount: String,
    currency: String = "USD",
    at clock: String
) throws -> Transaction {
    Transaction(
        externalId: externalId,
        amount: try Money(amountString: amount, currency: currency),
        date: at(clock),
        side: .bank
    )
}

/// Классы расхождений, найденные по одному идентификатору.
private func kinds(_ result: ReconciliationResult, _ externalId: String) -> [DiscrepancyKind] {
    result.discrepancies.filter { $0.externalId == externalId }.map(\.kind)
}

private func decimal(_ string: String) -> Decimal {
    Decimal(string: string)!
}

// MARK: - Сопоставление по идентификатору

@Suite("Reconciler — сопоставление по идентификатору")
struct ReconcilerIdMatchingTests {
    private let engine = Reconciler()

    @Test("Совпавшая по всем полям пара расхождением не является")
    func identicalPairProducesNothing() throws {
        let result = try engine.reconcile(
            gateway: [try gatewayTx("TX-1", "100.00", at: "10:00")],
            bank: [try bankTx("TX-1", "100.00", at: "10:00")]
        )
        #expect(result.discrepancies.isEmpty)
        #expect(result.summary.matchedCount == 1)
        #expect(result.summary.totalDiscrepancies == 0)
    }

    @Test("Совпали суммы, разошлись даты — timeShift")
    func timeShiftDetected() throws {
        let result = try engine.reconcile(
            gateway: [try gatewayTx("TX-1", "100.00", at: "10:00")],
            bank: [try bankTx("TX-1", "100.00", at: "10:02")]
        )
        #expect(result.discrepancies.count == 1)
        #expect(result.discrepancies.first?.kind == .timeShift)
        #expect(result.discrepancies.first?.gateway?.externalId == "TX-1")
        #expect(result.discrepancies.first?.bank?.externalId == "TX-1")
        #expect(result.discrepancies.first?.note != nil)
        #expect(result.summary.matchedCount == 1)
    }

    @Test("Разошлись суммы — amountMismatch")
    func amountMismatchDetected() throws {
        let result = try engine.reconcile(
            gateway: [try gatewayTx("TX-1", "-42.50", at: "11:02")],
            bank: [try bankTx("TX-1", "-42.00", at: "11:02")]
        )
        #expect(result.discrepancies.map(\.kind) == [.amountMismatch])
        #expect(result.summary.matchedCount == 1)
    }

    @Test("Копейка разницы не проглатывается")
    func kopeckDifferenceIsMismatch() throws {
        let result = try engine.reconcile(
            gateway: [try gatewayTx("TX-1", "10.01", at: "10:00")],
            bank: [try bankTx("TX-1", "10.00", at: "10:00")]
        )
        #expect(result.discrepancies.map(\.kind) == [.amountMismatch])
        #expect(result.summary.deltaByCurrency["USD"] == decimal("0.01"))
    }

    @Test("Одинаковое число в разных валютах — amountMismatch, а не совпадение")
    func differentCurrenciesAreMismatch() throws {
        let result = try engine.reconcile(
            gateway: [try gatewayTx("TX-1", "10.00", currency: "USD", at: "10:00")],
            bank: [try bankTx("TX-1", "10.00", currency: "EUR", at: "10:00")]
        )
        #expect(result.discrepancies.map(\.kind) == [.amountMismatch])
        // Валюты не смешиваются: по каждой своя дельта, а не ноль.
        #expect(result.summary.deltaByCurrency["USD"] == decimal("10.00"))
        #expect(result.summary.deltaByCurrency["EUR"] == decimal("-10.00"))
    }

    @Test("Разошлись и суммы, и даты — одно расхождение, и это amountMismatch")
    func amountMismatchWinsOverTimeShift() throws {
        let result = try engine.reconcile(
            gateway: [try gatewayTx("TX-1", "100.00", at: "10:00")],
            bank: [try bankTx("TX-1", "99.00", at: "10:30")]
        )
        #expect(result.discrepancies.count == 1)
        #expect(result.discrepancies.first?.kind == .amountMismatch)
    }

    @Test("Совпадение по идентификатору не ограничено окном допуска")
    func idMatchIgnoresTimeTolerance() throws {
        let result = try engine.reconcile(
            gateway: [try gatewayTx("TX-1", "100.00", at: "10:00")],
            bank: [try bankTx("TX-1", "100.00", at: "18:00")]
        )
        #expect(result.summary.matchedCount == 1)
        #expect(result.discrepancies.map(\.kind) == [.timeShift])
    }

    @Test("Нулевые суммы с обеих сторон — не расхождение")
    func zeroAmountsMatch() throws {
        let result = try engine.reconcile(
            gateway: [try gatewayTx("TX-1", "0", at: "10:00")],
            bank: [try bankTx("TX-1", "0.00", at: "10:00")]
        )
        #expect(result.discrepancies.isEmpty)
        #expect(result.summary.deltaByCurrency["USD"] == 0)
    }
}

// MARK: - Отсутствующие операции

@Suite("Reconciler — отсутствующие операции")
struct ReconcilerMissingTests {
    private let engine = Reconciler()

    @Test("Операция шлюза без пары — missingInBank")
    func missingInBank() throws {
        let result = try engine.reconcile(
            gateway: [try gatewayTx("TX-1", "99.99", currency: "EUR", at: "12:40")],
            bank: []
        )
        #expect(result.discrepancies.map(\.kind) == [.missingInBank])
        #expect(result.discrepancies.first?.bank == nil)
        #expect(result.summary.matchedCount == 0)
        #expect(result.summary.deltaByCurrency["EUR"] == decimal("99.99"))
    }

    @Test("Операция банка без пары — missingInGateway")
    func missingInGateway() throws {
        let result = try engine.reconcile(
            gateway: [],
            bank: [try bankTx("TX-1", "15.00", at: "13:00")]
        )
        #expect(result.discrepancies.map(\.kind) == [.missingInGateway])
        #expect(result.discrepancies.first?.gateway == nil)
        #expect(result.summary.deltaByCurrency["USD"] == decimal("-15.00"))
    }

    @Test("Две пустые стороны — пустой результат, а не падение")
    func emptyInputs() throws {
        let result = try engine.reconcile(gateway: [], bank: [])
        #expect(result.discrepancies.isEmpty)
        #expect(result.summary.gatewayCount == 0)
        #expect(result.summary.bankCount == 0)
        #expect(result.summary.matchedCount == 0)
        #expect(result.summary.countsByKind.isEmpty)
        #expect(result.summary.deltaByCurrency.isEmpty)
    }
}

// MARK: - Дубли

@Suite("Reconciler — дубли")
struct ReconcilerDuplicateTests {
    private let engine = Reconciler()

    @Test("Дубль на стороне шлюза: одно расхождение, лишняя копия не становится missingInBank")
    func duplicateOnGateway() throws {
        let result = try engine.reconcile(
            gateway: [
                try gatewayTx("TX-1005", "75.00", at: "14:00"),
                try gatewayTx("TX-1005", "75.00", at: "14:00")
            ],
            bank: [try bankTx("TX-1005", "75.00", at: "14:00")]
        )
        #expect(result.discrepancies.map(\.kind) == [.duplicate])
        #expect(result.summary.matchedCount == 1)
        #expect(result.summary.countsByKind[.missingInBank] == nil)
        #expect(result.discrepancies.first?.gateway?.side == .gateway)
    }

    @Test("Дубли на обеих сторонах сразу — по расхождению на каждую сторону")
    func duplicatesOnBothSides() throws {
        let result = try engine.reconcile(
            gateway: [
                try gatewayTx("TX-1", "10.00", at: "10:00"),
                try gatewayTx("TX-1", "10.00", at: "10:00")
            ],
            bank: [
                try bankTx("TX-1", "10.00", at: "10:00"),
                try bankTx("TX-1", "10.00", at: "10:00")
            ]
        )
        #expect(result.summary.countsByKind[.duplicate] == 2)
        #expect(result.discrepancies.count == 2)
        #expect(result.summary.matchedCount == 1)
        #expect(result.discrepancies.contains { $0.gateway != nil && $0.bank == nil })
        #expect(result.discrepancies.contains { $0.bank != nil && $0.gateway == nil })
    }

    @Test("Три копии одного идентификатора — по-прежнему одно расхождение")
    func tripleDuplicateIsOneDiscrepancy() throws {
        let result = try engine.reconcile(
            gateway: [
                try gatewayTx("TX-1", "10.00", at: "10:00"),
                try gatewayTx("TX-1", "10.00", at: "10:00"),
                try gatewayTx("TX-1", "10.00", at: "10:00")
            ],
            bank: [try bankTx("TX-1", "10.00", at: "10:00")]
        )
        #expect(result.discrepancies.map(\.kind) == [.duplicate])
        #expect(result.discrepancies.first?.note?.contains("3") == true)
        // Дельта считает все три копии: 30.00 − 10.00.
        #expect(result.summary.deltaByCurrency["USD"] == decimal("20.00"))
    }

    @Test("Дубль без пары в банке даёт и duplicate, и missingInBank")
    func duplicateWithoutCounterpart() throws {
        let result = try engine.reconcile(
            gateway: [
                try gatewayTx("TX-9", "10.00", at: "10:00"),
                try gatewayTx("TX-9", "10.00", at: "10:00")
            ],
            bank: []
        )
        #expect(Set(result.discrepancies.map(\.kind)) == [.duplicate, .missingInBank])
        #expect(result.discrepancies.count == 2)
        #expect(result.summary.matchedCount == 0)
    }
}

// MARK: - Фолбэк по сумме и дате

@Suite("Reconciler — фолбэк по сумме и дате")
struct ReconcilerFallbackTests {
    private let engine = Reconciler()

    @Test("Разные идентификаторы, совпали сумма и валюта, дата в пределах окна — пара найдена")
    func fallbackWithinWindow() throws {
        let result = try engine.reconcile(
            gateway: [try gatewayTx("TX-1007", "30.00", at: "16:00")],
            bank: [try bankTx("BNK-777", "30.00", at: "16:03")]
        )
        #expect(result.summary.matchedCount == 1)
        #expect(result.discrepancies.map(\.kind) == [.timeShift])
        #expect(result.discrepancies.first?.gateway?.externalId == "TX-1007")
        #expect(result.discrepancies.first?.bank?.externalId == "BNK-777")
    }

    @Test("Ровно на границе окна (300 с) — пара ещё находится")
    func fallbackAtBoundary() throws {
        let result = try engine.reconcile(
            gateway: [try gatewayTx("G", "30.00", at: "16:00:00")],
            bank: [try bankTx("B", "30.00", at: "16:05:00")]
        )
        #expect(result.summary.matchedCount == 1)
        #expect(result.discrepancies.map(\.kind) == [.timeShift])
    }

    @Test("На секунду дальше границы — пара уже не находится")
    func fallbackJustOutsideBoundary() throws {
        let result = try engine.reconcile(
            gateway: [try gatewayTx("G", "30.00", at: "16:00:00")],
            bank: [try bankTx("B", "30.00", at: "16:05:01")]
        )
        #expect(result.summary.matchedCount == 0)
        #expect(Set(result.discrepancies.map(\.kind)) == [.missingInBank, .missingInGateway])
    }

    @Test("Окно допуска настраивается")
    func customTolerance() throws {
        let gateway = [try gatewayTx("G", "30.00", at: "16:00")]
        let bank = [try bankTx("B", "30.00", at: "16:03")]
        let narrow = try engine.reconcile(
            gateway: gateway,
            bank: bank,
            options: ReconciliationOptions(timeTolerance: 60)
        )
        #expect(narrow.summary.matchedCount == 0)

        let wide = try engine.reconcile(
            gateway: gateway,
            bank: bank,
            options: ReconciliationOptions(timeTolerance: 600)
        )
        #expect(wide.summary.matchedCount == 1)
    }

    @Test("Из нескольких кандидатов берётся ближайший по времени, остальные остаются одни")
    func fallbackPicksNearest() throws {
        let result = try engine.reconcile(
            gateway: [try gatewayTx("G", "100.00", at: "10:00")],
            bank: [
                try bankTx("B-FAR", "100.00", at: "10:04"),
                try bankTx("B-NEAR", "100.00", at: "10:01")
            ]
        )
        #expect(result.summary.matchedCount == 1)
        let matched = result.discrepancies.first { $0.kind == .timeShift }
        #expect(matched?.bank?.externalId == "B-NEAR")
        let orphan = result.discrepancies.first { $0.kind == .missingInGateway }
        #expect(orphan?.bank?.externalId == "B-FAR")
        #expect(result.discrepancies.count == 2)
    }

    @Test("Когда за одну запись банка спорят две записи шлюза, побеждает ближайшая по времени")
    func fallbackResolvesCompetition() throws {
        let result = try engine.reconcile(
            gateway: [
                try gatewayTx("G-FAR", "100.00", at: "10:00"),
                try gatewayTx("G-NEAR", "100.00", at: "10:03")
            ],
            bank: [try bankTx("B", "100.00", at: "10:02")]
        )
        #expect(result.summary.matchedCount == 1)
        let matched = result.discrepancies.first { $0.kind == .timeShift }
        #expect(matched?.gateway?.externalId == "G-NEAR")
        let orphan = result.discrepancies.first { $0.kind == .missingInBank }
        #expect(orphan?.gateway?.externalId == "G-FAR")
    }

    @Test("Фолбэк не сводит разные валюты")
    func fallbackRequiresSameCurrency() throws {
        let result = try engine.reconcile(
            gateway: [try gatewayTx("G", "100.00", currency: "USD", at: "10:00")],
            bank: [try bankTx("B", "100.00", currency: "EUR", at: "10:01")]
        )
        #expect(result.summary.matchedCount == 0)
        #expect(Set(result.discrepancies.map(\.kind)) == [.missingInBank, .missingInGateway])
        #expect(result.summary.deltaByCurrency["USD"] == decimal("100.00"))
        #expect(result.summary.deltaByCurrency["EUR"] == decimal("-100.00"))
    }

    @Test("Фолбэк не сводит суммы, различающиеся на копейку")
    func fallbackRequiresExactAmount() throws {
        let result = try engine.reconcile(
            gateway: [try gatewayTx("G", "100.00", at: "10:00")],
            bank: [try bankTx("B", "100.01", at: "10:01")]
        )
        #expect(result.summary.matchedCount == 0)
        #expect(result.discrepancies.count == 2)
    }

    @Test("Фолбэк работает и на отрицательных суммах")
    func fallbackHandlesNegative() throws {
        let result = try engine.reconcile(
            gateway: [try gatewayTx("G", "-42.50", at: "10:00")],
            bank: [try bankTx("B", "-42.50", at: "10:02")]
        )
        #expect(result.summary.matchedCount == 1)
        #expect(result.discrepancies.map(\.kind) == [.timeShift])
    }

    @Test("Разные записи одной суммы: совпавшая дата не даёт расхождения")
    func fallbackWithEqualDatesIsNotDiscrepancy() throws {
        let result = try engine.reconcile(
            gateway: [try gatewayTx("G", "100.00", at: "10:00")],
            bank: [try bankTx("B", "100.00", at: "10:00")]
        )
        #expect(result.summary.matchedCount == 1)
        #expect(result.discrepancies.isEmpty)
    }
}

// MARK: - Денежная дельта

@Suite("Reconciler — денежная дельта")
struct ReconcilerDeltaTests {
    private let engine = Reconciler()

    @Test("Дельта считается по каждой валюте отдельно и не смешивает их")
    func deltaIsPerCurrency() throws {
        let result = try engine.reconcile(
            gateway: [
                try gatewayTx("A", "100.00", currency: "USD", at: "10:00"),
                try gatewayTx("B", "50.00", currency: "EUR", at: "11:00")
            ],
            bank: [
                try bankTx("A", "100.00", currency: "USD", at: "10:00"),
                try bankTx("C", "20.00", currency: "RUB", at: "12:00")
            ]
        )
        #expect(result.summary.deltaByCurrency["USD"] == 0)
        #expect(result.summary.deltaByCurrency["EUR"] == decimal("50.00"))
        #expect(result.summary.deltaByCurrency["RUB"] == decimal("-20.00"))
        #expect(result.summary.deltaByCurrency.count == 3)
    }

    @Test("Дельта считает все операции стороны, а не только расхождения")
    func deltaCountsEveryTransaction() throws {
        let result = try engine.reconcile(
            gateway: [
                try gatewayTx("A", "0.10", at: "10:00"),
                try gatewayTx("B", "0.20", at: "11:00")
            ],
            bank: [try bankTx("A", "0.10", at: "10:00")]
        )
        // 0.10 + 0.20 − 0.10 = 0.20 ровно, без хвоста от Double.
        #expect(result.summary.deltaByCurrency["USD"] == decimal("0.20"))
    }

    @Test("Очень большие суммы не теряют точность")
    func deltaKeepsPrecisionOnLargeAmounts() throws {
        let result = try engine.reconcile(
            gateway: [try gatewayTx("A", "99999999999.99", at: "10:00")],
            bank: [try bankTx("A", "99999999999.98", at: "10:00")]
        )
        #expect(result.summary.deltaByCurrency["USD"] == decimal("0.01"))
        #expect(result.discrepancies.map(\.kind) == [.amountMismatch])
    }
}

// MARK: - Эталон из fixtures/EXPECTED.md

@Suite("Reconciler — эталон EXPECTED.md")
struct ReconcilerFixtureTests {
    private let engine = Reconciler()

    private func makeGateway() throws -> [Transaction] {
        [
            try gatewayTx("TX-1001", "150.00", at: "10:15"),
            try gatewayTx("TX-1002", "-42.50", at: "11:02"),
            try gatewayTx("TX-1003", "99.99", currency: "EUR", at: "12:40"),
            try gatewayTx("TX-1005", "75.00", at: "14:00"),
            try gatewayTx("TX-1005", "75.00", at: "14:00"),
            try gatewayTx("TX-1006", "200.00", at: "15:00"),
            try gatewayTx("TX-1007", "30.00", at: "16:00")
        ]
    }

    private func makeBank() throws -> [Transaction] {
        [
            try bankTx("TX-1001", "150.00", at: "10:17"),
            try bankTx("TX-1002", "-42.00", at: "11:02"),
            try bankTx("TX-1004", "15.00", at: "13:00"),
            try bankTx("TX-1005", "75.00", at: "14:00"),
            try bankTx("TX-1006", "200.00", at: "15:00"),
            try bankTx("BNK-777", "30.00", at: "16:03")
        ]
    }

    @Test("Сводка совпадает с эталоном")
    func summaryMatchesFixture() throws {
        let result = try engine.reconcile(gateway: try makeGateway(), bank: try makeBank())
        #expect(result.summary.gatewayCount == 7)
        #expect(result.summary.bankCount == 6)
        #expect(result.summary.matchedCount == 5)
        #expect(result.summary.totalDiscrepancies == 6)
        #expect(result.summary.countsByKind == [
            .timeShift: 2,
            .amountMismatch: 1,
            .missingInBank: 1,
            .missingInGateway: 1,
            .duplicate: 1
        ])
    }

    @Test("Дельта совпадает с эталоном: 59.50 USD и 99.99 EUR")
    func deltaMatchesFixture() throws {
        let result = try engine.reconcile(gateway: try makeGateway(), bank: try makeBank())
        #expect(result.summary.deltaByCurrency["USD"] == decimal("59.50"))
        #expect(result.summary.deltaByCurrency["EUR"] == decimal("99.99"))
        #expect(result.summary.deltaByCurrency.count == 2)
    }

    @Test("Класс расхождения по каждому ключу совпадает с эталоном")
    func kindsMatchFixture() throws {
        let result = try engine.reconcile(gateway: try makeGateway(), bank: try makeBank())
        #expect(kinds(result, "TX-1001") == [.timeShift])
        #expect(kinds(result, "TX-1002") == [.amountMismatch])
        #expect(kinds(result, "TX-1003") == [.missingInBank])
        #expect(kinds(result, "TX-1004") == [.missingInGateway])
        #expect(kinds(result, "TX-1005") == [.duplicate])
        #expect(kinds(result, "TX-1006").isEmpty)
        #expect(kinds(result, "TX-1007") == [.timeShift])
    }

    @Test("TX-1007 сопоставлен фолбэком с BNK-777")
    func fallbackPairInFixture() throws {
        let result = try engine.reconcile(gateway: try makeGateway(), bank: try makeBank())
        let pair = result.discrepancies.first { $0.gateway?.externalId == "TX-1007" }
        #expect(pair?.kind == .timeShift)
        #expect(pair?.bank?.externalId == "BNK-777")
    }

    @Test("Порядок расхождений детерминирован — по времени операции")
    func orderIsDeterministic() throws {
        let result = try engine.reconcile(gateway: try makeGateway(), bank: try makeBank())
        #expect(result.discrepancies.map(\.externalId) == [
            "TX-1001", "TX-1002", "TX-1003", "TX-1004", "TX-1005", "TX-1007"
        ])
    }
}
