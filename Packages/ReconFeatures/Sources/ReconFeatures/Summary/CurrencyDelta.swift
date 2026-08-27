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
    /// Если всё же оказалась — показываем ноль в `XXX` («валюта не указана»
    /// по ISO 4217), а не роняем экран.
    ///
    /// Запасной путь собирается через `Money.literal`, а не через
    /// `(try? …)!`: force-unwrap в ветке, которая существует ровно затем,
    /// чтобы не падать, — это падение, отложенное на одну строку.
    public var money: Money {
        (try? Money(amount: amount, currency: currency)) ?? .literal(0, "XXX")
    }

    /// Сошлось ли по этой валюте.
    public var isBalanced: Bool { amount == 0 }
}
