import Foundation

/// Движок сверки выгрузки шлюза с выпиской банка.
///
/// Реализует правила из `SPEC.md`, раздел «Правила сверки»:
///
/// 0. **Дубли.** Если один `externalId` встречается на стороне больше одного
///    раза — это `duplicate`. В сопоставлении участвует только первая запись,
///    остальные копии считаются учтёнными этим расхождением и не превращаются
///    в «нет на другой стороне».
/// 1. **По идентификатору.** Совпал `externalId` — пара найдена. Окно допуска
///    по времени здесь не действует: идентификатор сильнее даты.
/// 2. **Фолбэк.** Для оставшихся: совпали валюта и сумма, а даты отличаются
///    не более чем на окно допуска (границу включительно). Из нескольких
///    кандидатов берётся ближайший по времени; остальные остаются одни.
///
/// Пара даёт не больше одного расхождения: `amountMismatch` старше `timeShift`.
/// Пара, у которой совпали сумма, валюта и дата, в результат не попадает.
///
/// Денежная дельта считается по **всем** операциям стороны, отдельно по каждой
/// валюте. Разные валюты не складываются и не сравниваются — только `Decimal`
/// внутри `Money`, ни одного числа с плавающей точкой в деньгах.
public struct Reconciler: ReconciliationEngine {

    public init() {}

    public func reconcile(
        gateway: [Transaction],
        bank: [Transaction],
        options: ReconciliationOptions
    ) throws -> ReconciliationResult {
        var discrepancies: [Discrepancy] = []

        // Шаг 0. Дубли внутри каждой стороны.
        let gatewayScan = scanDuplicates(in: gateway, side: .gateway)
        let bankScan = scanDuplicates(in: bank, side: .bank)
        discrepancies += gatewayScan.duplicates
        discrepancies += bankScan.duplicates

        // Шаг 1. Сопоставление по идентификатору.
        var pairs: [(gateway: Int, bank: Int)] = []
        var unmatchedGateway: [Int] = []
        var matchedBank: Set<Int> = []

        var bankByExternalId: [String: Int] = [:]
        for index in bankScan.primary {
            bankByExternalId[bank[index].externalId] = index
        }

        for index in gatewayScan.primary {
            if let bankIndex = bankByExternalId[gateway[index].externalId] {
                pairs.append((gateway: index, bank: bankIndex))
                matchedBank.insert(bankIndex)
            } else {
                unmatchedGateway.append(index)
            }
        }
        let unmatchedBank = bankScan.primary.filter { !matchedBank.contains($0) }

        // Шаг 2. Фолбэк по сумме, валюте и дате.
        let candidates = try fallbackCandidates(
            gateway: gateway,
            bank: bank,
            gatewayIndices: unmatchedGateway,
            bankIndices: unmatchedBank,
            tolerance: options.timeTolerance
        )
        var takenGateway: Set<Int> = []
        var takenBank: Set<Int> = []
        for candidate in candidates {
            guard !takenGateway.contains(candidate.gateway),
                  !takenBank.contains(candidate.bank) else { continue }
            pairs.append((gateway: candidate.gateway, bank: candidate.bank))
            takenGateway.insert(candidate.gateway)
            takenBank.insert(candidate.bank)
        }

        // Расхождения по сопоставленным парам.
        for pair in pairs {
            if let discrepancy = try classify(gateway: gateway[pair.gateway], bank: bank[pair.bank]) {
                discrepancies.append(discrepancy)
            }
        }

        // Всё, что осталось без пары.
        for index in unmatchedGateway where !takenGateway.contains(index) {
            discrepancies.append(
                Discrepancy(
                    kind: .missingInBank,
                    gateway: gateway[index],
                    note: "Операции нет в выписке банка"
                )
            )
        }
        for index in unmatchedBank where !takenBank.contains(index) {
            discrepancies.append(
                Discrepancy(
                    kind: .missingInGateway,
                    bank: bank[index],
                    note: "Операции нет в выгрузке шлюза"
                )
            )
        }

        discrepancies.sort(by: Self.isOrderedBefore)

        let summary = ReconciliationSummary(
            gatewayCount: gateway.count,
            bankCount: bank.count,
            matchedCount: pairs.count,
            countsByKind: Dictionary(grouping: discrepancies, by: \.kind).mapValues(\.count),
            deltaByCurrency: try deltaByCurrency(gateway: gateway, bank: bank)
        )
        return ReconciliationResult(summary: summary, discrepancies: discrepancies)
    }
}

// MARK: - Дубли

private extension Reconciler {

    /// Результат разбора одной стороны на «первые» записи и дубли.
    struct DuplicateScan {
        /// Индексы записей, участвующих в сопоставлении: по одной на `externalId`,
        /// в порядке первого появления.
        let primary: [Int]
        /// Готовые расхождения класса `duplicate`.
        let duplicates: [Discrepancy]
    }

    /// Находит повторы `externalId` внутри одной стороны.
    ///
    /// На каждый повторяющийся идентификатор — ровно одно расхождение,
    /// независимо от числа копий: дубль это свойство идентификатора,
    /// а не отдельной строки.
    func scanDuplicates(in transactions: [Transaction], side: Side) -> DuplicateScan {
        var counts: [String: Int] = [:]
        var firstIndex: [String: Int] = [:]
        var order: [String] = []
        var primary: [Int] = []

        for (index, transaction) in transactions.enumerated() {
            let key = transaction.externalId
            let count = (counts[key] ?? 0) + 1
            counts[key] = count
            if count == 1 {
                firstIndex[key] = index
                order.append(key)
                primary.append(index)
            }
        }

        let duplicates: [Discrepancy] = order.compactMap { key in
            guard let count = counts[key], count > 1, let index = firstIndex[key] else { return nil }
            let transaction = transactions[index]
            let note = "Идентификатор встречается \(count) \(Self.times(count)) на стороне «\(side.title)»"
            return Discrepancy(
                kind: .duplicate,
                gateway: side == .gateway ? transaction : nil,
                bank: side == .bank ? transaction : nil,
                note: note
            )
        }

        return DuplicateScan(primary: primary, duplicates: duplicates)
    }
}

// MARK: - Фолбэк

private extension Reconciler {

    /// Кандидат на сопоставление вторым шагом.
    struct FallbackCandidate {
        let gateway: Int
        let bank: Int
        let distance: TimeInterval
    }

    /// Все допустимые пары «шлюз — банк» второго шага, отсортированные так,
    /// чтобы ближайшие по времени разбирались первыми.
    ///
    /// Жадный разбор по возрастанию расстояния решает и случай «у одной записи
    /// несколько кандидатов», и обратный — «за одну запись банка спорят
    /// несколько записей шлюза».
    func fallbackCandidates(
        gateway: [Transaction],
        bank: [Transaction],
        gatewayIndices: [Int],
        bankIndices: [Int],
        tolerance: TimeInterval
    ) throws -> [FallbackCandidate] {
        var candidates: [FallbackCandidate] = []

        for gatewayIndex in gatewayIndices {
            let gatewayTransaction = gateway[gatewayIndex]
            for bankIndex in bankIndices {
                let bankTransaction = bank[bankIndex]
                // Разные валюты не сравниваются: это не «почти пара», а другая валюта.
                guard gatewayTransaction.amount.currency == bankTransaction.amount.currency else {
                    continue
                }
                guard try gatewayTransaction.amount.compare(to: bankTransaction.amount) == .orderedSame else {
                    continue
                }
                let distance = abs(bankTransaction.date.timeIntervalSince(gatewayTransaction.date))
                guard distance <= tolerance else { continue }
                candidates.append(
                    FallbackCandidate(gateway: gatewayIndex, bank: bankIndex, distance: distance)
                )
            }
        }

        candidates.sort { lhs, rhs in
            if lhs.distance != rhs.distance { return lhs.distance < rhs.distance }
            if lhs.gateway != rhs.gateway { return lhs.gateway < rhs.gateway }
            return lhs.bank < rhs.bank
        }
        return candidates
    }
}

// MARK: - Классификация пары

private extension Reconciler {

    /// Что не так в сопоставленной паре. `nil` — пара сошлась полностью.
    ///
    /// Порядок проверок и есть приоритет классов: `amountMismatch` старше
    /// `timeShift`, поэтому пара, у которой разошлись и суммы, и даты,
    /// даёт одно расхождение — про суммы.
    func classify(gateway: Transaction, bank: Transaction) throws -> Discrepancy? {
        if gateway.amount.currency != bank.amount.currency {
            return Discrepancy(
                kind: .amountMismatch,
                gateway: gateway,
                bank: bank,
                note: "Разные валюты: шлюз \(gateway.amount), банк \(bank.amount)"
            )
        }

        if try gateway.amount.compare(to: bank.amount) != .orderedSame {
            let difference = try gateway.amount.subtracting(bank.amount).magnitude
            return Discrepancy(
                kind: .amountMismatch,
                gateway: gateway,
                bank: bank,
                note: "Шлюз \(gateway.amount), банк \(bank.amount); расхождение \(difference)"
            )
        }

        if gateway.date != bank.date {
            let distance = abs(bank.date.timeIntervalSince(gateway.date))
            return Discrepancy(
                kind: .timeShift,
                gateway: gateway,
                bank: bank,
                note: "Даты различаются: \(Self.humanDuration(distance))"
            )
        }

        return nil
    }
}

// MARK: - Денежная дельта

private extension Reconciler {

    /// «Шлюз минус банк» по каждой валюте, по всем операциям стороны.
    ///
    /// Складывается через `Money`, а значит внутри одной валюты и в `Decimal`.
    /// Валюты разложены по ключам словаря, поэтому сложить разные валюты
    /// здесь физически невозможно.
    func deltaByCurrency(gateway: [Transaction], bank: [Transaction]) throws -> [String: Decimal] {
        var totals: [String: Money] = [:]

        for transaction in gateway {
            let currency = transaction.amount.currency
            let running = totals[currency] ?? Money.zero(currency)
            totals[currency] = try running.adding(transaction.amount)
        }
        for transaction in bank {
            let currency = transaction.amount.currency
            let running = totals[currency] ?? Money.zero(currency)
            totals[currency] = try running.subtracting(transaction.amount)
        }

        return totals.mapValues(\.amount)
    }
}

// MARK: - Порядок и формулировки

private extension Reconciler {

    /// Расхождения отдаются в порядке операций во времени — так список
    /// читается как лента дня, а результат не зависит от порядка обхода
    /// внутренних словарей.
    static func isOrderedBefore(_ lhs: Discrepancy, _ rhs: Discrepancy) -> Bool {
        let leftDate = lhs.anyTransaction?.date ?? .distantPast
        let rightDate = rhs.anyTransaction?.date ?? .distantPast
        if leftDate != rightDate { return leftDate < rightDate }
        if lhs.externalId != rhs.externalId { return lhs.externalId < rhs.externalId }
        return lhs.kind.rawValue < rhs.kind.rawValue
    }

    /// «2 раза», «5 раз» — чтобы пояснение читалось по-русски.
    static func times(_ count: Int) -> String {
        let tail = count % 100
        if (11...14).contains(tail) { return "раз" }
        switch count % 10 {
        case 1: return "раз"
        case 2, 3, 4: return "раза"
        default: return "раз"
        }
    }

    /// Разница дат словами: «3 мин» или «45 с».
    static func humanDuration(_ interval: TimeInterval) -> String {
        let seconds = Int(abs(interval).rounded())
        if seconds >= 60, seconds % 60 == 0 { return "\(seconds / 60) мин" }
        if seconds >= 60 { return "\(seconds / 60) мин \(seconds % 60) с" }
        return "\(seconds) с"
    }
}
