import Foundation
import ReconDomain
import Testing
@testable import ReconImport

/// Сбежавшая кавычка: запись втягивает в себя следующие строки файла.
///
/// Отличить это от законного перевода строки внутри кавычек нельзя —
/// синтаксически обе записи корректны и имеют верное число колонок.
/// Поэтому импорт не отвергает такую запись, а предупреждает о ней.
@Suite("Сбежавшая кавычка")
struct RunawayQuoteTests {

    private func load(_ csv: String) throws -> ImportResult {
        try CSVTransactionSource().load(from: Data(csv.utf8), side: .gateway)
    }

    @Test("Кавычка, закрытая позже по файлу, больше не теряет операции молча")
    func warnsWhenQuoteClosesLater() throws {
        let result = try load("""
        external_id,amount,currency,date,description
        TX-1,100.00,USD,2026-08-25T10:00:00Z,Первая
        TX-2,200.00,USD,2026-08-25T11:00:00Z,"ООО Ромашка
        TX-3,300.00,USD,2026-08-25T12:00:00Z,Третья
        TX-4,400.00,USD,2026-08-25T13:00:00Z,"ООО Василёк"
        """)

        // Операции TX-3 и TX-4 действительно втянулись в описание TX-2 —
        // это неустранимо. Но теперь про это сказано вслух.
        #expect(result.transactions.count == 2)
        #expect(result.warnings.count == 1)

        let warning = try #require(result.warnings.first)
        #expect(warning.severity == .warning)
        #expect(warning.line == 3)
        // Предупреждение обязано назвать диапазон строк, иначе искать негде.
        #expect(warning.reason.contains("3–5"))
    }

    @Test("Законный перевод строки внутри кавычек тоже предупреждает — цена честности")
    func warnsOnLegitimateMultilineField() throws {
        let result = try load("""
        external_id,amount,currency,date,description
        TX-1,100.00,USD,2026-08-25T10:00:00Z,"Оплата по счёту 5521,
        вторая строка описания"
        """)

        #expect(result.transactions.count == 1)
        #expect(result.failures.isEmpty)
        #expect(result.warnings.count == 1)
        #expect(result.warnings.first?.line == 2)
    }

    @Test("Обычный файл предупреждений не даёт")
    func quietOnPlainFile() throws {
        let result = try load("""
        external_id,amount,currency,date,description
        TX-1,100.00,USD,2026-08-25T10:00:00Z,Первая
        TX-2,200.00,USD,2026-08-25T11:00:00Z,Вторая
        """)

        #expect(result.transactions.count == 2)
        #expect(result.issues.isEmpty)
    }

    @Test("Незакрытая до конца файла кавычка — по-прежнему отказ, а не предупреждение")
    func unterminatedIsStillFailure() throws {
        let result = try load("""
        external_id,amount,currency,date,description
        TX-1,100.00,USD,2026-08-25T10:00:00Z,Первая
        TX-2,200.00,USD,2026-08-25T11:00:00Z,"без закрывающей
        TX-3,300.00,USD,2026-08-25T12:00:00Z,Третья
        """)

        #expect(result.failures.count == 1)
        #expect(result.failures.first?.severity == .failure)
        // Строки после битой разбираются — это требование SPEC §2.
        #expect(result.transactions.map(\.externalId) == ["TX-1", "TX-3"])
    }

    @Test("Отказы и предупреждения разделены и не смешиваются")
    func severitiesAreSeparate() throws {
        let result = try load("""
        external_id,amount,currency,date,description
        TX-1,не число,USD,2026-08-25T10:00:00Z,Битая сумма
        TX-2,200.00,USD,2026-08-25T11:00:00Z,"Многострочное
        описание"
        """)

        #expect(result.failures.count == 1)
        #expect(result.warnings.count == 1)
        #expect(result.issues.count == 2)
    }
}
