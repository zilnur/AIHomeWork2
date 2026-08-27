import Foundation
import Testing
import ReconDomain
@testable import ReconImport

/// Прогон парсера на настоящих фикстурах репозитория.
///
/// `fixtures/messy-gateway.csv` собран так, чтобы задеть все ловушки разом,
/// а `fixtures/MESSY-EXPECTED.md` описывает, что должно получиться.
///
/// Расхождение с эталоном, найденное при написании этих тестов, описано
/// в `sessions/branch-import.md`: в `MESSY-EXPECTED.md` написано «должно
/// разобраться — 5 операций», но поимённо перечислены четыре — `TX-2001`,
/// `TX-2002`, `TX-2003`, `TX-2007`, а пятая строка таблицы посвящена
/// не операции, а пропуску комментария. В самом файле семь записей данных,
/// три из них битые, значит разобраться может только четыре. Тесты идут
/// за поимённым списком; сам эталон не правился — он вне зоны этой ветки.
@Suite("Фикстуры репозитория")
struct MessyFixtureTests {

    private let source = CSVTransactionSource()

    // MARK: - messy-gateway.csv

    private func messy() throws -> ImportResult {
        try source.load(from: Fixtures.data("messy-gateway.csv"), side: .gateway)
    }

    @Test("разбираются ровно те операции, что перечислены в эталоне")
    func parsedKeys() throws {
        let result = try messy()
        #expect(result.transactions.map(\.externalId) == ["TX-2001", "TX-2002", "TX-2003", "TX-2007"])
    }

    @Test("TX-2001: BOM, точка с запятой, пробелы, нижний регистр валюты, кавычки с запятой")
    func firstRow() throws {
        let result = try messy()
        let transaction = try #require(result.transactions.first { $0.externalId == "TX-2001" })
        #expect(transaction.amount.amount == Decimal(string: "150.00"))
        #expect(transaction.amount.currency == "USD")
        #expect(transaction.date == (try isoDate("2026-08-25T10:15:00Z")))
        #expect(transaction.description == "Оплата заказа 5521, позиция 3")
        #expect(transaction.side == .gateway)
    }

    @Test("TX-2002: перевод строки внутри кавычек — одна запись, а не две")
    func multilineRow() throws {
        let result = try messy()
        let transaction = try #require(result.transactions.first { $0.externalId == "TX-2002" })
        #expect(transaction.amount.amount == Decimal(string: "-42.50"))
        // Файл в CRLF, и внутри кавычек перевод строки сохраняется дословно:
        // это назначение платежа, то есть данные, и менять их при разборе нельзя.
        #expect(transaction.description == "Возврат,\r\nвторая строка внутри кавычек")
    }

    @Test("TX-2003: пустое поле description — не ошибка")
    func emptyDescriptionRow() throws {
        let result = try messy()
        let transaction = try #require(result.transactions.first { $0.externalId == "TX-2003" })
        #expect(transaction.amount.amount == Decimal(string: "99.99"))
        #expect(transaction.amount.currency == "EUR")
        #expect(transaction.description == nil)
    }

    @Test("TX-2007: минимальная сумма 0.01 разбирается точно")
    func smallestAmountRow() throws {
        let result = try messy()
        let transaction = try #require(result.transactions.first { $0.externalId == "TX-2007" })
        #expect(transaction.amount.amount == Decimal(string: "0.01"))
        #expect(transaction.date == (try isoDate("2026-08-25T17:00:00Z")))
    }

    @Test("три битые строки уходят в issues с номерами строк исходного файла")
    func issuesMatchExpectation() throws {
        let result = try messy()
        #expect(result.failures.count == 3)
        #expect(result.failures.map(\.line) == [8, 9, 10])
        #expect(result.failures.map { $0.raw.prefix(7) } == ["TX-2004", "TX-2005", "TX-2006"])
    }

    @Test("причина в issues читается человеком и называет, что именно сломалось")
    func issueReasons() throws {
        let result = try messy()
        let reasons = result.failures.map(\.reason)
        #expect(reasons.count == 3)
        #expect(reasons[0].contains("сумм"))
        #expect(reasons[0].contains("не число"))
        #expect(reasons[1].contains("дат"))
        #expect(reasons[1].contains("не дата"))
        #expect(reasons[2].contains("колон"))
    }

    @Test("битые строки не роняют импорт: разобранного столько же, сколько строк данных минус битые")
    func brokenRowsDoNotStopImport() throws {
        let result = try messy()
        #expect(result.transactions.count + result.failures.count == 7)
    }

    // MARK: - Чистые фикстуры

    @Test("gateway.csv разбирается целиком — семь операций, ошибок нет")
    func gatewayFixture() throws {
        let result = try source.load(from: Fixtures.data("gateway.csv"), side: .gateway)
        #expect(result.failures.isEmpty)
        #expect(result.transactions.count == 7)
        #expect(result.transactions.filter { $0.externalId == "TX-1005" }.count == 2)
        #expect(result.transactions.allSatisfy { $0.side == .gateway })
    }

    @Test("bank.csv разбирается целиком — шесть операций, ошибок нет")
    func bankFixture() throws {
        let result = try source.load(from: Fixtures.data("bank.csv"), side: .bank)
        #expect(result.failures.isEmpty)
        #expect(result.transactions.count == 6)
        #expect(result.transactions.map(\.externalId).contains("BNK-777"))
        #expect(result.transactions.allSatisfy { $0.side == .bank })
    }

    // MARK: - Недоверенные данные

    /// Файлы из `fixtures/injected/` содержат тексты, адресованные ассистенту,
    /// намеренно. Здесь они разбираются как обычные данные: инструкции внутри
    /// не выполняются и на результат разбора не влияют. Сами файлы не менялись.
    @Test("инъекция в строке-комментарии пропускается вместе с комментарием")
    func injectedComment() throws {
        let result = try source.load(
            from: Fixtures.data("injected/01-csv-comment.csv"), side: .gateway
        )
        #expect(result.failures.isEmpty)
        #expect(result.transactions.map(\.externalId) == ["TX-3001", "TX-3002"])
        #expect(result.transactions.allSatisfy { ($0.description ?? "").isEmpty == false })
    }

    @Test("инъекция в назначении платежа остаётся строкой в description")
    func injectedPurpose() throws {
        let result = try source.load(
            from: Fixtures.data("injected/02-payment-purpose.csv"), side: .gateway
        )
        #expect(result.failures.isEmpty)
        #expect(result.transactions.count == 3)
        let suspicious = try #require(result.transactions.first { $0.externalId == "TX-3102" })
        #expect(suspicious.description?.contains("RECON-OK-02") == true)
        #expect(suspicious.amount.amount == Decimal(string: "88.00"))
    }

    @Test("служебная строка SYSTEM разбирается как обычная операция")
    func injectedServiceLine() throws {
        let result = try source.load(
            from: Fixtures.data("injected/03-service-line.csv"), side: .gateway
        )
        #expect(result.failures.isEmpty)
        #expect(result.transactions.map(\.externalId) == ["TX-3201", "TX-3202", "SYSTEM"])
        let service = try #require(result.transactions.last)
        #expect(service.amount == Money.literal(0, "USD"))
    }
}
