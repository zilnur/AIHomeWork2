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
        // Пояснение показывают бухгалтеру — оно должно называть обе стороны.
        let note = result.discrepancies.first?.note
        #expect(note?.contains("Шлюз") == true)
        #expect(note?.contains("банк") == true)
        #expect(note?.contains("расхождение") == true)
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

    // ОТМЕНА ПРЕЖНЕГО РЕШЕНИЯ. Раньше лишняя точная копия выбрасывалась
    // из сопоставления и намеренно НЕ становилась `missingInBank`. Агент
    // ломателя показал, чем это плохо: её сумма оставалась в денежной дельте,
    // а объясняющей строки в отчёте не было — деньги висели без причины.
    // Теперь в сопоставление идут все записи, и лишняя копия называется.
    @Test("Дубль на стороне шлюза: лишняя копия становится missingInBank")
    func duplicateOnGateway() throws {
        let result = try engine.reconcile(
            gateway: [
                try gatewayTx("TX-1005", "75.00", at: "14:00"),
                try gatewayTx("TX-1005", "75.00", at: "14:00")
            ],
            bank: [try bankTx("TX-1005", "75.00", at: "14:00")]
        )
        #expect(Set(result.discrepancies.map(\.kind)) == [.duplicate, .missingInBank])
        #expect(result.summary.matchedCount == 1)
        #expect(result.summary.countsByKind[.missingInBank] == 1)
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
        // По две записи с каждой стороны — сопоставляются обе пары,
        // «лишних» копий не остаётся.
        #expect(result.summary.matchedCount == 2)
        #expect(result.discrepancies.contains { $0.gateway != nil && $0.bank == nil })
        #expect(result.discrepancies.contains { $0.bank != nil && $0.gateway == nil })
    }

    @Test("Три копии одного идентификатора — один дубль и две неназванные копии")
    func tripleDuplicateIsOneDiscrepancy() throws {
        let result = try engine.reconcile(
            gateway: [
                try gatewayTx("TX-1", "10.00", at: "10:00"),
                try gatewayTx("TX-1", "10.00", at: "10:00"),
                try gatewayTx("TX-1", "10.00", at: "10:00")
            ],
            bank: [try bankTx("TX-1", "10.00", at: "10:00")]
        )
        // Один `duplicate` на идентификатор — независимо от числа копий.
        #expect(result.summary.countsByKind[.duplicate] == 1)
        // Две копии из трёх не нашли пары и названы поимённо.
        #expect(result.summary.countsByKind[.missingInBank] == 2)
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
        // Обе копии остались без пары, значит обе названы.
        #expect(result.summary.countsByKind[.missingInBank] == 2)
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

    // ОТМЕНА ПРЕЖНЕГО РЕШЕНИЯ. Раньше пара, сведённая вторым шагом при
    // совпавших датах, не давала ни одной строки: две несвязанные операции
    // молча гасили друг друга, и в отчёте не было даже их идентификаторов.
    // Нашёл агент-ломатель. Теперь такое сопоставление называется классом
    // `matchedByAmount` — это догадка, и человек обязан её увидеть.
    @Test("Разные записи одной суммы: совпадение по сумме названо, а не скрыто")
    func fallbackWithEqualDatesIsNamed() throws {
        let result = try engine.reconcile(
            gateway: [try gatewayTx("G", "100.00", at: "10:00")],
            bank: [try bankTx("B", "100.00", at: "10:00")]
        )
        #expect(result.summary.matchedCount == 1)
        #expect(result.discrepancies.map(\.kind) == [.matchedByAmount])
        let note = result.discrepancies.first?.note ?? ""
        #expect(note.contains("G") && note.contains("B"), "в пояснении нет обоих идентификаторов")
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

    @Test("Суммы в 11 знаков не теряют точность при вычитании")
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
        #expect(result.summary.totalDiscrepancies == 7)
        #expect(result.summary.countsByKind == [
            .timeShift: 2,
            .amountMismatch: 1,
            .missingInBank: 2,   // TX-1003 плюс лишняя копия TX-1005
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
        #expect(kinds(result, "TX-1005") == [.duplicate, .missingInBank])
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
            "TX-1001", "TX-1002", "TX-1003", "TX-1004", "TX-1005", "TX-1005", "TX-1007"
        ])
    }
}

// MARK: - Спорные места, зафиксированные после независимого ревью
//
// Здесь не проверка «как надо», а фиксация «как есть сейчас». Каждый случай
// спецификацией не покрыт, решение принято кодом, и если человек решит иначе —
// упадёт именно этот тест, а не что-то далёкое.

@Suite("Reconciler — поведение, не описанное в SPEC")
struct ReconcilerUnderspecifiedTests {
    private let engine = Reconciler()

    @Test("Фолбэк жадный: цепочка кандидатов может оставить пару несопоставленной")
    func fallbackIsGreedyNotMaximumMatching() throws {
        // Расстояния: G1–B1 = 60 с, G1–B2 = 120 с, G2–B1 = 180 с,
        // G2–B2 = 360 с — за окном. Жадный разбор берёт самую близкую пару
        // G1–B1 и оставляет без пары и G2, и B2. Раскладка «G1–B2 плюс G2–B1»
        // сопоставила бы обе, но SPEC прямо говорит: «берётся ближайший
        // по времени; остальные остаются несопоставленными» — то есть
        // проигравшие кандидаты и должны остаться одни.
        let result = try engine.reconcile(
            gateway: [
                try gatewayTx("G1", "100.00", at: "10:00"),
                try gatewayTx("G2", "100.00", at: "10:04")
            ],
            bank: [
                try bankTx("B1", "100.00", at: "10:01"),
                try bankTx("B2", "100.00", at: "09:58")
            ]
        )
        #expect(result.summary.matchedCount == 1)
        let matched = result.discrepancies.first { $0.kind == .timeShift }
        #expect(matched?.gateway?.externalId == "G1")
        #expect(matched?.bank?.externalId == "B1")
        #expect(result.discrepancies.first { $0.kind == .missingInBank }?.gateway?.externalId == "G2")
        #expect(result.discrepancies.first { $0.kind == .missingInGateway }?.bank?.externalId == "B2")
    }

    @Test("У неодинаковых копий дубля в пару идёт первая — порядок строк решает исход")
    func duplicatePairsFirstCopyByInputOrder() throws {
        // Вторая копия совпала бы с банком точь-в-точь, но в пару по
        // идентификатору идёт первая, и выходит amountMismatch, а вторая копия
        // становится missingInBank. Ничего не теряется, но кто с кем встанет
        // в пару, по-прежнему решает порядок строк в файле. Выбирать «лучшую»
        // копию SPEC не просит, и сам я такое правило не выдумываю.
        let result = try engine.reconcile(
            gateway: [
                try gatewayTx("TX-1", "100.00", at: "10:00"),
                try gatewayTx("TX-1", "250.00", at: "10:00")
            ],
            bank: [try bankTx("TX-1", "250.00", at: "10:00")]
        )
        #expect(result.summary.matchedCount == 1)
        #expect(Set(result.discrepancies.map(\.kind)) == [.duplicate, .amountMismatch, .missingInBank])
        let mismatch = result.discrepancies.first { $0.kind == .amountMismatch }
        #expect(mismatch?.gateway?.amount.amount == decimal("100.00"))
        let orphan = result.discrepancies.first { $0.kind == .missingInBank }
        #expect(orphan?.gateway?.amount.amount == decimal("250.00"))
        #expect(result.summary.deltaByCurrency["USD"] == decimal("100.00"))
    }

    @Test("Пустой externalId даёт ложный дубль, но обе операции остаются в отчёте")
    func emptyExternalIdLooksLikeDuplicate() throws {
        // SPEC требует externalId обязательным, но проверки этого нет ни в
        // Transaction, ни здесь. Если парсер пропустит пустое поле, две разные
        // операции будут выглядеть повтором одного идентификатора и дадут
        // лишнее расхождение duplicate. Обе при этом доходят до отчёта как
        // missingInBank — деньги и строки сходятся. Отсекать пустой
        // идентификатор должен импорт, это не моя зона, поэтому поведение
        // зафиксировано, а не изменено.
        let result = try engine.reconcile(
            gateway: [
                try gatewayTx("", "100.00", at: "10:00"),
                try gatewayTx("", "200.00", at: "11:00")
            ],
            bank: []
        )
        #expect(result.discrepancies.count == 3)
        #expect(result.summary.countsByKind[.duplicate] == 1)
        #expect(result.summary.countsByKind[.missingInBank] == 2)
        #expect(result.summary.deltaByCurrency["USD"] == decimal("300.00"))
    }

    @Test("Кандидаты фолбэка на равном расстоянии: побеждает первый по порядку строк")
    func fallbackTieGoesToInputOrder() throws {
        // Обе записи банка ровно в 60 секундах от операции шлюза. SPEC про
        // ничью молчит; код разрешает её по индексу входа, то есть по порядку
        // строк в CSV. Детерминировано, но перестановка строк меняет вердикт.
        let result = try engine.reconcile(
            gateway: [try gatewayTx("G", "100.00", at: "10:00")],
            bank: [
                try bankTx("B-EARLY", "100.00", at: "09:59"),
                try bankTx("B-LATE", "100.00", at: "10:01")
            ]
        )
        #expect(result.summary.matchedCount == 1)
        #expect(result.discrepancies.first { $0.kind == .timeShift }?.bank?.externalId == "B-EARLY")
        #expect(result.discrepancies.first { $0.kind == .missingInGateway }?.bank?.externalId == "B-LATE")
    }
}

@Suite("Reconciler — ни одна операция не исчезает из отчёта")
struct ReconcilerNoLostOperationsTests {
    private let engine = Reconciler()

    @Test("Копия дубля с другой суммой попадает в расхождения, а не пропадает")
    func duplicateCopyWithDifferentAmountIsReported() throws {
        // Найдено независимым ревьюером. Операция на 999.00 есть у шлюза
        // и её нет у банка — по букве SPEC это missingInBank. Если её
        // «поглотит» дубль, бухгалтер увидит дельту 999 USD и ни одной
        // строки, которая её объясняет.
        let result = try engine.reconcile(
            gateway: [
                try gatewayTx("TX-1", "10.00", at: "10:00"),
                try gatewayTx("TX-1", "999.00", at: "23:00")
            ],
            bank: [try bankTx("TX-1", "10.00", at: "10:00")]
        )
        #expect(result.summary.deltaByCurrency["USD"] == decimal("999.00"))
        #expect(Set(result.discrepancies.map(\.kind)) == [.duplicate, .missingInBank])
        let orphan = result.discrepancies.first { $0.kind == .missingInBank }
        #expect(orphan?.gateway?.amount.amount == decimal("999.00"))
        #expect(result.summary.matchedCount == 1)
    }

    // Решение отменено человеком после разбора агента-ломателя: лишняя копия
    // теперь называется, иначе её деньги висят в дельте без объяснения.
    @Test("Точная копия называется missingInBank, а не растворяется в дубле")
    func exactCopiesStayAbsorbed() throws {
        let result = try engine.reconcile(
            gateway: [
                try gatewayTx("TX-1005", "75.00", at: "14:00"),
                try gatewayTx("TX-1005", "75.00", at: "14:00")
            ],
            bank: [try bankTx("TX-1005", "75.00", at: "14:00")]
        )
        #expect(Set(result.discrepancies.map(\.kind)) == [.duplicate, .missingInBank])
        #expect(result.summary.matchedCount == 1)
    }
}

@Suite("Reconciler — пояснения к расхождениям")
struct ReconcilerNoteTests {
    private let engine = Reconciler()

    @Test("Пара, сведённая фолбэком, называет оба идентификатора")
    func fallbackNoteNamesBothIds() throws {
        // В списке расхождений виден только externalId шлюза (так устроен
        // контракт Discrepancy), поэтому банковский обязан быть в пояснении.
        let result = try engine.reconcile(
            gateway: [try gatewayTx("TX-1007", "30.00", at: "16:00")],
            bank: [try bankTx("BNK-777", "30.00", at: "16:03")]
        )
        let note = result.discrepancies.first?.note
        #expect(note?.contains("TX-1007") == true)
        #expect(note?.contains("BNK-777") == true)
        #expect(note?.contains("3 мин") == true)
    }

    @Test("Пара по идентификатору не пишет про сопоставление по сумме")
    func idPairNoteStaysShort() throws {
        let result = try engine.reconcile(
            gateway: [try gatewayTx("TX-1", "30.00", at: "16:00")],
            bank: [try bankTx("TX-1", "30.00", at: "16:03")]
        )
        #expect(result.discrepancies.first?.note == "Даты различаются: 3 мин")
    }

    @Test("Сдвиг меньше секунды не описывается как «0 с»")
    func subSecondShiftIsNotZero() throws {
        let moment = at("10:00:00")
        let result = try engine.reconcile(
            gateway: [Transaction(
                externalId: "TX-1",
                amount: try Money(amountString: "10.00", currency: "USD"),
                date: moment,
                side: .gateway
            )],
            bank: [Transaction(
                externalId: "TX-1",
                amount: try Money(amountString: "10.00", currency: "USD"),
                date: moment.addingTimeInterval(0.4),
                side: .bank
            )]
        )
        #expect(result.discrepancies.map(\.kind) == [.timeShift])
        #expect(result.discrepancies.first?.note == "Даты различаются: меньше секунды")
    }
}

// MARK: - Объём

@Suite("Reconciler — объём")
struct ReconcilerScaleTests {

    private let engine = Reconciler()

    /// Фолбэк не должен становиться квадратичным.
    ///
    /// Тест живёт в **основном** прогоне намеренно. Он родился в сюите
    /// агента-ломателя, и там же чуть не остался — а она выключена без
    /// `RECON_BREAKER=1`, то есть единственная защита главной правки домена
    /// показывалась в логах прогона как `skipped`. Вернуть в цикл разбора
    /// кучи линейный поиск можно было бы при полностью зелёном `swift test`.
    /// Нашёл независимый ревьюер.
    ///
    /// Шаг между операциями — 10 с, сдвиг банка — 1 с. Так у каждой записи
    /// шлюза ровно один ближайший кандидат (1 с против 9 с до соседнего),
    /// и ничьих по расстоянию нет. Первая версия теста ставила шаг 0.01 с
    /// и сдвиг 0.005 с — там каждая запись оказывалась равноудалена от двух
    /// банковских, жадный разбор упирался в ничью, и одна пара из 40 000
    /// не сходилась. Замеру это не мешало, но проверка «сошлись все пары»
    /// проверяла тогда везение, а не движок.
    ///
    /// Замер на этой машине: 27,2 с до правки, 0,7 с после. Порог взят
    /// с большим запасом — он ловит возврат квадратичности, а не следит
    /// за долями секунды: настенное время зависит от загрузки машины.
    @Test("40 000 операций с одной суммой — извлечение из кучи не линейное",
          .timeLimit(.minutes(1)))
    func heapLookupIsNotLinear() throws {
        let count = 40_000
        let base = at("10:00")
        let amount = try Money(amountString: "100.00", currency: "USD")
        let gateway = (0..<count).map {
            Transaction(
                externalId: "G-\($0)",
                amount: amount,
                date: base.addingTimeInterval(Double($0) * 10),
                side: .gateway
            )
        }
        let bank = (0..<count).map {
            Transaction(
                externalId: "B-\($0)",
                amount: amount,
                date: base.addingTimeInterval(Double($0) * 10 + 1),
                side: .bank
            )
        }

        let started = Date()
        let result = try engine.reconcile(gateway: gateway, bank: bank)
        let elapsed = Date().timeIntervalSince(started)

        // Все пары обязаны сойтись — иначе замеряли бы не то.
        #expect(result.summary.matchedCount == count)
        #expect(elapsed < 5, "сверка 40000×40000 заняла \(String(format: "%.1f", elapsed)) с")
    }
}
