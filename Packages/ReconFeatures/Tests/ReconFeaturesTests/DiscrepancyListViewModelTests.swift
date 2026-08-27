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

    // MARK: Поиск

    @Test("Поиск по идентификатору оставляет только свою операцию")
    func searchByExternalId() {
        let view = model(SampleData.result.discrepancies)
        view.searchQuery = "TX-1002"
        #expect(view.visible.count == 1)
        #expect(view.visible[0].externalId == "TX-1002")
    }

    @Test("Поиск находит и по идентификатору банковской стороны")
    func searchByBankExternalId() {
        // Пара, сведённая фолбэком: идентификаторы разные, и в строке списка
        // виден только шлюзовый. Искать по банковскому всё равно надо —
        // человек приходит со стороны выписки.
        let gateway = Fixtures.transaction(id: "TX-1007", amount: "30.00", side: .gateway)
        let bank = Fixtures.transaction(id: "BNK-777", amount: "30.00", side: .bank)
        let view = model([Discrepancy(kind: .timeShift, gateway: gateway, bank: bank)])
        view.searchQuery = "BNK-777"
        #expect(view.visible.count == 1)
    }

    @Test("Поиск нечувствителен к регистру")
    func searchIgnoresCase() {
        let view = model(SampleData.result.discrepancies)
        view.searchQuery = "tx-1002"
        #expect(view.visible.count == 1)
    }

    @Test("Поиск по сумме принимает и точку, и запятую")
    func searchByAmountInBothNotations() {
        // Формат показа — русский, «-42,50 USD». Человек набирает как придётся,
        // и обе формы обязаны находить одно и то же.
        let withComma = model(SampleData.result.discrepancies)
        withComma.searchQuery = "42,50"
        let withDot = model(SampleData.result.discrepancies)
        withDot.searchQuery = "42.50"
        #expect(withComma.visible.count == 1)
        #expect(withComma.visible[0].externalId == "TX-1002")
        #expect(withDot.visible.map(\.externalId) == withComma.visible.map(\.externalId))
    }

    @Test("Сумма с разделителем разрядов находится в том виде, в каком показана")
    func searchByGroupedAmount() {
        // На экране «1 234,56 USD», и разделитель разрядов там — неразрывный
        // пробел (AmountFormatter). Человек перенабирает строку с клавиатуры
        // обычным пробелом и обязан найти ту же операцию. Нашёл ревьюер:
        // раньше находилась только «сырая» форма без разделителя.
        let gateway = Fixtures.transaction(id: "TX-2001", amount: "1234.56", side: .gateway)
        let discrepancy = Discrepancy(kind: .missingInBank, gateway: gateway)
        for query in ["1 234,56", "1 234.56", "1\u{00A0}234,56", "1234,56", "1234.56", "1234"] {
            let view = model([discrepancy])
            view.searchQuery = query
            #expect(view.visible.count == 1, "запрос «\(query)» не нашёл операцию")
        }
    }

    @Test("Сумма с точкой как разделителем разрядов тоже находится")
    func searchByDotGroupedAmount() {
        // «1.234,56» — запись, которой приложение не показывает, но человек
        // может принести её из чужой выгрузки.
        let gateway = Fixtures.transaction(id: "TX-2001", amount: "1234.56", side: .gateway)
        let view = model([Discrepancy(kind: .missingInBank, gateway: gateway)])
        view.searchQuery = "1.234,56"
        #expect(view.visible.count == 1)
    }

    @Test("Поиск по сумме вместе с валютой — как строка на экране целиком")
    func searchByAmountWithCurrency() {
        let gateway = Fixtures.transaction(id: "TX-2001", amount: "1234.56", side: .gateway)
        let view = model([Discrepancy(kind: .missingInBank, gateway: gateway)])
        view.searchQuery = "1 234,56 USD"
        #expect(view.visible.count == 1)
    }

    @Test("Значок пустого состояния не врёт: галочка только там, где сошлось")
    func emptySymbolTellsTheTruth() {
        let clean = model([])
        #expect(clean.emptySymbol == "checkmark.circle")

        let searched = model(SampleData.result.discrepancies)
        searched.searchQuery = "TX-9999"
        #expect(searched.emptySymbol != "checkmark.circle")

        let filtered = model(SampleData.result.discrepancies)
        filtered.selectedKind = .duplicate
        #expect(filtered.emptySymbol != "checkmark.circle")
        #expect(filtered.emptySymbol != searched.emptySymbol)
    }

    @Test("Пустой запрос и запрос из пробелов ничего не отрезают")
    func blankQueryShowsEverything() {
        let view = model(SampleData.result.discrepancies)
        view.searchQuery = "   "
        #expect(view.visible.count == 3)
    }

    @Test("Поиск и фильтр по классу работают вместе")
    func searchWithKindFilter() {
        let view = model(SampleData.result.discrepancies)
        view.selectedKind = .amountMismatch
        view.searchQuery = "TX-1001"
        // TX-1001 есть, но это timeShift — фильтр класса его не пускает.
        #expect(view.isEmpty)
    }

    @Test("Назначение платежа не участвует в поиске — это недоверенное поле")
    func searchIgnoresDescription() {
        let view = model(SampleData.result.discrepancies)
        view.searchQuery = "Оплата заказа 5521"
        #expect(view.isEmpty)
    }

    @Test("Запрос отрезал всё — третье пустое состояние, не про фильтр")
    func emptyAfterSearch() {
        let view = model(SampleData.result.discrepancies)
        view.searchQuery = "TX-9999"
        #expect(view.isEmpty)
        #expect(view.emptyTitle == "Ничего не найдено")
        #expect(view.emptyHint?.contains("TX-9999") == true)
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
