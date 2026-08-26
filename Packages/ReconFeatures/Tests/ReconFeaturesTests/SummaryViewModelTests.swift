import Foundation
import Testing
import ReconDomain
@testable import ReconFeatures

@Suite("Экран сводки")
struct SummaryViewModelTests {

    private func model(_ summary: ReconciliationSummary) -> SummaryViewModel {
        SummaryViewModel(summary: summary)
    }

    @Test("Крупные цифры берутся из сводки и идут в порядке чтения")
    func metrics() {
        let view = model(SampleData.result.summary)
        #expect(view.metrics.map(\.title) == [
            "Операций у шлюза", "Операций у банка", "Сопоставлено пар", "Расхождений"
        ])
        #expect(view.metrics.map(\.value) == ["3", "2", "2", "3"])
    }

    @Test("Дельта показывается по каждой валюте отдельно и не складывается")
    func deltasStaySeparate() {
        let view = model(SampleData.result.summary)
        #expect(view.deltas.count == 2)
        #expect(view.deltas.map(\.currency) == ["EUR", "USD"])
        #expect(view.text(for: view.deltas[0]) == "+99,99 EUR")
        #expect(view.text(for: view.deltas[1]) == "-0,50 USD")
    }

    @Test("Нулевая дельта помечена как сошедшаяся")
    func balancedDelta() {
        let summary = ReconciliationSummary(
            gatewayCount: 1,
            bankCount: 1,
            matchedCount: 1,
            countsByKind: [:],
            deltaByCurrency: ["USD": 0]
        )
        let view = model(summary)
        #expect(view.deltas.first?.isBalanced == true)
        #expect(view.text(for: view.deltas[0]) == "0,00 USD")
    }

    @Test("Классы идут в порядке перечисления, пустые не показываются")
    func kindCountsOrder() {
        let summary = ReconciliationSummary(
            gatewayCount: 5,
            bankCount: 5,
            matchedCount: 3,
            countsByKind: [.timeShift: 2, .missingInBank: 1, .duplicate: 0],
            deltaByCurrency: [:]
        )
        let view = model(summary)
        #expect(view.kindCounts.map(\.kind) == [.missingInBank, .timeShift])
        #expect(view.kindCounts.map(\.count) == [1, 2])
    }

    @Test("Чистая сверка сообщает об этом прямо")
    func cleanHeadline() {
        let view = model(Fixtures.emptySummary)
        #expect(view.isClean)
        #expect(view.headline == "Расхождений не найдено")
        #expect(view.deltas.isEmpty)
    }

    @Test("Есть расхождения — в заголовке их число")
    func headlineWithDiscrepancies() {
        let view = model(SampleData.result.summary)
        #expect(view.isClean == false)
        #expect(view.headline == "Найдено расхождений: 3")
    }
}
