import Foundation
import ReconDomain

/// Вью-модель экрана сводки.
///
/// Значение, а не объект: сводка неизменяема, менять на этом экране нечего.
public struct SummaryViewModel: Sendable {
    public let summary: ReconciliationSummary
    /// Окно допуска, с которым получены эти цифры.
    public let timeTolerance: TimeInterval
    private let amounts: AmountFormatter

    public init(
        summary: ReconciliationSummary,
        timeTolerance: TimeInterval = ToleranceOption.default.rawValue,
        amounts: AmountFormatter = AmountFormatter()
    ) {
        self.summary = summary
        self.timeTolerance = timeTolerance
        self.amounts = amounts
    }

    /// Подпись под заголовком: по какому правилу считали.
    ///
    /// Окно допуска теперь выбирает человек, и сводка без него — это цифры
    /// без правила, по которому они получены.
    public var toleranceText: String {
        "Окно допуска: \(ToleranceOption.shortTitle(for: timeTolerance))"
    }

    /// Крупные цифры в порядке чтения.
    public var metrics: [SummaryMetric] {
        [
            SummaryMetric(title: "Операций у шлюза", value: "\(summary.gatewayCount)"),
            SummaryMetric(title: "Операций у банка", value: "\(summary.bankCount)"),
            SummaryMetric(title: "Сопоставлено пар", value: "\(summary.matchedCount)"),
            SummaryMetric(title: "Расхождений", value: "\(summary.totalDiscrepancies)")
        ]
    }

    /// Дельта по каждой валюте, отсортированная по коду — чтобы порядок
    /// не прыгал от запуска к запуску (в словаре порядка нет).
    public var deltas: [CurrencyDelta] {
        summary.deltaByCurrency
            .map { CurrencyDelta(currency: $0.key, amount: $0.value) }
            .sorted { $0.currency < $1.currency }
    }

    /// Подписанное представление дельты: «+99,99 EUR», «-0,50 USD».
    public func text(for delta: CurrencyDelta) -> String {
        amounts.signedString(for: delta.money)
    }

    /// Расхождения по классам. Порядок — как в `DiscrepancyKind.allCases`,
    /// а не как повезёт словарю. Классы с нулём не показываем.
    public var kindCounts: [KindCount] {
        DiscrepancyKind.allCases.compactMap { kind in
            guard let count = summary.countsByKind[kind], count > 0 else { return nil }
            return KindCount(kind: kind, count: count)
        }
    }

    /// Пустое состояние сводки.
    public var isClean: Bool { summary.totalDiscrepancies == 0 }

    public var headline: String {
        isClean ? "Расхождений не найдено" : "Найдено расхождений: \(summary.totalDiscrepancies)"
    }
}
