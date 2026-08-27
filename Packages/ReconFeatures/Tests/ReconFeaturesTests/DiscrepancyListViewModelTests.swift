import Foundation
import Testing
import ReconDomain
@testable import ReconFeatures

@Suite("Список расхождений")
@MainActor
struct DiscrepancyListViewModelTests {

    private func model(_ discrepancies: [Discrepancy]) -> DiscrepancyListViewModel {
        DiscrepancyListViewModel(
            discrepancies: discrepancies,
            amounts: AmountFormatter(),
            moments: Fixtures.moments
        )
    }

    @Test("Без фильтра видно всё")
    func showsEverything() {
        let view = model(SampleData.result.discrepancies)
        #expect(view.visible.count == 3)
        #expect(view.isEmpty == false)
    }

    @Test("Фильтр по классу оставляет только свой класс")
    func filterByKind() {
        let view = model(SampleData.result.discrepancies)
        view.selectedKind = .amountMismatch
        #expect(view.visible.count == 1)
        #expect(view.visible.allSatisfy { $0.kind == .amountMismatch })
    }

    @Test("Варианты фильтра — «Все» плюс только встретившиеся классы, с количеством")
    func filterOptions() throws {
        let view = model(SampleData.result.discrepancies)
        let options = view.filters
        let first = try #require(options.first)
        #expect(first.kind == nil)
        #expect(first.title == "Все")
        #expect(first.count == 3)
        #expect(view.filters.dropFirst().map(\.kind) == [
            .missingInBank, .amountMismatch, .timeShift
        ])
        #expect(view.filters.dropFirst().allSatisfy { $0.count == 1 })
        // Классов, которых нет в данных, среди вариантов быть не должно.
        #expect(view.filters.contains { $0.kind == .duplicate } == false)
    }

    @Test("Расхождений нет вовсе — своё пустое состояние")
    func emptyResult() {
        let view = model([])
        #expect(view.isEmpty)
        #expect(view.emptyTitle == "Расхождений не найдено")
        #expect(view.emptyHint == "Обе стороны сошлись полностью.")
    }

    @Test("Фильтр отрезал всё — текст другой, иначе это ложь")
    func emptyAfterFilter() {
        let view = model(SampleData.result.discrepancies)
        view.selectedKind = .duplicate
        #expect(view.isEmpty)
        #expect(view.emptyTitle == "Нет расхождений этого класса")
        #expect(view.emptyHint?.contains("Дубль") == true)
    }

    @Test("В строке списка — класс, идентификатор, сумма с валютой и дата")
    func rowContents() {
        let view = model(SampleData.result.discrepancies)
        let row = view.row(for: SampleData.result.discrepancies[1])
        #expect(row.kind == .amountMismatch)
        #expect(row.externalId == "TX-1002")
        #expect(row.amountText == "-42,50 USD")
        #expect(row.dateText == "25.08.2026 11:02")
    }

    @Test("Строка для расхождения без стороны шлюза берёт данные банка")
    func rowFallsBackToBank() {
        let bank = Fixtures.transaction(id: "TX-777", amount: "10.00", currency: "EUR", side: .bank)
        let view = model([Discrepancy(kind: .missingInGateway, bank: bank)])
        let row = view.row(for: view.visible[0])
        #expect(row.externalId == "TX-777")
        #expect(row.amountText == "10,00 EUR")
    }
}
