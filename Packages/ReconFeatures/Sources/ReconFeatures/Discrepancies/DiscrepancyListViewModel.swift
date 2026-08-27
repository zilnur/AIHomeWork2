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

    private let amounts: AmountFormatter
    private let moments: MomentFormatter

    public init(
        discrepancies: [Discrepancy],
        amounts: AmountFormatter = AmountFormatter(),
        moments: MomentFormatter = MomentFormatter()
    ) {
        self.all = discrepancies
        self.amounts = amounts
        self.moments = moments
    }

    /// Что показывать сейчас.
    public var visible: [Discrepancy] {
        guard let kind = selectedKind else { return all }
        return all.filter { $0.kind == kind }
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

    /// Пустых состояний два, и они означают разное: «сверка чистая»
    /// и «фильтр отрезал всё». Одинаковый текст здесь вводил бы в заблуждение.
    public var emptyTitle: String {
        all.isEmpty ? "Расхождений не найдено" : "Нет расхождений этого класса"
    }

    public var emptyHint: String? {
        if all.isEmpty {
            return "Обе стороны сошлись полностью."
        }
        if let kind = selectedKind {
            return "В классе «\(kind.title)» ничего нет. Снимите фильтр, чтобы увидеть остальные."
        }
        return nil
    }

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
}
