import Foundation
import ReconDomain
import ReconFeatures
import Testing
@testable import ReconComposition

/// Демонаборы из `fixtures/demo/` — те, что подкладывают в приложение руками.
///
/// Их эталон описан в `fixtures/demo/EXPECTED.md`, и без прогона он живёт
/// ровно до первой правки данных. Здесь наборы проходят весь настоящий путь —
/// парсер `ReconImport`, движок `ReconDomain`, вью-модель импорта, — и цифры
/// сверяются с эталоном.
///
/// Тест намеренно лежит в `ReconComposition`: только здесь встречаются
/// настоящий парсер и настоящий движок.
@Suite("Демонаборы fixtures/demo")
@MainActor
struct DemoScenarioTests {

    /// Демонаборы лежат в корне репозитория, а пакет — в `Packages/…`,
    /// поэтому путь считается от расположения этого файла.
    private static var demoDirectory: URL {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url.appendingPathComponent("fixtures/demo")
    }

    /// Прогоняет пару файлов ровно так, как это делает приложение,
    /// и отдаёт саму вью-модель — вместе с ошибками разбора.
    private func run(_ scenario: String) async throws -> ImportViewModel {
        let model = AppComposition().makeImportViewModel()
        for side in [Side.gateway, Side.bank] {
            let name = "\(scenario)-\(side == .gateway ? "gateway" : "bank").csv"
            let url = Self.demoDirectory.appendingPathComponent(name)
            let data = try Data(contentsOf: url)
            model.select(SelectedFile(name: name, data: data), for: side)
        }
        await model.reconcile()
        return model
    }

    /// Результат сверки — то же самое, но когда ошибки разбора не нужны.
    private func reconcile(_ scenario: String) async throws -> ReconciliationResult {
        try #require(await run(scenario).result)
    }

    private func count(_ result: ReconciliationResult, _ kind: DiscrepancyKind) -> Int {
        result.discrepancies.filter { $0.kind == kind }.count
    }

    private func money(_ text: String) -> Decimal {
        Decimal(string: text)!
    }

    @Test("«Рабочий день»: 14 расхождений всех шести классов")
    func dayScenario() async throws {
        let result = try await reconcile("day")

        #expect(result.summary.gatewayCount == 121)
        #expect(result.summary.bankCount == 119)
        #expect(result.summary.matchedCount == 117)
        #expect(result.discrepancies.count == 14)

        #expect(count(result, .missingInBank) == 4)
        #expect(count(result, .missingInGateway) == 2)
        #expect(count(result, .amountMismatch) == 3)
        #expect(count(result, .duplicate) == 1)
        #expect(count(result, .timeShift) == 3)
        #expect(count(result, .matchedByAmount) == 1)
    }

    @Test("«Рабочий день»: дельта считается по каждой валюте отдельно")
    func dayDelta() async throws {
        let result = try await reconcile("day")

        // GBP ноль не потому, что расхождений в фунтах нет, а потому что
        // единственная пара в них сведена фолбэком и гасит сама себя.
        #expect(result.summary.deltaByCurrency["USD"] == money("3001.72"))
        #expect(result.summary.deltaByCurrency["EUR"] == money("150.10"))
        #expect(result.summary.deltaByCurrency["GBP"] == money("0.00"))
    }

    @Test("«Рабочий день»: закладки на месте поимённо")
    func dayNamedPlants() async throws {
        let result = try await reconcile("day")

        func kind(_ key: String) -> DiscrepancyKind? {
            result.discrepancies.first {
                $0.gateway?.externalId == key || $0.bank?.externalId == key
            }?.kind
        }

        #expect(kind("TX-3013") == .amountMismatch)   // копейка
        #expect(kind("TX-3044") == .amountMismatch)   // десятка
        #expect(kind("TX-3077") == .amountMismatch)   // та же цифра, другая валюта
        #expect(kind("TX-3022") == .timeShift)        // сдвиг внутри окна
        #expect(kind("TX-3095") == .timeShift)        // сдвиг за окном
        #expect(kind("TX-3050") == .matchedByAmount)  // сведено по сумме, ключи разные
        #expect(kind("BNK-804") == .timeShift)        // сведено фолбэком и разошлось по времени
        #expect(kind("BNK-801") == .missingInGateway)
        #expect(kind("TX-3061") == .missingInBank)
    }

    @Test("«Чистый день»: расхождений нет, дельта нулевая")
    func cleanScenario() async throws {
        let result = try await reconcile("clean")

        #expect(result.summary.gatewayCount == 40)
        #expect(result.summary.bankCount == 40)
        #expect(result.summary.matchedCount == 40)
        #expect(result.discrepancies.isEmpty)
        for (_, delta) in result.summary.deltaByCurrency {
            #expect(delta == 0)
        }
    }

    @Test("«Грязный день»: пять битых строк не мешают сверке остальных")
    func messyScenario() async throws {
        let model = try await run("messy-day")
        let result = try #require(model.result)

        // Битые строки видны на экране импорта, а не проглочены молча.
        #expect(model.failureCount == 5)
        #expect(model.warningCount == 1)   // многострочное описание внутри кавычек

        #expect(result.summary.gatewayCount == 9)
        #expect(result.summary.bankCount == 9)
        #expect(result.summary.matchedCount == 8)
        #expect(result.discrepancies.count == 4)
        #expect(count(result, .amountMismatch) == 1)
        #expect(count(result, .timeShift) == 1)
        #expect(count(result, .missingInBank) == 1)
        #expect(count(result, .missingInGateway) == 1)
    }
}
