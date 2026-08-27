import Foundation
import Testing
@testable import ReconImport

/// Тесты самого читателя, в обход `CSVTransactionSource`.
///
/// Они здесь не для полноты, а потому что через публичный вход часть работы
/// читателя не видно. Например, `String(data:encoding:.utf8)` на Apple-платформах
/// сам снимает BOM, и сквозной тест «BOM не мешает» проходит даже если снятие
/// BOM из читателя убрать. Проверка мутацией это показала — см. журнал сессии.
@Suite("CSVReader — низкоуровневый разбор")
struct CSVReaderTests {

    @Test("BOM снимается читателем, а не только декодером Foundation")
    func stripsByteOrderMark() {
        // Если BOM не снять, строка-комментарий перестанет начинаться с решётки,
        // превратится в запись, и разделитель будет определён по запятой внутри
        // даты — то есть развалится всё разом.
        let text = "\u{FEFF}# выгрузка за 25.08.2026, строка-комментарий\n"
            + "external_id;amount;currency;date;description\n"
            + "TX-1;1.00;USD;2026-08-25T10:00:00Z;ок\n"
        let parsed = CSVReader.parse(text)
        #expect(parsed.delimiter == .semicolon)
        // Строка с решёткой теперь доходит до источника с пометкой
        // `looksLikeComment`: решать, комментарий это или операция с
        // идентификатором вида «#5521», должен тот, кто умеет разобрать строку.
        #expect(parsed.records.count == 3)
        #expect(parsed.records.first?.looksLikeComment == true)
        #expect(parsed.records.dropFirst().first?.fields.first == "external_id")
    }

    @Test("разделитель ищется в заголовке, а не в строке-комментарии")
    func delimiterIgnoresComments() {
        let text = "# 1,2,3,4,5,6,7,8,9\nexternal_id;amount\nTX-1;1.00\n"
        #expect(CSVReader.parse(text).delimiter == .semicolon)
    }

    @Test("номер строки записи — это строка её начала в исходном файле")
    func recordLineNumbers() {
        let text = "# комментарий\n"
            + "external_id;description\n"
            + "\n"
            + "TX-1;\"первая\n"
            + "вторая\n"
            + "третья\"\n"
            + "TX-2;после\n"
        let records = CSVReader.parse(text).records
        // Первая запись — помеченный комментарий, дальше заголовок и данные.
        #expect(records.map(\.line) == [1, 2, 4, 7])
        #expect(records.first?.looksLikeComment == true)
    }

    @Test("raw хранит исходный текст записи целиком, включая перенос внутри кавычек")
    func rawKeepsSource() throws {
        let text = "a;b\nTX-1;\"раз\nдва\"\n"
        let records = CSVReader.parse(text).records
        let record = try #require(records.last)
        #expect(record.raw == "TX-1;\"раз\nдва\"")
    }

    @Test("последняя запись без завершающего перевода строки не теряется")
    func lastRecordWithoutNewline() {
        let records = CSVReader.parse("a,b\nTX-1,1").records
        #expect(records.count == 2)
        #expect(records.last?.fields == ["TX-1", "1"])
    }

    @Test("пустой текст даёт ноль записей, а не одну пустую")
    func emptyText() {
        #expect(CSVReader.parse("").records.isEmpty)
        #expect(CSVReader.parse("\n\n\n").records.isEmpty)
    }

    @Test("незакавыченное поле чистится от пробелов, закавыченное — нет")
    func trimmingRules() {
        let records = CSVReader.parse("a;b\n  TX-1  ;\"  с пробелами  \"\n").records
        #expect(records.last?.fields == ["TX-1", "  с пробелами  "])
    }

    @Test("кавычка посреди значения — обычный символ, а не начало поля")
    func quoteInTheMiddle() {
        let records = CSVReader.parse("a\n5\" труба\n").records
        #expect(records.last?.fields == ["5\" труба"])
    }

    @Test("разное число колонок сохраняется как есть — решает вышестоящий слой")
    func raggedRows() {
        let records = CSVReader.parse("a,b,c\n1,2,3\n4,5\n6,7,8,9\n").records
        #expect(records.map(\.fields.count) == [3, 3, 2, 4])
    }
}
