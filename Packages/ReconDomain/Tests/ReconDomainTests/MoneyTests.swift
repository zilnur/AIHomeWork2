import Foundation
import Testing
@testable import ReconDomain

@Suite("Money — денежная арифметика")
struct MoneyTests {

    // MARK: Точность

    @Test("0.1 + 0.2 даёт ровно 0.3, без хвоста от Double")
    func decimalPrecision() throws {
        let a = try Money(amountString: "0.1", currency: "USD")
        let b = try Money(amountString: "0.2", currency: "USD")
        let sum = try a.adding(b)
        #expect(sum == Money(amount: Decimal(string: "0.3")!, currency: "USD"))
    }

    @Test("Копейки не теряются при вычитании")
    func kopecks() throws {
        let a = try Money(amountString: "42.50", currency: "USD")
        let b = try Money(amountString: "42.00", currency: "USD")
        let delta = try a.subtracting(b)
        #expect(delta.amount == Decimal(string: "0.50")!)
    }

    @Test("Большая сумма не теряет точность")
    func largeAmount() throws {
        let a = try Money(amountString: "99999999999.99", currency: "USD")
        let b = try Money(amountString: "0.01", currency: "USD")
        let sum = try a.adding(b)
        #expect(sum.amount == Decimal(string: "100000000000.00")!)
    }

    // MARK: Разбор строки

    @Test("Корректные суммы разбираются", arguments: [
        ("150.00", "150.00"),
        ("-42.50", "-42.50"),
        ("+7", "7"),
        ("0", "0"),
        ("0.01", "0.01")
    ])
    func parsesValid(input: String, expected: String) throws {
        let money = try Money(amountString: input, currency: "usd")
        #expect(money.amount == Decimal(string: expected)!)
    }

    @Test("Мусор отвергается, а не разбирается наполовину", arguments: [
        "", " ", "abc", "1.2.3", "1..2", ".", "-", "+", "1,5", "1 000", "12abc", "0x10"
    ])
    func rejectsInvalid(input: String) {
        #expect(throws: MoneyError.self) {
            try Money(amountString: input, currency: "USD")
        }
    }

    @Test("Пробелы по краям обрезаются")
    func trimsWhitespace() throws {
        let money = try Money(amountString: "  150.00  ", currency: "USD")
        #expect(money.amount == Decimal(string: "150.00")!)
    }

    // MARK: Валюты

    @Test("Код валюты приводится к верхнему регистру")
    func normalizesCurrency() {
        #expect(Money(amount: 1, currency: "usd").currency == "USD")
    }

    @Test("Одинаковая сумма в разных валютах — не равна")
    func differentCurrenciesNotEqual() {
        #expect(Money(amount: 1, currency: "USD") != Money(amount: 1, currency: "EUR"))
    }

    @Test("Сложение разных валют — ошибка, а не ноль")
    func addingDifferentCurrenciesThrows() {
        let usd = Money(amount: 1, currency: "USD")
        let eur = Money(amount: 1, currency: "EUR")
        #expect(throws: MoneyError.currencyMismatch("USD", "EUR")) {
            try usd.adding(eur)
        }
    }

    @Test("Вычитание разных валют — ошибка")
    func subtractingDifferentCurrenciesThrows() {
        let usd = Money(amount: 1, currency: "USD")
        let eur = Money(amount: 1, currency: "EUR")
        #expect(throws: MoneyError.currencyMismatch("USD", "EUR")) {
            try usd.subtracting(eur)
        }
    }

    @Test("Упорядочивание разных валют — ошибка")
    func comparingDifferentCurrenciesThrows() {
        let usd = Money(amount: 1, currency: "USD")
        let eur = Money(amount: 2, currency: "EUR")
        #expect(throws: MoneyError.currencyMismatch("USD", "EUR")) {
            try usd.compare(to: eur)
        }
    }

    // MARK: Границы

    @Test("Ноль, минус и модуль")
    func zeroAndNegative() throws {
        let zero = Money.zero("RUB")
        #expect(zero.amount == 0)

        let negative = try Money(amountString: "-0.01", currency: "RUB")
        #expect(try negative.compare(to: zero) == .orderedAscending)
        #expect(negative.magnitude.amount == Decimal(string: "0.01")!)
    }

    @Test("Сравнение равных сумм даёт orderedSame")
    func comparesEqual() throws {
        let a = try Money(amountString: "10.00", currency: "USD")
        let b = try Money(amountString: "10", currency: "USD")
        #expect(try a.compare(to: b) == .orderedSame)
    }
}
