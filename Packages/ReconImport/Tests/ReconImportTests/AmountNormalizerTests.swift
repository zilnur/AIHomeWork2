import Foundation
import Testing
import ReconDomain
@testable import ReconImport

@Suite("AmountNormalizer — нормализация сырых сумм")
struct AmountNormalizerTests {

    @Test(
        "принимаемые формы приводятся к виду, который понимает Money",
        arguments: [
            ("150.00", "150.00"),
            ("  150.00  ", "150.00"),
            ("150,00", "150.00"),
            ("-42.50", "-42.50"),
            ("−42,50", "-42.50"),
            ("+7", "7"),
            ("42.50-", "-42.50"),
            ("(42.50)", "-42.50"),
            ("(1 234,56)", "-1234.56"),
            ("1 234,56", "1234.56"),
            ("1\u{00A0}234,56", "1234.56"),
            ("1\u{202F}234.56", "1234.56"),
            ("1\u{2009}234.56", "1234.56"),
            ("1'234.56", "1234.56"),
            ("1,234,567.89", "1234567.89"),
            ("1.234.567,89", "1234567.89"),
            ("0.01", "0.01"),
            ("0", "0"),
            ("-0.00", "-0.00"),
            (".5", "0.5"),
            ("100.", "100")
        ]
    )
    func accepted(raw: String, expected: String) {
        #expect(AmountNormalizer.normalize(raw) == expected)
    }

    @Test(
        "то, что нельзя понять однозначно, отвергается",
        arguments: [
            // Единственный разделитель, за которым ровно три цифры, —
            // неоднозначен: «1,234» это и 1.234, и 1234. Разница
            // в тысячу раз, и в одном файле оба толкования встречаются
            // рядом. Решение изменено после разбора агента-ломателя:
            // раньше такая строка молча читалась как дробь.
            "1,234",
            "1.234",
            "",
            "   ",
            "не число",
            "1.2.3",
            "12,34,56",
            "USD 150.00",
            "150.00 USD",
            "--5",
            "()",
            "-",
            ",",
            "1e5",
            "0x10"
        ]
    )
    func rejected(raw: String) {
        #expect(AmountNormalizer.normalize(raw) == nil)
    }

    @Test("нормализованная строка действительно принимается Money")
    func normalizedIsAcceptedByMoney() throws {
        let cases = ["150,00", "1\u{00A0}234,56", "(42.50)", "0.01", "-0.01", "1.234.567,89"]
        for raw in cases {
            let normalized = try #require(AmountNormalizer.normalize(raw), "не разобралось: \(raw)")
            _ = try Money(amountString: normalized, currency: "USD")
        }
    }

    @Test("точность не теряется: 0.1 плюс 0.2 равно ровно 0.3")
    func precisionSurvives() throws {
        let tenth = try #require(AmountNormalizer.normalize("0,1"))
        let fifth = try #require(AmountNormalizer.normalize("0,2"))
        let first = try Money(amountString: tenth, currency: "USD")
        let second = try Money(amountString: fifth, currency: "USD")
        let sum = try first.adding(second)
        #expect(sum.amount == Decimal(string: "0.3"))
    }

    @Test("большие суммы не округляются")
    func bigAmountsSurvive() throws {
        let normalized = try #require(AmountNormalizer.normalize("9 999 999 999 999,99"))
        let money = try Money(amountString: normalized, currency: "USD")
        #expect(money.amount == Decimal(string: "9999999999999.99"))
    }
}
