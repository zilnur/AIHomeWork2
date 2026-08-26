import Foundation
import ReconDomain

/// Показ денежной суммы человеку: значение плюс код валюты.
///
/// Форматирует только `Decimal` из `Money` — промежуточных представлений
/// с плавающей точкой здесь нет и быть не должно (`AGENTS.md`, «Деньги»).
///
/// Разделители заданы явно, а не взяты из локали целиком: ICU в разных версиях
/// подставляет то обычный пробел, то узкий неразрывный, и от этого начинают
/// плавать тесты. Локаль интерфейса в проекте одна — русская.
public struct AmountFormatter: Sendable {
    /// Сколько знаков после запятой показывать минимум.
    private let minimumFractionDigits: Int
    /// Верхняя граница на случай суммы с длинным хвостом.
    private let maximumFractionDigitsCap: Int

    public init(minimumFractionDigits: Int = 2, maximumFractionDigitsCap: Int = 12) {
        self.minimumFractionDigits = minimumFractionDigits
        self.maximumFractionDigitsCap = maximumFractionDigitsCap
    }

    /// «150,00 USD». Валюта пишется всегда — без неё число бессмысленно.
    public func string(for money: Money) -> String {
        "\(number(money.amount)) \(money.currency)"
    }

    /// То же, но со знаком у положительных значений: «+99,99 EUR».
    /// Нужно для денежной дельты, где направление важнее самого числа.
    public func signedString(for money: Money) -> String {
        let sign = money.amount > 0 ? "+" : ""
        return "\(sign)\(number(money.amount)) \(money.currency)"
    }

    /// Только число, без валюты. Наружу отдаётся отдельно лишь потому,
    /// что в таблице отчёта колонка валюты уже есть.
    public func number(_ value: Decimal) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.usesGroupingSeparator = true
        formatter.groupingSeparator = "\u{00A0}"
        formatter.groupingSize = 3
        formatter.decimalSeparator = ","
        formatter.minusSign = "-"
        formatter.plusSign = "+"
        formatter.positivePrefix = ""
        formatter.positiveSuffix = ""
        formatter.negativePrefix = "-"
        formatter.negativeSuffix = ""
        formatter.minimumFractionDigits = minimumFractionDigits
        formatter.maximumFractionDigits = Self.fractionDigits(
            of: value,
            atLeast: minimumFractionDigits,
            atMost: maximumFractionDigitsCap
        )
        // NSDecimalNumber — точное представление, преобразования в плавающую
        // точку по дороге не происходит.
        let boxed = NSDecimalNumber(decimal: value)
        return formatter.string(from: boxed) ?? boxed.stringValue
    }

    /// Сколько знаков реально занимает дробная часть значения.
    ///
    /// Обрезать «лишние» знаки нельзя: это было бы неявное округление,
    /// а оно в проекте запрещено. Поэтому берём столько, сколько есть.
    static func fractionDigits(of value: Decimal, atLeast minimum: Int, atMost maximum: Int) -> Int {
        let scale = value.exponent < 0 ? -value.exponent : 0
        return min(max(scale, minimum), maximum)
    }
}
