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

    public var money: Money { Money(amount: amount, currency: currency) }

    /// Сошлось ли по этой валюте.
    public var isBalanced: Bool { amount == 0 }
}
