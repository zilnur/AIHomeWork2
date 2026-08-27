import Foundation
import ReconDomain

/// Денежная дельта по одной валюте: шлюз минус банк.
///
/// Отдельная строка на каждую валюту — сложить их в одно число нельзя,
/// это главное правило проекта.
public struct CurrencyDelta: Identifiable, Hashable, Sendable {
    public var id: String { currency }
    public let currency: String
    public let amount: Decimal

    public init(currency: String, amount: Decimal) {
        self.currency = currency
        self.amount = amount
    }

    /// Сумма для показа.
    ///
    /// Значение приходит из уже посчитанной сводки, где валюта проверена
    /// при создании операций, поэтому здесь не может быть некорректной.
    /// Если всё же оказалась — показываем ноль, а не роняем экран.
    public var money: Money {
        (try? Money(amount: amount, currency: currency))
            ?? (try? Money(amount: 0, currency: "XXX"))!
    }

    /// Сошлось ли по этой валюте.
    public var isBalanced: Bool { amount == 0 }
}
