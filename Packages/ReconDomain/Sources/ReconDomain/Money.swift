import Foundation

/// Ошибки денежной арифметики.
public enum MoneyError: Error, Equatable, Sendable {
    /// Попытка сложить, вычесть или упорядочить суммы в разных валютах.
    case currencyMismatch(String, String)
    /// Строка не является корректной суммой.
    case invalidAmount(String)
    /// Код валюты не соответствует ISO 4217 — три латинские буквы.
    case invalidCurrency(String)
    /// Результат вышел за предел `Decimal`.
    ///
    /// `Decimal` при переполнении не бросает, а возвращает `NaN`, и это
    /// «не число» дальше ведёт себя как обычная сумма: молча уезжает
    /// в денежную дельту и ломает сравнения. Правило проекта — «ошибка,
    /// а не молчаливое приведение», поэтому переполнение отвергается явно.
    case overflow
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

    /// Создаёт сумму, проверяя код валюты.
    ///
    /// Пустая строка, `"USD "` и `"доллар"` валютой не являются. Раньше
    /// конструктор молча брал что дадут, и `"USD "` с `"USD"` расходились
    /// по двум строкам денежной дельты. Нашёл агент-ломатель.
    public init(amount: Decimal, currency: String) throws {
        guard !amount.isNaN else { throw MoneyError.overflow }
        let code = currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard Self.isValidCurrencyCode(code) else {
            throw MoneyError.invalidCurrency(currency)
        }
        self.amount = amount
        self.currency = code
    }

    /// Внутренний путь для результатов арифметики: валюта уже проверена
    /// при создании операндов, повторять проверку незачем.
    private init(unchecked amount: Decimal, currency: String) {
        self.amount = amount
        self.currency = currency
    }

    /// Проверяет, что результат арифметики остался числом.
    private static func checked(_ value: Decimal) throws -> Decimal {
        guard !value.isNaN else { throw MoneyError.overflow }
        return value
    }

    /// Сумма из литералов, записанных прямо в коде.
    ///
    /// Падает на некорректном коде валюты — и это намеренно: значения
    /// записаны рядом, в том же файле, и если их испортили при правке,
    /// падение должно произойти сразу и громко, а не уехать в расчёт.
    /// Для данных, пришедших извне, есть проверяющий `init`.
    public static func literal(_ amount: Decimal, _ currency: String) -> Money {
        // swiftlint:disable:next force_try
        try! Money(amount: amount, currency: currency)
    }

    /// ISO 4217 — ровно три латинские буквы.
    static func isValidCurrencyCode(_ code: String) -> Bool {
        code.count == 3 && code.allSatisfy { $0.isASCII && $0.isLetter }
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
        // `Decimal` держит 38 значащих цифр и всё сверх молча округляет.
        // Для сверки это недопустимо: две разные суммы стали бы равными,
        // и расхождение не нашлось бы вовсе. Правило проекта — «неявного
        // округления быть не должно», поэтому такая строка отвергается.
        guard Self.significantDigits(trimmed) <= 38 else {
            throw MoneyError.invalidAmount(amountString)
        }
        try self.init(amount: value, currency: currency)
    }

    /// Ноль в указанной валюте.
    public static func zero(_ currency: String) throws -> Money {
        try Money(amount: 0, currency: currency)
    }

    /// Сложение. Разные валюты — ошибка.
    public func adding(_ other: Money) throws -> Money {
        try requireSameCurrency(as: other)
        return try Money(unchecked: Self.checked(amount + other.amount), currency: currency)
    }

    /// Вычитание. Разные валюты — ошибка.
    public func subtracting(_ other: Money) throws -> Money {
        try requireSameCurrency(as: other)
        return try Money(unchecked: Self.checked(amount - other.amount), currency: currency)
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
        Money(unchecked: abs(amount), currency: currency)
    }

    private func requireSameCurrency(as other: Money) throws {
        guard currency == other.currency else {
            throw MoneyError.currencyMismatch(currency, other.currency)
        }
    }

    private static let posix = Locale(identifier: "en_US_POSIX")

    /// Значащие цифры: ведущие нули не считаются.
    private static func significantDigits(_ string: String) -> Int {
        let digits = string.drop { $0 == "+" || $0 == "-" }
            .filter(\.isASCIIDigit)
        return digits.drop { $0 == "0" }.count
    }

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
