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
    /// Строка поиска для каждого расхождения, собранная один раз.
    ///
    /// Считается в `init`, а не на каждое обращение к `visible`: иначе на
    /// каждый удар по клавише пересобирался бы весь список, включая
    /// форматирование сумм через `NumberFormatter`.
    private let haystacks: [UUID: String]

    public init(
        discrepancies: [Discrepancy],
        amounts: AmountFormatter = AmountFormatter(),
        moments: MomentFormatter = MomentFormatter()
    ) {
        self.all = discrepancies
        self.amounts = amounts
        self.moments = moments
        self.haystacks = Dictionary(
            discrepancies.map { ($0.id, Self.haystack(for: $0, amounts: amounts)) },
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
                guard let haystack = haystacks[discrepancy.id] else { return false }
                return needles.contains { haystack.contains($0) }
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
    private static func haystack(for discrepancy: Discrepancy, amounts: AmountFormatter) -> String {
        var parts: [String] = []
        for transaction in [discrepancy.gateway, discrepancy.bank].compactMap({ $0 }) {
            parts.append(transaction.externalId)
            parts.append(amounts.string(for: transaction.amount))
            parts.append("\(transaction.amount.amount)")
            parts.append(transaction.amount.currency)
        }
        return parts.joined(separator: " ").lowercased()
    }

    /// Во что превращается набранный запрос. `nil` — запрос пустой.
    ///
    /// Вариантов два, потому что десятичный разделитель на экране и
    /// на клавиатуре — разные символы: показываем «42,50», а набирают
    /// и «42,50», и «42.50».
    private static func needles(from query: String) -> [String]? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return nil }
        let swapped = trimmed.contains(".")
            ? trimmed.replacingOccurrences(of: ".", with: ",")
            : trimmed.replacingOccurrences(of: ",", with: ".")
        return swapped == trimmed ? [trimmed] : [trimmed, swapped]
    }
}
