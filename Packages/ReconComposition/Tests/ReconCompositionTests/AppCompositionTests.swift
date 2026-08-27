import Foundation
import ReconDomain
import ReconFeatures
import Testing
@testable import ReconComposition

@Suite("Сборка приложения")
@MainActor
struct AppCompositionTests {

    private func file(_ name: String, _ csv: String) -> SelectedFile {
        SelectedFile(name: name, data: Data(csv.utf8))
    }

    @Test("Собирается вью-модель стартового экрана")
    func buildsImportViewModel() {
        let model = AppComposition().makeImportViewModel()
        #expect(model.state == .awaitingFiles)
        #expect(model.file(for: .gateway) == nil)
        #expect(model.file(for: .bank) == nil)
    }

    @Test("Приложение собрано на настоящих реализациях, а не на заглушках")
    func usesRealImplementations() async throws {
        // Заглушка всегда возвращает SampleData.result и вход игнорирует.
        // Настоящая связка на файлах с одним заголовком обязана дать пустой
        // результат — по этому и отличаем одно от другого.
        let model = AppComposition().makeImportViewModel()
        let header = "external_id,amount,currency,date,description\n"
        model.select(file("gateway.csv", header), for: .gateway)
        model.select(file("bank.csv", header), for: .bank)

        await model.reconcile()

        let result = try #require(model.result)
        #expect(result.summary.gatewayCount == 0)
        #expect(result.summary.bankCount == 0)
        #expect(result.discrepancies.isEmpty)
    }

    @Test("Настоящий парсер и настоящий движок находят расхождение")
    func findsRealDiscrepancy() async throws {
        let model = AppComposition().makeImportViewModel()
        model.select(file("gateway.csv", """
        external_id,amount,currency,date,description
        TX-1,150.00,USD,2026-08-25T10:15:00Z,Оплата
        """), for: .gateway)
        model.select(file("bank.csv", """
        external_id,amount,currency,date,description
        TX-1,149.00,USD,2026-08-25T10:15:00Z,ORDER
        """), for: .bank)

        await model.reconcile()

        let result = try #require(model.result)
        #expect(result.discrepancies.count == 1)
        #expect(result.discrepancies.first?.kind == .amountMismatch)
        #expect(result.summary.deltaByCurrency["USD"] == Decimal(string: "1.00"))
    }
}
