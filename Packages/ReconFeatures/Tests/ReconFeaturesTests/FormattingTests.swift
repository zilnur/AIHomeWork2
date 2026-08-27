import Foundation
import Testing
import ReconDomain
@testable import ReconFeatures

@Suite("Форматирование сумм и дат")
struct FormattingTests {
    private let amounts = AmountFormatter()

    @Test("Сумма показывается вместе с кодом валюты")
    func amountCarriesCurrency() {
        let money = Fixtures.money("150.00", "USD")
        #expect(amounts.string(for: money) == "150,00 USD")
    }

    @Test("Отрицательная сумма сохраняет знак")
    func negativeAmount() {
        #expect(amounts.string(for: Fixtures.money("-42.50", "USD")) == "-42,50 USD")
    }

    @Test("Ноль показывается с копейками, а не пустотой")
    func zeroAmount() {
        #expect(amounts.string(for: Money.literal(0, "RUB")) == "0,00 RUB")
    }

    @Test("Дельта показывается со знаком в обе стороны")
    func signedDelta() {
        #expect(amounts.signedString(for: Fixtures.money("99.99", "EUR")) == "+99,99 EUR")
        #expect(amounts.signedString(for: Fixtures.money("-0.50", "USD")) == "-0,50 USD")
        #expect(amounts.signedString(for: Money.literal(0, "USD")) == "0,00 USD")
    }

    @Test("Длинный дробный хвост не обрезается — неявного округления быть не должно")
    func noSilentRounding() {
        #expect(amounts.string(for: Fixtures.money("1.23456", "USD")) == "1,23456 USD")
    }

    @Test("Разряды отделяются неразрывным пробелом")
    func grouping() {
        let text = amounts.string(for: Fixtures.money("1234567.89", "USD"))
        #expect(text == "1\u{00A0}234\u{00A0}567,89 USD")
    }

    @Test("Число знаков берётся по значению, но не меньше двух")
    func fractionDigits() {
        #expect(AmountFormatter.fractionDigits(of: Decimal(string: "7")!, atLeast: 2, atMost: 12) == 2)
        #expect(AmountFormatter.fractionDigits(of: Decimal(string: "7.5")!, atLeast: 2, atMost: 12) == 2)
        #expect(AmountFormatter.fractionDigits(of: Decimal(string: "7.12345")!, atLeast: 2, atMost: 12) == 5)
        #expect(AmountFormatter.fractionDigits(of: Decimal(string: "7.123456789012345")!, atLeast: 2, atMost: 12) == 12)
    }

    @Test("Дата показывается в предсказуемом формате")
    func dateFormat() {
        let date = SampleData.date("2026-08-25T10:15:00Z")
        #expect(Fixtures.moments.string(for: date) == "25.08.2026 10:15")
        #expect(Fixtures.moments.detailedString(for: date) == "25.08.2026 10:15:00")
    }

    @Test("Ошибка о разных валютах переводится на человеческий язык")
    func currencyMismatchText() {
        let text = FailureText.describe(MoneyError.currencyMismatch("USD", "EUR"))
        #expect(text.contains("USD"))
        #expect(text.contains("EUR"))
        #expect(text.contains("не складываются"))
    }
}
