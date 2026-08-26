import Foundation

/// Ошибки денежной арифметики.
public enum MoneyError: Error, Equatable, Sendable {
    /// Попытка сложить, вычесть или упорядочить суммы в разных валютах.
    case currencyMismatch(String, String)
    /// Строка не является корректной суммой.
    case invalidAmount(String)
}

/// Денежная сумма: точное значение плюс код валюты.
///
/// Внутри — `Decimal`, и это принципиально. `Double` не представляет `0.1`
/// точно, и на сверке платежей это даёт расхождения там, где их нет.
/// В проекте нет ни одного `Double` в расчётах — см. `AGENTS.md`.
///
/// Суммы в разных валютах не складываются и не упорядочиваются: это ошибка,
/// а не ноль и не молчаливое приведение.
public struct Money: Hashable, Sendable {
    /// Значение. Для списаний отрицательное.
    public let amount: Decimal
    /// Код валюты по ISO 4217, в верхнем регистре: `USD`, `EUR`, `RUB`.
    public let currency: String

    public init(amount: Decimal, currency: String) {
        self.amount = amount
        self.currency = currency.uppercased()
    }

    /// Разбирает сумму из строки без промежуточного `Double`.
    ///
    /// Принимает только точку как десятичный разделитель и не принимает
    /// разделители разрядов. Нормализация «сырых» строк (запятая вместо точки,
    /// пробелы, скобки для отрицательных) — задача пакета импорта,
    /// а не этого типа.
    public init(amountString: String, currency: String) throws {
        let trimmed = amountString.trimmingCharacters(in: .whitespaces)
        guard Self.isWellFormed(trimmed) else {
            throw MoneyError.invalidAmount(amountString)
        }
        guard let value = Decimal(string: trimmed, locale: Self.posix) else {
            throw MoneyError.invalidAmount(amountString)
        }
        self.init(amount: value, currency: currency)
    }

    /// Ноль в указанной валюте.
    public static func zero(_ currency: String) -> Money {
        Money(amount: 0, currency: currency)
    }

    /// Сложение. Разные валюты — ошибка.
    public func adding(_ other: Money) throws -> Money {
        try requireSameCurrency(as: other)
        return Money(amount: amount + other.amount, currency: currency)
    }

    /// Вычитание. Разные валюты — ошибка.
    public func subtracting(_ other: Money) throws -> Money {
        try requireSameCurrency(as: other)
        return Money(amount: amount - other.amount, currency: currency)
    }

    /// Упорядочивание. Разные валюты — ошибка.
    public func compare(to other: Money) throws -> ComparisonResult {
        try requireSameCurrency(as: other)
        if amount < other.amount { return .orderedAscending }
        if amount > other.amount { return .orderedDescending }
        return .orderedSame
    }

    /// Модуль суммы.
    public var magnitude: Money {
        Money(amount: abs(amount), currency: currency)
    }

    private func requireSameCurrency(as other: Money) throws {
        guard currency == other.currency else {
            throw MoneyError.currencyMismatch(currency, other.currency)
        }
    }

    private static let posix = Locale(identifier: "en_US_POSIX")

    /// Строгая проверка формы: необязательный знак, цифры, необязательная
    /// дробная часть через точку. `Decimal(string:)` сам по себе слишком
    /// снисходителен — «1.2.3» он разберёт как 1.2, а нам нужна ошибка.
    private static func isWellFormed(_ string: String) -> Bool {
        guard !string.isEmpty else { return false }
        var rest = Substring(string)
        if rest.first == "+" || rest.first == "-" { rest = rest.dropFirst() }
        guard !rest.isEmpty else { return false }
        let parts = rest.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2 else { return false }
        guard parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isASCIIDigit) }) else {
            return false
        }
        return true
    }
}

extension Money: CustomStringConvertible {
    public var description: String { "\(amount) \(currency)" }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
