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
        let fallback = fallbackPairs(
            gateway: gateway,
            bank: bank,
            gatewayIndices: unmatchedGateway,
            bankIndices: unmatchedBank,
            tolerance: tolerance
        )
        pairs += fallback
        let takenGateway = Set(fallback.map(\.gateway))
        let takenBank = Set(fallback.map(\.bank))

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
    /// Из сопоставления не выбывает никто: в пул идут **все** записи, включая
    /// точные копии. По `SPEC.md` операция, которая есть у одной стороны
    /// и которой нет у другой, — это `missingIn…`, а не «поглощена дублем».
    /// Иначе деньги остаются в денежной дельте, а строки, объясняющей их,
    /// в отчёте нет. Подробности — в комментарии у `pool.append` ниже.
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
}

// MARK: - Фолбэк

/// Двоичная куча-минимум для жадного разбора кандидатов.
///
/// Нужна затем, что кандидатов нельзя строить все сразу: на пяти тысячах
/// операций с одинаковой суммой это 25 миллионов пар. Куча позволяет держать
/// по одному текущему кандидату на запись шлюза и доставать самого близкого
/// за логарифм.
private struct CandidateHeap {
    struct Item {
        let distance: TimeInterval
        let gateway: Int
        let bank: Int
        /// Позиция кандидата внутри отсортированной корзины банка.
        ///
        /// Хранится затем, что иначе её приходится искать заново линейным
        /// `firstIndex(of:)` на каждом извлечении — и квадратичность
        /// возвращается в функцию, написанную ради её устранения.
        let position: Int
        /// Ключи упорядочивания, не зависящие от позиции строки в файле.
        let gatewayKey: String
        let bankKey: String
    }

    private var items: [Item] = []
    var isEmpty: Bool { items.isEmpty }

    private static func isHigherPriority(_ lhs: Item, _ rhs: Item) -> Bool {
        if lhs.distance != rhs.distance { return lhs.distance < rhs.distance }
        if lhs.gatewayKey != rhs.gatewayKey { return lhs.gatewayKey < rhs.gatewayKey }
        if lhs.bankKey != rhs.bankKey { return lhs.bankKey < rhs.bankKey }
        if lhs.gateway != rhs.gateway { return lhs.gateway < rhs.gateway }
        return lhs.bank < rhs.bank
    }

    mutating func push(_ item: Item) {
        items.append(item)
        var child = items.count - 1
        while child > 0 {
            let parent = (child - 1) / 2
            guard Self.isHigherPriority(items[child], items[parent]) else { break }
            items.swapAt(child, parent)
            child = parent
        }
    }

    mutating func pop() -> Item? {
        guard !items.isEmpty else { return nil }
        items.swapAt(0, items.count - 1)
        let top = items.removeLast()
        var parent = 0
        while true {
            let left = parent * 2 + 1, right = left + 1
            var best = parent
            if left < items.count, Self.isHigherPriority(items[left], items[best]) { best = left }
            if right < items.count, Self.isHigherPriority(items[right], items[best]) { best = right }
            if best == parent { break }
            items.swapAt(parent, best)
            parent = best
        }
        return top
    }
}

private extension Reconciler {

    /// Пары второго шага: одинаковая сумма и валюта, даты в пределах окна.
    ///
    /// Правило то же, что и было, и то, которое требует `SPEC.md`: берётся
    /// ближайший по времени, остальные остаются несопоставленными. Изменился
    /// только способ его выполнить.
    ///
    /// Раньше строились все допустимые пары «каждая с каждой» и сортировались.
    /// На дне в пять тысяч операций с одинаковой суммой это 25 миллионов пар:
    /// пятнадцать секунд и почти гигабайт памяти — на iOS процесс убивают.
    /// Нашёл агент-ломатель.
    ///
    /// Теперь стороны раскладываются по сумме, внутри корзины банк сортируется
    /// по дате, и на каждую запись шлюза в куче живёт ровно один текущий
    /// кандидат — ближайший из ещё свободных. Забрали кандидата — записи
    /// выдаётся следующий по близости. Жадность сохранена, перебора нет.
    func fallbackPairs(
        gateway: [Transaction],
        bank: [Transaction],
        gatewayIndices: [Int],
        bankIndices: [Int],
        tolerance: TimeInterval
    ) -> [(gateway: Int, bank: Int)] {
        // Ключ — `Money` целиком: он несёт и валюту, поэтому разные валюты
        // расходятся по разным корзинам и никогда не сравниваются.
        var gatewayBuckets: [Money: [Int]] = [:]
        var bankBuckets: [Money: [Int]] = [:]
        for index in gatewayIndices { gatewayBuckets[gateway[index].amount, default: []].append(index) }
        for index in bankIndices { bankBuckets[bank[index].amount, default: []].append(index) }

        var result: [(gateway: Int, bank: Int)] = []

        for (amount, gatewayBucket) in gatewayBuckets {
            guard let rawBank = bankBuckets[amount] else { continue }
            let banks = rawBank.sorted { bank[$0].date < bank[$1].date }
            let dates = banks.map { bank[$0].date }
            var taken = [Bool](repeating: false, count: banks.count)

            // Границы уже просмотренного окна для каждой записи шлюза.
            var left: [Int: Int] = [:]
            var right: [Int: Int] = [:]

            /// Ближайшая свободная банковская запись в пределах окна.
            func nextCandidate(for gatewayIndex: Int) -> CandidateHeap.Item? {
                let anchor = gateway[gatewayIndex].date
                var l = left[gatewayIndex] ?? Self.lastIndex(before: anchor, in: dates)
                var r = right[gatewayIndex] ?? (Self.lastIndex(before: anchor, in: dates) + 1)
                // Границы двигаются только наружу и запоминаются между
                // вызовами, поэтому каждая позиция просматривается один раз
                // за всю жизнь корзины.
                while l >= 0 && taken[l] { l -= 1 }
                while r < banks.count && taken[r] { r += 1 }
                left[gatewayIndex] = l
                right[gatewayIndex] = r

                let leftDistance = l >= 0 ? abs(dates[l].timeIntervalSince(anchor)) : .infinity
                let rightDistance = r < banks.count ? abs(dates[r].timeIntervalSince(anchor)) : .infinity
                let best = min(leftDistance, rightDistance)
                guard best.isFinite, best <= tolerance else { return nil }

                let position = leftDistance <= rightDistance ? l : r
                return CandidateHeap.Item(
                    distance: best,
                    gateway: gatewayIndex,
                    bank: banks[position],
                    position: position,
                    gatewayKey: gateway[gatewayIndex].externalId,
                    bankKey: bank[banks[position]].externalId
                )
            }

            var heap = CandidateHeap()
            for gatewayIndex in gatewayBucket.sorted(by: { gateway[$0].externalId < gateway[$1].externalId }) {
                if let item = nextCandidate(for: gatewayIndex) { heap.push(item) }
            }

            var usedGateway = Set<Int>()
            while let item = heap.pop() {
                guard !usedGateway.contains(item.gateway) else { continue }
                // Позиция приходит из `nextCandidate` и обязана указывать
                // на ту же запись, что и `item.bank`. Раньше её вычисляли
                // здесь же и разойтись она не могла; теперь это неявный
                // инвариант, и цена его нарушения — не неверный ответ,
                // а **вечный цикл**: `taken[position]` относился бы к чужой
                // записи, кандидат возвращался бы в кучу снова и снова.
                //
                // Проверка стоит O(1) и превращает зависание в громкий
                // отказ с понятной причиной. Правило проекта — «ошибка,
                // а не молчаливое поведение», а спиннер, который никогда
                // не кончится, молчаливее некуда. Нашёл независимый ревьюер.
                precondition(
                    banks.indices.contains(item.position) && banks[item.position] == item.bank,
                    "кандидат рассинхронизирован с корзиной: позиция \(item.position)"
                )
                guard !taken[item.position] else {
                    // Кандидата забрали — выдаём этой записи следующего.
                    if let next = nextCandidate(for: item.gateway) { heap.push(next) }
                    continue
                }
                taken[item.position] = true
                usedGateway.insert(item.gateway)
                result.append((gateway: item.gateway, bank: item.bank))
            }
        }

        // Порядок пар не зависит от обхода словаря.
        result.sort { lhs, rhs in
            let l = gateway[lhs.gateway].externalId, r = gateway[rhs.gateway].externalId
            return l != r ? l < r : lhs.gateway < rhs.gateway
        }
        return result
    }

    /// Индекс последней даты, не превышающей заданную. `-1`, если таких нет.
    static func lastIndex(before anchor: Date, in dates: [Date]) -> Int {
        var low = 0, high = dates.count - 1, answer = -1
        while low <= high {
            let mid = (low + high) / 2
            if dates[mid] <= anchor { answer = mid; low = mid + 1 } else { high = mid - 1 }
        }
        return answer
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
