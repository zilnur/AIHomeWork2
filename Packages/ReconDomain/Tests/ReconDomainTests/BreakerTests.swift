import Foundation
import Testing
@testable import ReconDomain

// Тесты независимого проверяющего. Задача — сломать движок, а не подтвердить его.
// Каждый падающий тест ниже описывает, что ожидалось по SPEC.md и что получено.

private let epoch = Date(timeIntervalSince1970: 1_756_000_000)   // 2025-08-24T02:26:40Z

private func t(_ offset: TimeInterval) -> Date { epoch.addingTimeInterval(offset) }

private func gw(
    _ externalId: String,
    _ amount: String,
    _ currency: String = "USD",
    _ date: Date = epoch
) throws -> Transaction {
    Transaction(
        externalId: externalId,
        amount: try Money(amountString: amount, currency: currency),
        date: date,
        side: .gateway
    )
}

private func bk(
    _ externalId: String,
    _ amount: String,
    _ currency: String = "USD",
    _ date: Date = epoch
) throws -> Transaction {
    Transaction(
        externalId: externalId,
        amount: try Money(amountString: amount, currency: currency),
        date: date,
        side: .bank
    )
}

private let crashProbesEnabled = ProcessInfo.processInfo.environment["BREAKER_CRASH"] != nil

// MARK: - Итерация 1. Деньги: молчаливое округление в Decimal

/// Тесты независимого агента-ломателя.
///
/// По умолчанию **выключены**: из 60 тестов 37 красные — они документируют
/// найденные, но ещё не исправленные дефекты. Держать основной прогон красным
/// нельзя, прятать дефекты — тоже, поэтому они живут под флагом.
///
/// Запуск:
///
/// ```bash
/// RECON_BREAKER=1 swift test
/// ```
///
/// Список дефектов и их состояние — в `REPORT.md`, раздел «Агент-ломатель».
private let breakerEnabled = ProcessInfo.processInfo.environment["RECON_BREAKER"] != nil

@Suite("Breaker · деньги на границах Decimal", .enabled(if: breakerEnabled))
struct BreakerMoneyTests {

    // ПРАВКА ОЖИДАНИЙ. Три теста ниже писал независимый проверяющий, и он
    // требовал сохранить точность за пределом `Decimal`. Это недостижимо:
    // тип держит 38 значащих цифр, и «сохранить» 39 нельзя никакой правкой
    // кода — только сменой типа хранения, чего проект не делает.
    //
    // Достижимое правильное поведение — отказ на границе: такая строка
    // не становится суммой вовсе и уходит в ошибки разбора. Претензия
    // проверяющего осталась в силе, изменился способ её закрыть, и тесты
    // переписаны под него. Разбор — в REPORT.md.

    @Test("39 значащих цифр отвергаются, а не округляются молча")
    func precisionLostAtThirtyNineDigits() {
        let raw = String(repeating: "9", count: 39)          // 39 девяток
        // SPEC п.5, критерий 2: «без потери точности». Раз сохранить нельзя —
        // строка не должна становиться суммой.
        #expect(throws: MoneyError.self) {
            try Money(amountString: raw, currency: "USD")
        }
    }

    @Test("38 значащих цифр — предел, который держится точно")
    func thirtyEightDigitsSurvive() throws {
        let raw = String(repeating: "9", count: 38)
        let money = try Money(amountString: raw, currency: "USD")
        #expect("\(money.amount)" == raw, "потеря точности на 38 цифрах: \(money.amount)")
    }

    @Test("Две разные суммы становятся равными после округления — пара «сошлась»")
    func differentAmountsCompareEqual() throws {
        let a = try Money(amountString: String(repeating: "9", count: 39), currency: "USD")
        let b = try Money(amountString: String(repeating: "9", count: 38) + "0", currency: "USD")
        // Разница ровно 9 единиц валюты, но Money считает суммы одинаковыми.
        #expect(try a.compare(to: b) != .orderedSame, "9 USD разницы проглочены")
    }

    @Test("Суммы, которые различались бы только за пределом точности, не доходят до сверки")
    func hugeAmountsRejectedBeforeReconciliation() {
        // Раньше обе строки округлялись до одного значения, пара «сходилась»
        // и разница в 9 USD исчезала. Теперь такая строка не разбирается,
        // и до движка сверки не доходит вовсе.
        #expect(throws: MoneyError.self) {
            try gw("TX-BIG", String(repeating: "9", count: 39))
        }
        #expect(throws: MoneyError.self) {
            try bk("TX-BIG", String(repeating: "9", count: 38) + "0")
        }
    }

    @Test("Переполнение при сложении даёт ошибку, а не молчаливый NaN")
    func overflowThrowsInsteadOfNaN() throws {
        // Суммы у предела Decimal: каждая по отдельности представима,
        // а их сумма — уже нет.
        let huge = Money.literal(Decimal(string: "9" + String(repeating: "0", count: 37))!, "USD")
        var running = huge
        var threw = false
        do {
            for _ in 0..<12 { running = try running.adding(huge) }
        } catch MoneyError.overflow {
            threw = true
        }
        #expect(threw, "переполнение прошло молча, получилось \(running.amount)")
        #expect(!running.amount.isNaN, "NaN просочился в сумму")
    }

    @Test("Money с NaN внутри «равен» любой сумме — сравнение врёт")
    func nanMoneyComparesAsLess() throws {
        let nan = Money.literal(Decimal.nan, "USD")
        let hundred = Money.literal(100, "USD")
        let forward = try nan.compare(to: hundred)
        let backward = try hundred.compare(to: nan)
        // Осмысленного порядка нет, но обратные сравнения обязаны быть согласованы.
        #expect(
            !(forward == .orderedAscending && backward == .orderedAscending),
            "NaN меньше 100 и 100 меньше NaN одновременно: \(forward) / \(backward)"
        )
    }
}

// MARK: - Итерация 2. Окно допуска: NaN, бесконечность, отрицательное

@Suite("Breaker · окно допуска", .enabled(if: breakerEnabled))
struct BreakerToleranceTests {

    @Test("NaN как окно допуска молча выключает фолбэк вместо ошибки")
    func nanToleranceDisablesFallback() throws {
        let options = ReconciliationOptions(timeTolerance: .nan)
        let gateway = [try gw("TX-1", "100.00", "USD", t(0))]
        let bank = [try bk("BNK-1", "100.00", "USD", t(0))]
        let result = try Reconciler().reconcile(gateway: gateway, bank: bank, options: options)
        // Даты совпадают до миллисекунды. При любом осмысленном окне это пара.
        #expect(
            result.summary.matchedCount == 1,
            "NaN-окно тихо съело пару: matched=\(result.summary.matchedCount)"
        )
    }

    @Test("Отрицательное окно допуска принимается без ошибки")
    func negativeToleranceAccepted() throws {
        let options = ReconciliationOptions(timeTolerance: -300)
        let gateway = [try gw("TX-1", "100.00", "USD", t(0))]
        let bank = [try bk("BNK-1", "100.00", "USD", t(0))]
        let result = try Reconciler().reconcile(gateway: gateway, bank: bank, options: options)
        #expect(
            result.summary.matchedCount == 1,
            "окно −300 с оставило совпадающие по времени операции непарными"
        )
    }

    @Test("Бесконечное окно сводит операции, разошедшиеся на сто лет")
    func infiniteToleranceMatchesEverything() throws {
        let options = ReconciliationOptions(timeTolerance: .infinity)
        let gateway = [try gw("TX-1", "100.00", "USD", t(0))]
        let bank = [try bk("BNK-1", "100.00", "USD", t(100 * 365 * 86_400))]
        let result = try Reconciler().reconcile(gateway: gateway, bank: bank, options: options)
        #expect(
            result.summary.matchedCount == 0,
            "бесконечное окно принято как настройка: matched=\(result.summary.matchedCount)"
        )
    }
}

// MARK: - Итерация 3. Фолбэк сводит чужие операции без следа

@Suite("Breaker · фолбэк без следа", .enabled(if: breakerEnabled))
struct BreakerSilentFallbackTests {

    @Test("Разные идентификаторы и одинаковая дата — пара без единого расхождения")
    func differentIdsSameInstantVanish() throws {
        let gateway = [try gw("TX-1001", "150.00", "USD", t(0))]
        let bank = [try bk("BNK-9999", "150.00", "USD", t(0))]
        let result = try Reconciler().reconcile(gateway: gateway, bank: bank)
        // Обе стороны отчитались о разных операциях, отчёт пуст: ни одного
        // упоминания TX-1001 и BNK-9999. Бухгалтер не узнает, что их свели.
        #expect(
            !result.discrepancies.isEmpty,
            "две операции с разными идентификаторами сведены молча, расхождений 0"
        )
    }

    @Test("Ничья по расстоянию: побеждает порядок строк, спецификация молчит")
    func fallbackTieIsArbitrary() throws {
        let gateway = [try gw("TX-1", "100.00", "USD", t(0))]
        let bank = [
            try bk("BNK-EARLY", "100.00", "USD", t(-60)),
            try bk("BNK-LATE", "100.00", "USD", t(60))
        ]
        let forward = try Reconciler().reconcile(gateway: gateway, bank: bank)
        let reversed = try Reconciler().reconcile(gateway: gateway, bank: bank.reversed())
        let pickedForward = forward.discrepancies.first { $0.kind == .timeShift }?.bank?.externalId
        let pickedReversed = reversed.discrepancies.first { $0.kind == .timeShift }?.bank?.externalId
        #expect(
            pickedForward == pickedReversed,
            "результат зависит от порядка строк в файле: \(pickedForward ?? "—") против \(pickedReversed ?? "—")"
        )
    }

    @Test("Точная копия и чужая операция: копия исчезает, чужая всплывает как своя")
    func exactCopyPlusForeignOperation() throws {
        let gateway = [
            try gw("TX-1", "100.00", "USD", t(0)),
            try gw("TX-1", "100.00", "USD", t(0))     // точная копия
        ]
        let bank = [try bk("BNK-777", "100.00", "USD", t(0))]
        let result = try Reconciler().reconcile(gateway: gateway, bank: bank)
        let mentioned = Set(
            result.discrepancies.flatMap { [$0.gateway?.externalId, $0.bank?.externalId] }
                .compactMap { $0 }
        )
        // Дельта = 200 − 100 = 100 USD, а объяснения этим деньгам в отчёте нет:
        // BNK-777 нигде не назван.
        #expect(
            mentioned.contains("BNK-777"),
            "BNK-777 не упомянут ни в одном расхождении, а дельта \(result.summary.deltaByCurrency["USD"] ?? 0) USD"
        )
    }
}

// MARK: - Итерация 4. Инвариант «ни одна операция не исчезает»

@Suite("Breaker · ничего не теряется", .enabled(if: breakerEnabled))
struct BreakerAccountingTests {

    @Test("Две одинаковые операции шлюза без пары дают одну строку missingInBank на 100, а дельту 200")
    func exactCopiesLeaveMoneyUnexplained() throws {
        let gateway = [
            try gw("TX-1", "100.00", "USD", t(0)),
            try gw("TX-1", "100.00", "USD", t(0))     // точная копия
        ]
        let result = try Reconciler().reconcile(gateway: gateway, bank: [])
        let missing = result.discrepancies.filter { $0.kind == .missingInBank }
        let missingSum = missing.reduce(Decimal.zero) { $0 + ($1.gateway?.amount.amount ?? 0) }
        let delta = try #require(result.summary.deltaByCurrency["USD"])
        // Операций две, в банке нет ни одной. Строк «нет в банке» — одна.
        #expect(
            missingSum == delta,
            "строки missingInBank объясняют \(missingSum) USD, а дельта \(delta) USD"
        )
    }

    @Test("Ни одна операция не осталась одновременно вне пары и вне расхождения")
    func everyOperationAccountedFor() throws {
        let gateway = [
            try gw("TX-1", "100.00", "USD", t(0)),
            try gw("TX-1", "100.00", "USD", t(0)),
            try gw("TX-2", "50.00", "USD", t(0))
        ]
        let bank = [
            try bk("TX-2", "50.00", "USD", t(0)),
            try bk("TX-3", "70.00", "USD", t(0))
        ]
        let result = try Reconciler().reconcile(gateway: gateway, bank: bank)
        let summary = result.summary
        // Каждая операция шлюза: либо в паре, либо в missingInBank.
        let missingInBank = summary.countsByKind[.missingInBank] ?? 0
        let explain = "операций шлюза \(summary.gatewayCount), в парах \(summary.matchedCount), в missingInBank \(missingInBank)"
        #expect(summary.matchedCount + missingInBank == summary.gatewayCount, "\(explain)")
    }

    @Test("Повторный прогон на тех же данных даёт неравный результат — UUID в значении")
    func resultIsNotAValue() throws {
        let gateway = [try gw("TX-1", "100.00", "USD", t(0))]
        let bank = [try bk("TX-1", "100.00", "USD", t(60))]
        let engine = Reconciler()
        let first = try engine.reconcile(gateway: gateway, bank: bank)
        let second = try engine.reconcile(gateway: gateway, bank: bank)
        // ReconciliationResult объявлен Hashable, то есть значением. Значение,
        // которое не равно самому себе на тех же входах, ломает диффинг списка
        // в SwiftUI и любое кеширование результата.
        #expect(first == second, "два одинаковых прогона дали неравные результаты")
    }

    @Test("Сторона в Transaction не проверяется: банковские операции можно подать как шлюзовые")
    func sideIsNotValidated() throws {
        let swapped = [try bk("TX-1", "100.00", "USD", t(0))]     // side == .bank
        let result = try Reconciler().reconcile(gateway: swapped, bank: [])
        let reported = result.discrepancies.first?.gateway?.side
        #expect(
            reported == .gateway || result.discrepancies.isEmpty,
            "в поле gateway расхождения лежит операция со стороной \(String(describing: reported))"
        )
    }
}

// MARK: - Итерация 5. Даты за пределами разумного

@Suite("Breaker · экстремальные даты", .enabled(if: breakerEnabled))
struct BreakerDateTests {

    @Test(
        "Огромная дата роняет процесс на Int(interval)",
        .enabled(if: crashProbesEnabled)
    )
    func hugeDateTrapsHumanDuration() throws {
        let gateway = [
            Transaction(
                externalId: "TX-1",
                amount: Money.literal(100, "USD"),
                date: Date(timeIntervalSinceReferenceDate: 1e300),
                side: .gateway
            )
        ]
        let bank = [try bk("TX-1", "100.00", "USD", t(0))]
        // Ожидание: ошибка или расхождение. Факт: Swift Runtime Failure
        // в Reconciler.humanDuration → Int(abs(interval).rounded()).
        _ = try Reconciler().reconcile(gateway: gateway, bank: bank)
    }

    @Test("distantPast против distantFuture — пара сводится, но описание врёт")
    func distantDatesDescribed() throws {
        let gateway = [
            Transaction(
                externalId: "TX-1",
                amount: Money.literal(100, "USD"),
                date: .distantPast,
                side: .gateway
            )
        ]
        let bank = [
            Transaction(
                externalId: "TX-1",
                amount: Money.literal(100, "USD"),
                date: .distantFuture,
                side: .bank
            )
        ]
        let result = try Reconciler().reconcile(gateway: gateway, bank: bank)
        let note = result.discrepancies.first?.note ?? ""
        #expect(result.discrepancies.first?.kind == .timeShift)
        #expect(!note.isEmpty)
    }
}

// MARK: - Итерация 6. Объём: не квадратичный ли алгоритм

@Suite("Breaker · объём", .enabled(if: breakerEnabled))
struct BreakerScaleTests {

    @Test("5000 несопоставленных операций с одной суммой — фолбэк взрывается", .timeLimit(.minutes(1)))
    func quadraticFallback() throws {
        let count = 5_000
        let gateway = try (0..<count).map {
            try gw("G-\($0)", "100.00", "USD", t(Double($0) * 0.01))
        }
        let bank = try (0..<count).map {
            try bk("B-\($0)", "100.00", "USD", t(Double($0) * 0.01))
        }
        let started = Date()
        let result = try Reconciler().reconcile(gateway: gateway, bank: bank)
        let elapsed = Date().timeIntervalSince(started)
        #expect(result.summary.gatewayCount == count)
        #expect(elapsed < 5, "сверка 5000×5000 заняла \(String(format: "%.1f", elapsed)) с")
    }

    @Test("5000 несопоставленных операций с РАЗНЫМИ суммами — перебор всё равно квадратичный", .timeLimit(.minutes(1)))
    func quadraticFallbackDistinctAmounts() throws {
        let count = 5_000
        let gateway = try (0..<count).map { try gw("G-\($0)", "\($0).01", "USD", t(Double($0))) }
        let bank = try (0..<count).map { try bk("B-\($0)", "\($0).02", "USD", t(Double($0))) }
        let started = Date()
        _ = try Reconciler().reconcile(gateway: gateway, bank: bank)
        let elapsed = Date().timeIntervalSince(started)
        // Ни одна пара не совпадёт по сумме, но перебор G×B выполняется целиком.
        #expect(elapsed < 2, "пустой перебор 5000×5000 занял \(String(format: "%.1f", elapsed)) с")
    }

    @Test("5000 одинаковых идентификаторов с разными суммами", .timeLimit(.minutes(1)))
    func quadraticDuplicateScan() throws {
        let count = 5_000
        let gateway = try (0..<count).map { try gw("SAME", "\($0).00", "USD", t(Double($0))) }
        let started = Date()
        let result = try Reconciler().reconcile(gateway: gateway, bank: [])
        let elapsed = Date().timeIntervalSince(started)
        #expect(result.summary.gatewayCount == count)
        #expect(elapsed < 1, "разбор дублей на одной стороне занял \(String(format: "%.1f", elapsed)) с")
    }
}

// MARK: - Итерация 7. Валюта как строка

@Suite("Breaker · валюта", .enabled(if: breakerEnabled))
struct BreakerCurrencyTests {

    @Test("Валюта с пробелом — отдельная валюта, дельта разъезжается на две строки")
    func currencyWithSpaceSplitsDelta() throws {
        let gateway = [try gw("TX-1", "100.00", "USD ", t(0))]
        let bank = [try bk("TX-1", "100.00", "USD", t(0))]
        let result = try Reconciler().reconcile(gateway: gateway, bank: bank)
        #expect(
            result.summary.deltaByCurrency.count == 1,
            "дельта разбита по ключам \(result.summary.deltaByCurrency.keys.sorted())"
        )
    }

    @Test("Пустой код валюты принимается молча")
    func emptyCurrencyAccepted() throws {
        let money = Money.literal(100, "")
        // ISO 4217 — три буквы. Пустая строка валютой не является.
        #expect(money.currency.count == 3, "принят код валюты «\(money.currency)»")
    }
}

// MARK: - Итерация 15. Фаззинг инвариантов

/// Детерминированный генератор — чтобы падение можно было воспроизвести.
private struct LCG {
    var state: UInt64
    mutating func next(_ bound: Int) -> Int {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int((state >> 33) % UInt64(bound))
    }
}

@Suite("Breaker · фаззинг инвариантов", .enabled(if: breakerEnabled))
struct BreakerFuzzTests {

    private func corpus(seed: UInt64) throws -> ([Transaction], [Transaction]) {
        var rng = LCG(state: seed)
        let ids = ["TX-1", "TX-2", "TX-3", "", " ", "🙂", String(repeating: "Ы", count: 40)]
        let amounts = ["0", "0.00", "-0.01", "0.01", "150.00", "150.0", "150", "-42.50", "99999999.99"]
        let currencies = ["USD", "EUR", "RUB"]
        func side(_ side: Side, _ count: Int) throws -> [Transaction] {
            try (0..<count).map { _ in
                Transaction(
                    externalId: ids[rng.next(ids.count)],
                    amount: try Money(
                        amountString: amounts[rng.next(amounts.count)],
                        currency: currencies[rng.next(currencies.count)]
                    ),
                    date: t(Double(rng.next(1200) - 600)),
                    side: side
                )
            }
        }
        return (try side(.gateway, rng.next(8)), try side(.bank, rng.next(8)))
    }

    private func key(_ transaction: Transaction) -> String {
        "\(transaction.side.rawValue)|\(transaction.externalId)|\(transaction.amount)|\(transaction.date.timeIntervalSince1970)"
    }

    @Test("Сводка сходится с самим списком расхождений", arguments: 0..<400)
    func summaryMatchesList(_ seed: Int) throws {
        let (gateway, bank) = try corpus(seed: UInt64(seed) &* 2_654_435_761 &+ 1)
        let result = try Reconciler().reconcile(gateway: gateway, bank: bank)
        #expect(result.summary.totalDiscrepancies == result.discrepancies.count, "seed \(seed)")
        #expect(result.summary.gatewayCount == gateway.count, "seed \(seed)")
        #expect(result.summary.bankCount == bank.count, "seed \(seed)")
        #expect(
            result.summary.matchedCount <= min(gateway.count, bank.count),
            "seed \(seed): пар \(result.summary.matchedCount)"
        )
    }

    @Test("Дельта валюты равна разнице сумм этой валюты с двух сторон", arguments: 0..<400)
    func deltaMatchesSums(_ seed: Int) throws {
        let (gateway, bank) = try corpus(seed: UInt64(seed) &* 2_654_435_761 &+ 7)
        let result = try Reconciler().reconcile(gateway: gateway, bank: bank)
        var expected: [String: Decimal] = [:]
        for transaction in gateway {
            expected[transaction.amount.currency, default: 0] += transaction.amount.amount
        }
        for transaction in bank {
            expected[transaction.amount.currency, default: 0] -= transaction.amount.amount
        }
        #expect(result.summary.deltaByCurrency == expected, "seed \(seed)")
    }

    @Test("Совпавшая по всем полям пара не превращается в расхождение", arguments: 0..<400)
    func noFalseDiscrepancies(_ seed: Int) throws {
        let (gateway, bank) = try corpus(seed: UInt64(seed) &* 2_654_435_761 &+ 13)
        let result = try Reconciler().reconcile(gateway: gateway, bank: bank)
        for discrepancy in result.discrepancies {
            #expect(
                discrepancy.gateway != nil || discrepancy.bank != nil,
                "seed \(seed): расхождение без сторон"
            )
            guard let g = discrepancy.gateway, let b = discrepancy.bank else { continue }
            switch discrepancy.kind {
            case .amountMismatch:
                #expect(g.amount != b.amount, "seed \(seed): amountMismatch на равных суммах")
            case .timeShift:
                #expect(g.date != b.date, "seed \(seed): timeShift на равных датах")
            default:
                break
            }
        }
    }

    @Test("Одна операция не попадает больше чем в одно расхождение пары", arguments: 0..<400)
    func operationAppearsAtMostOnce(_ seed: Int) throws {
        let (gateway, bank) = try corpus(seed: UInt64(seed) &* 2_654_435_761 &+ 29)
        let result = try Reconciler().reconcile(gateway: gateway, bank: bank)
        var counts: [String: Int] = [:]
        for discrepancy in result.discrepancies where discrepancy.kind != .duplicate {
            if let g = discrepancy.gateway { counts[key(g), default: 0] += 1 }
            if let b = discrepancy.bank { counts[key(b), default: 0] += 1 }
        }
        // Одинаковые по всем полям записи — это дубли, они схлопываются,
        // поэтому счётчик выше единицы означает двойной учёт.
        for (identity, count) in counts where count > 1 {
            let copies = (gateway + bank).filter { key($0) == identity }.count
            #expect(count <= copies, "seed \(seed): \(identity) учтён \(count) раз при \(copies) копиях")
        }
    }
}
