import Foundation
import ReconDomain

/// Вью-модель списка расхождений с фильтром по классу.
@MainActor
@Observable
public final class DiscrepancyListViewModel {
    /// Все расхождения, как их вернул движок.
    public let all: [Discrepancy]
    /// Выбранный класс. `nil` — показывать все.
    public var selectedKind: DiscrepancyKind?
    /// Строка поиска. Пустая — не отрезает ничего.
    public var searchQuery: String = ""

    private let amounts: AmountFormatter
    private let moments: MomentFormatter
    /// Что искать в каждом расхождении, приведённое к каноническому виду
    /// и разложенное по отдельным значениям.
    ///
    /// Считается в `init`, а не на каждое обращение к `visible`: иначе на
    /// каждый удар по клавише пересобирался бы весь список, включая
    /// форматирование сумм через `NumberFormatter`.
    ///
    /// Значения хранятся списком, а не одной склеенной строкой: склейка
    /// после снятия пробелов позволяла запросу совпасть на стыке двух
    /// соседних значений — «конец идентификатора плюс начало суммы».
    private let haystacks: [UUID: [String]]

    public init(
        discrepancies: [Discrepancy],
        amounts: AmountFormatter = AmountFormatter(),
        moments: MomentFormatter = MomentFormatter()
    ) {
        self.all = discrepancies
        self.amounts = amounts
        self.moments = moments
        self.haystacks = Dictionary(
            discrepancies.map { ($0.id, Self.searchValues(for: $0, amounts: amounts)) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// Что показывать сейчас: сначала класс, потом запрос.
    public var visible: [Discrepancy] {
        var result = all
        if let kind = selectedKind {
            result = result.filter { $0.kind == kind }
        }
        if let needles = Self.needles(from: searchQuery) {
            result = result.filter { discrepancy in
                guard let values = haystacks[discrepancy.id] else { return false }
                return values.contains { value in needles.contains { value.contains($0) } }
            }
        }
        return result
    }

    /// Варианты фильтра: «Все» плюс только те классы, которые реально
    /// встретились. Показывать классы с нулём — предлагать тупик.
    public var filters: [DiscrepancyFilter] {
        var options = [DiscrepancyFilter(kind: nil, count: all.count)]
        for kind in DiscrepancyKind.allCases {
            let count = all.lazy.filter { $0.kind == kind }.count
            if count > 0 {
                options.append(DiscrepancyFilter(kind: kind, count: count))
            }
        }
        return options
    }

    public var isEmpty: Bool { visible.isEmpty }

    /// Пустых состояний три, и они означают разное: «сверка чистая»,
    /// «запрос ничего не нашёл» и «фильтр отрезал всё». Одинаковый текст
    /// здесь вводил бы в заблуждение — экран сказал бы «в классе «Дубль»
    /// ничего нет» там, где на самом деле отрезал запрос.
    public var emptyTitle: String {
        if all.isEmpty { return "Расхождений не найдено" }
        if hasQuery { return "Ничего не найдено" }
        return "Нет расхождений этого класса"
    }

    public var emptyHint: String? {
        if all.isEmpty {
            return "Обе стороны сошлись полностью."
        }
        if hasQuery {
            let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            return "По запросу «\(query)» ничего нет. "
                + "Ищем по идентификатору и сумме — назначение платежа в поиск не входит."
        }
        if let kind = selectedKind {
            return "В классе «\(kind.title)» ничего нет. Снимите фильтр, чтобы увидеть остальные."
        }
        return nil
    }

    /// Значок пустого состояния. Галочка — только там, где действительно
    /// сошлось; на пустом поиске она соврала бы.
    public var emptySymbol: String {
        if all.isEmpty { return "checkmark.circle" }
        if hasQuery { return "magnifyingglass" }
        return "line.3.horizontal.decrease.circle"
    }

    private var hasQuery: Bool { Self.needles(from: searchQuery) != nil }

    public func row(for discrepancy: Discrepancy) -> DiscrepancyRow {
        let transaction = discrepancy.anyTransaction
        return DiscrepancyRow(
            id: discrepancy.id,
            kind: discrepancy.kind,
            externalId: discrepancy.externalId,
            amountText: transaction.map { amounts.string(for: $0.amount) },
            dateText: transaction.map { moments.string(for: $0.date) }
        )
    }

    public func detail(for discrepancy: Discrepancy) -> DiscrepancyDetailViewModel {
        DiscrepancyDetailViewModel(discrepancy: discrepancy, amounts: amounts, moments: moments)
    }

    // MARK: Поиск

    /// По чему ищем в одном расхождении.
    ///
    /// Идентификаторы **обеих** сторон: у пары, сведённой фолбэком, они
    /// разные, а в строке списка виден только шлюзовый — искать по
    /// банковскому всё равно нужно.
    ///
    /// Суммы — в двух написаниях сразу: как их видит человек на экране
    /// («-42,50 USD») и как они лежат в `Decimal` («-42.5»). Так запрос
    /// находит и по тому, что набрано с клавиатуры, и по тому, что
    /// скопировано из файла.
    ///
    /// Назначение платежа в поиск **не входит намеренно**: это недоверенное
    /// поле (см. `Transaction.description`), в него пишет посторонний
    /// человек, и оно может быть сколь угодно длинным. Поиск по нему сделал
    /// бы совпадением почти любой запрос.
    private static func searchValues(
        for discrepancy: Discrepancy,
        amounts: AmountFormatter
    ) -> [String] {
        var values: [String] = []
        for transaction in [discrepancy.gateway, discrepancy.bank].compactMap({ $0 }) {
            values.append(canonical(transaction.externalId))
            values.append(canonical(amounts.string(for: transaction.amount)))
            values.append(canonical("\(transaction.amount.amount)"))
            values.append(canonical(transaction.amount.currency))
        }
        return values
    }

    /// Канонический вид для сравнения: нижний регистр, без пробелов,
    /// десятичный разделитель — точка.
    ///
    /// Пробелы снимаются все, включая неразрывный: `AmountFormatter` печатает
    /// разряды именно им («1 234,56 USD»), а человек перенабирает строку
    /// с клавиатуры обычным пробелом. Без этого сумма от тысячи не находилась
    /// в том виде, в каком показана на экране, — а подсказка пустого состояния
    /// при этом обещала поиск по сумме. Нашёл независимый ревьюер.
    private static func canonical(_ text: String) -> String {
        text.lowercased()
            .filter { !$0.isWhitespace }
            .replacingOccurrences(of: ",", with: ".")
    }

    /// Во что превращается набранный запрос. `nil` — запрос пустой.
    ///
    /// Обычно вариант один. Второй появляется только для записи вида
    /// «1.234,56», где точка — разделитель разрядов, а запятая — десятичный:
    /// приложение так не печатает, но человек может принести такую строку
    /// из чужой выгрузки, и обе трактовки одинаково законны.
    private static func needles(from query: String) -> [String]? {
        let compact = query.lowercased().filter { !$0.isWhitespace }
        guard !compact.isEmpty else { return nil }

        var variants = [canonical(query)]
        if compact.contains(","), compact.contains(".") {
            let dotAsGrouping = compact
                .replacingOccurrences(of: ".", with: "")
                .replacingOccurrences(of: ",", with: ".")
            if !variants.contains(dotAsGrouping) { variants.append(dotAsGrouping) }
        }
        return variants
    }
}
