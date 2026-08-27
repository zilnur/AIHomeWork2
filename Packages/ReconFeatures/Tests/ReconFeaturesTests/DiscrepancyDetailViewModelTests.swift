import Foundation
import Testing
import ReconDomain
@testable import ReconFeatures

@Suite("Карточка расхождения")
struct DiscrepancyDetailViewModelTests {

    private func model(_ discrepancy: Discrepancy) -> DiscrepancyDetailViewModel {
        DiscrepancyDetailViewModel(
            discrepancy: discrepancy,
            amounts: AmountFormatter(),
            moments: Fixtures.moments
        )
    }

    @Test("Обе стороны рядом, различие помечено")
    func marksDifference() {
        let view = model(SampleData.result.discrepancies[1])
        let amountRow = try? #require(view.rows.first { $0.field == "Сумма" })
        #expect(amountRow?.gateway == "-42,50 USD")
        #expect(amountRow?.bank == "-42,00 USD")
        #expect(amountRow?.differs == true)

        let idRow = try? #require(view.rows.first { $0.field == "Идентификатор" })
        #expect(idRow?.differs == false)
    }

    @Test("Разница сумм считается через Money, в одной валюте")
    func amountDifference() {
        let view = model(SampleData.result.discrepancies[1])
        #expect(view.amountDifferenceText == "-0,50 USD")
        #expect(view.amountDifferenceNote == nil)
    }

    @Test("Разные валюты — числа нет, есть объяснение почему")
    func currencyMismatchHasNoNumber() {
        let gateway = Fixtures.transaction(amount: "100.00", currency: "USD", side: .gateway)
        let bank = Fixtures.transaction(amount: "100.00", currency: "EUR", side: .bank)
        let view = model(Discrepancy(kind: .amountMismatch, gateway: gateway, bank: bank))
        #expect(view.amountDifferenceText == nil)
        let note = try? #require(view.amountDifferenceNote)
        #expect(note?.contains("USD") == true)
        #expect(note?.contains("EUR") == true)
    }

    @Test("Одной стороны нет — прочерк вместо пустоты, и сказано, какой стороны нет")
    func missingSide() {
        let view = model(SampleData.result.discrepancies[2])
        #expect(view.missingSide == .bank)
        #expect(view.missingSideText == "Операции нет в банковской выписке.")
        #expect(view.rows.allSatisfy { $0.bank == "—" })
        // Сравнивать не с чем — «различается» здесь было бы бессмысленно.
        #expect(view.rows.allSatisfy { $0.differs == false })
        #expect(view.amountDifferenceText == nil)
        #expect(view.timeDifferenceText == nil)
    }

    @Test("Нет операции у шлюза — сторона названа правильно")
    func missingGatewaySide() {
        let bank = Fixtures.transaction(side: .bank)
        let view = model(Discrepancy(kind: .missingInGateway, bank: bank))
        #expect(view.missingSide == .gateway)
        #expect(view.missingSideText == "Операции нет в выгрузке шлюза.")
    }

    @Test("Сдвиг по времени описан словами и с направлением")
    func timeShiftText() {
        let view = model(SampleData.result.discrepancies[0])
        #expect(view.timeDifferenceText == "Банк позже на 2 мин.")
    }

    @Test("Банк раньше шлюза — направление меняется")
    func timeShiftBackwards() {
        let gateway = Fixtures.transaction(date: "2026-08-25T10:05:00Z", side: .gateway)
        let bank = Fixtures.transaction(date: "2026-08-25T10:00:00Z", side: .bank)
        let view = model(Discrepancy(kind: .timeShift, gateway: gateway, bank: bank))
        #expect(view.timeDifferenceText == "Банк раньше на 5 мин.")
    }

    @Test("Совпавшие даты не порождают текста о сдвиге")
    func noTimeShift() {
        let gateway = Fixtures.transaction(side: .gateway)
        let bank = Fixtures.transaction(amount: "1.00", side: .bank)
        let view = model(Discrepancy(kind: .amountMismatch, gateway: gateway, bank: bank))
        #expect(view.timeDifferenceText == nil)
    }

    @Test("Длительность читается по-русски на всех порядках")
    func durationWording() {
        #expect(DiscrepancyDetailViewModel.duration(seconds: 42) == "42 с")
        #expect(DiscrepancyDetailViewModel.duration(seconds: 120) == "2 мин")
        #expect(DiscrepancyDetailViewModel.duration(seconds: 125) == "2 мин 5 с")
        #expect(DiscrepancyDetailViewModel.duration(seconds: 7200) == "2 ч")
        #expect(DiscrepancyDetailViewModel.duration(seconds: 7500) == "2 ч 5 мин")
    }

    @Test("Назначение платежа помечено как недоверенное поле")
    func untrustedNotice() {
        let view = model(SampleData.result.discrepancies[0])
        #expect(view.untrustedFieldNotice.contains("Назначение"))
        let row = try? #require(view.rows.first { $0.field == "Назначение" })
        #expect(row?.gateway == "Оплата заказа 5521")
        #expect(row?.bank == "ORDER 5521")
        #expect(row?.differs == true)
    }
}
