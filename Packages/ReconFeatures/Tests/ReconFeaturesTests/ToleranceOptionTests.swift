import Foundation
import Testing
import ReconDomain
@testable import ReconFeatures

@Suite("Окно допуска — подписи и набор значений")
struct ToleranceOptionTests {

    @Test("Значение по умолчанию — пять минут из спецификации")
    func defaultMatchesSpec() {
        #expect(ToleranceOption.default.rawValue == 300)
        #expect(ReconciliationOptions.default.timeTolerance == ToleranceOption.default.rawValue)
    }

    @Test("Ноль называется словами, а не «0 мин»")
    func exactIsNamedInWords() {
        #expect(ToleranceOption.shortTitle(for: 0) == "точное совпадение")
        #expect(ToleranceOption.exact.title == "Точное совпадение")
    }

    @Test("Окно не из набора называется своим значением, а не подменяется умолчанием")
    func customIntervalKeepsItsValue() {
        // ReconciliationOptions принимает любое неотрицательное значение,
        // поэтому набор из пяти пунктов — не весь возможный вход.
        #expect(ToleranceOption(rawValue: 120) == nil)
        #expect(ToleranceOption.shortTitle(for: 120) == "2 мин")
        #expect(ToleranceOption.title(for: 120) == "2 мин")
        #expect(ToleranceOption.shortTitle(for: 90) == "90 с")
    }

    @Test("Набор значений для выбора включает текущее, даже если его нет в наборе")
    func choicesIncludeCurrentValue() {
        // Иначе экран импорта показывал бы «5 минут», а сводка и отчёт —
        // «2 мин»: два места расходятся ровно в том, ради чего всё делалось.
        // Нашёл независимый ревьюер.
        #expect(ToleranceOption.choices(including: 300) == ToleranceOption.allCases.map(\.rawValue))
        let withCustom = ToleranceOption.choices(including: 120)
        #expect(withCustom.contains(120))
        #expect(withCustom == withCustom.sorted())
        #expect(withCustom.count == ToleranceOption.allCases.count + 1)
    }

    @Test("Враждебное значение не превращается в «nan с» на экране")
    func hostileIntervalsAreNamedSafely() {
        // Домен такие отвергнет, но подпись строится раньше проверки.
        #expect(ToleranceOption.shortTitle(for: -60) == "значение не годится")
        #expect(ToleranceOption.shortTitle(for: .infinity) == "значение не годится")
        #expect(ToleranceOption.shortTitle(for: .nan) == "значение не годится")
        #expect(ToleranceOption.choices(including: .nan) == ToleranceOption.allCases.map(\.rawValue))
    }
}
