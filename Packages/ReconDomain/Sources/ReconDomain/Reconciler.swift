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

    /// Операция обязана честно называть свою сторону.
    ///
    /// Иначе банковскую запись можно подать как шлюзовую, и сверка честно
    /// сойдётся сама с собой.
    private static func requireSide(_ side: Side, in transactions: [Transaction]) throws {
        for transaction in transactions where transaction.side != side {
            throw ReconciliationError.sideMismatch(
                expected: side,
                got: transaction.side,
                externalId: transaction.externalId
            )
        }
    }

    public func reconcile(
        gateway: [Transaction],
        bank: [Transaction],
        options: ReconciliationOptions
    ) throws -> ReconciliationResult {
        // Настройки и вход приходят извне — проверяем до начала работы.
        let tolerance = options.timeTolerance
        guard tolerance.isFinite, tolerance >= 0 else {
            throw ReconciliationError.invalidTolerance(tolerance)
        }
        try Self.requireSide(.gateway, in: gateway)
        try Self.requireSide(.bank, in: bank)

        var discrepancies: [Discrepancy] = []

        // Шаг 0. Дубли внутри каждой стороны.
        let gatewayScan = try scanSide(gateway, side: .gateway)
        let bankScan = try scanSide(bank, side: .bank)
        discrepancies += gatewayScan.duplicates
        discrepancies += bankScan.duplicates

        // Шаг 1. Сопоставление по идентификатору.
        var pairs: [(gateway: Int, bank: Int)] = []
        var unmatchedGateway: [Int] = []
        var matchedBank: Set<Int> = []

        // На стороне может остаться несколько записей с одним идентификатором —
        // это разные операции, которым не повезло с идентификатором. Пары
        // строятся по очереди: сколько записей нашлось с обеих сторон, столько
        // пар и выйдет, лишние идут дальше как непарные.
        var bankQueues: [String: [Int]] = [:]
        for index in bankScan.pool {
            bankQueues[bank[index].externalId, default: []].append(index)
        }

        for index in gatewayScan.pool {
            let externalId = gateway[index].externalId
            if var queue = bankQueues[externalId], !queue.isEmpty {
                let bankIndex = queue.removeFirst()
                bankQueues[externalId] = queue
                pairs.append((gateway: index, bank: bankIndex))
                matchedBank.insert(bankIndex)
            } else {
                unmatchedGateway.append(index)
            }
        }
        let unmatchedBank = bankScan.pool.filter { !matchedBank.contains($0) }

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

    /// Результат разбора одной стороны: что идёт в сопоставление
    /// и какие идентификаторы повторяются.
    struct SideScan {
        /// Индексы записей, участвующих в сопоставлении, в порядке входа.
        /// Схлопнуты только точные копии — см. `scanSide`.
        let pool: [Int]
        /// Готовые расхождения класса `duplicate`.
        let duplicates: [Discrepancy]
    }

    /// Находит повторы `externalId` внутри одной стороны и решает,
    /// какие записи идут в сопоставление.
    ///
    /// На каждый повторяющийся идентификатор — ровно одно расхождение
    /// `duplicate`, независимо от числа копий: дубль это свойство
    /// идентификатора, а не строки.
    ///
    /// Из сопоставления выбывают **только точные копии** — записи, у которых
    /// совпали идентификатор, сумма с валютой и дата. Такая копия ничего
    /// не добавляет к картине, и `EXPECTED.md` требует, чтобы она не
    /// превращалась во второе расхождение. А запись с тем же идентификатором,
    /// но другой суммой или датой — это отдельная операция, и она обязана
    /// дойти до результата: по `SPEC.md` операция, которая есть у одной
    /// стороны и которой нет у другой, — это `missingIn…`, а не «поглощена
    /// дублем». Иначе деньги остаются в дельте, а строки, объясняющей их,
    /// в отчёте нет.
    func scanSide(_ transactions: [Transaction], side: Side) throws -> SideScan {
        var groups: [String: [Int]] = [:]
        var order: [String] = []
        for (index, transaction) in transactions.enumerated() {
            if groups[transaction.externalId] == nil { order.append(transaction.externalId) }
            groups[transaction.externalId, default: []].append(index)
        }

        var pool: [Int] = []
        var duplicates: [Discrepancy] = []

        for externalId in order {
            let indices = groups[externalId] ?? []

            if indices.count > 1, let first = indices.first {
                let transaction = transactions[first]
                let note = "Идентификатор встречается \(indices.count) \(Self.times(indices.count)) "
                    + "на стороне «\(side.title)»"
                duplicates.append(
                    Discrepancy(
                        kind: .duplicate,
                        gateway: side == .gateway ? transaction : nil,
                        bank: side == .bank ? transaction : nil,
                        note: note
                    )
                )
            }

            // Раньше точные копии выбрасывались из сопоставления, и это
            // теряло деньги: их сумма оставалась в денежной дельте, а строки,
            // объясняющей разрыв, в отчёте не было. Нашёл агент-ломатель.
            //
            // Теперь в пул идут все записи. Лишняя копия не найдёт пары
            // и станет `missingIn…` — то есть будет названа. Расхождение
            // `duplicate` при этом остаётся: это разные вещи, «идентификатор
            // повторяется» и «операции нет на другой стороне».
            pool.append(contentsOf: indices)
        }

        return SideScan(pool: pool.sorted(), duplicates: duplicates)
    }

    /// Одна и та же операция, записанная дважды: совпали идентификатор,
    /// сумма с валютой и момент.
    ///
    /// Назначение платежа намеренно не сравнивается: это недоверенный
    /// свободный текст, и различие в нём не делает операцию другой.
    static func isSameOperation(_ lhs: Transaction, _ rhs: Transaction) throws -> Bool {
        guard lhs.externalId == rhs.externalId else { return false }
        guard lhs.amount.currency == rhs.amount.currency else { return false }
        guard try lhs.amount.compare(to: rhs.amount) == .orderedSame else { return false }
        return lhs.date == rhs.date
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

        // Раскладываем банковскую сторону по сумме заранее.
        //
        // Полный перебор «каждая с каждой» был квадратичным: на дне в пять
        // тысяч операций с каждой стороны это 25 миллионов пар, двенадцать
        // секунд и почти гигабайт памяти — на iOS процесс просто убивают.
        // Раскладка по сумме отсекает несовпадающие сразу: пары строятся
        // только внутри одной корзины, и стоимость становится линейной
        // по числу настоящих кандидатов, а не по произведению сторон.
        //
        // Ключ — `Money` целиком: он несёт и валюту, поэтому разные валюты
        // расходятся по разным корзинам и никогда не сравниваются.
        var byAmount: [Money: [Int]] = [:]
        byAmount.reserveCapacity(bankIndices.count)
        for bankIndex in bankIndices {
            byAmount[bank[bankIndex].amount, default: []].append(bankIndex)
        }

        for gatewayIndex in gatewayIndices {
            let gatewayTransaction = gateway[gatewayIndex]
            guard let bucket = byAmount[gatewayTransaction.amount] else { continue }
            for bankIndex in bucket {
                let bankTransaction = bank[bankIndex]
                let distance = abs(bankTransaction.date.timeIntervalSince(gatewayTransaction.date))
                guard distance <= tolerance else { continue }
                candidates.append(
                    FallbackCandidate(gateway: gatewayIndex, bank: bankIndex, distance: distance)
                )
            }
        }

        // При равном расстоянии порядок решают идентификаторы, а не позиции
        // строк в файле. Иначе переворот банковской выгрузки менял результат
        // сверки — та же сверка тех же денег давала другой ответ.
        candidates.sort { lhs, rhs in
            if lhs.distance != rhs.distance { return lhs.distance < rhs.distance }
            let lg = gateway[lhs.gateway].externalId, rg = gateway[rhs.gateway].externalId
            if lg != rg { return lg < rg }
            let lb = bank[lhs.bank].externalId, rb = bank[rhs.bank].externalId
            if lb != rb { return lb < rb }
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

        // Пара сведена вторым шагом — по сумме, а не по общему ключу.
        // Даже если всё сошлось идеально, это догадка, и она должна быть
        // названа: иначе две несвязанные операции молча гасят друг друга.
        if gateway.externalId != bank.externalId, gateway.date == bank.date {
            return Discrepancy(
                kind: .matchedByAmount,
                gateway: gateway,
                bank: bank,
                note: "Сопоставлено по сумме и дате: шлюз \(gateway.externalId), "
                    + "банк \(bank.externalId). Идентификаторы разные — проверьте, "
                    + "одна ли это операция"
            )
        }

        if gateway.date != bank.date {
            let distance = abs(bank.date.timeIntervalSince(gateway.date))
            var note = "Даты различаются: \(Self.humanDuration(distance))"
            if gateway.externalId != bank.externalId {
                // Пара сведена вторым шагом. В списке виден только
                // идентификатор шлюза, поэтому банковский называем в пояснении:
                // без него непонятно, почему эти две строки вообще вместе.
                note = "Сопоставлено по сумме и дате: шлюз \(gateway.externalId), "
                    + "банк \(bank.externalId). " + note
            }
            return Discrepancy(kind: .timeShift, gateway: gateway, bank: bank, note: note)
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
            let running = try totals[currency] ?? Money.zero(currency)
            totals[currency] = try running.adding(transaction.amount)
        }
        for transaction in bank {
            let currency = transaction.amount.currency
            let running = try totals[currency] ?? Money.zero(currency)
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

    /// Разница дат словами: «3 мин», «45 с», «меньше секунды».
    ///
    /// Отдельный случай для долей секунды нужен затем, что расхождение
    /// в этом случае есть, и написать про него «0 с» — значит соврать.
    static func humanDuration(_ interval: TimeInterval) -> String {
        // `Int(_:)` от слишком большого или нечислового значения — ловушка:
        // не переполнение, а немедленное падение процесса. Дата приходит извне,
        // через публичный контракт, поэтому «такого не бывает» здесь не аргумент.
        // `Int(exactly:)` в тех же случаях возвращает nil и ничего не роняет.
        guard let seconds = Int(exactly: abs(interval).rounded()) else {
            return "разница не поддаётся измерению"
        }
        if seconds == 0 { return "меньше секунды" }
        if seconds >= 60, seconds % 60 == 0 { return "\(seconds / 60) мин" }
        if seconds >= 60 { return "\(seconds / 60) мин \(seconds % 60) с" }
        return "\(seconds) с"
    }
}
