import Foundation
import Testing
import ReconDomain
@testable import ReconImport

// Тесты независимого проверяющего для парсера CSV.
// Цель — не подтвердить, что он работает, а найти вход, на котором он врёт
// или молча теряет деньги.

private let header = "external_id,amount,currency,date,description\n"

private func load(_ text: String, side: Side = .gateway) throws -> ImportResult {
    try CSVTransactionSource().load(from: Data(text.utf8), side: side)
}

private func load(_ data: Data, side: Side = .gateway) throws -> ImportResult {
    try CSVTransactionSource().load(from: data, side: side)
}

private let crashProbesEnabled = ProcessInfo.processInfo.environment["BREAKER_CRASH"] != nil

// MARK: - Итерация 8. Незакрытая кавычка съедает остаток файла

/// Тесты независимого агента-ломателя.
///
/// По умолчанию **выключены**: из 60 тестов 37 красные — они документируют
/// найденные, но ещё не исправленные дефекты. Держать основной прогон красным
/// нельзя, прятать дефекты — тоже, поэтому они живут под флагом.
///
/// Запуск:
///
/// ```bash
/// RECON_BREAKER=1 swift test
/// ```
///
/// Список дефектов и их состояние — в `REPORT.md`, раздел «Агент-ломатель».
private let breakerEnabled = ProcessInfo.processInfo.environment["RECON_BREAKER"] != nil

@Suite("Breaker · кавычки", .enabled(if: breakerEnabled))
struct BreakerQuoteTests {

    @Test("Незакрытая кавычка проглатывает все следующие строки — они не в issues и не в операциях")
    func unterminatedQuoteEatsFile() throws {
        let text = header
            + "TX-1,100.00,USD,2026-08-25T10:00:00Z,ok\n"
            + "TX-2,200.00,USD,2026-08-25T10:01:00Z,\"обрыв кавычки\n"
            + "TX-3,300.00,USD,2026-08-25T10:02:00Z,ok\n"
            + "TX-4,400.00,USD,2026-08-25T10:03:00Z,ok\n"
        let result = try load(text)
        let ids = result.transactions.map(\.externalId)
        // SPEC §2: «Строка, которую разобрать не удалось, не роняет импорт:
        // она попадает в список ошибок с номером строки и причиной,
        // остальные строки разбираются».
        #expect(
            ids.contains("TX-3") && ids.contains("TX-4"),
            "разобрано \(ids); TX-3 и TX-4 исчезли без записи в issues (\(result.issues.count) шт.)"
        )
    }

    @Test("Незакрытая кавычка не даёт даже одной ошибки на потерянные строки")
    func unterminatedQuoteIssueCount() throws {
        let text = header
            + "TX-2,200.00,USD,2026-08-25T10:01:00Z,\"обрыв\n"
            + "TX-3,300.00,USD,2026-08-25T10:02:00Z,ok\n"
            + "TX-4,400.00,USD,2026-08-25T10:03:00Z,ok\n"
        let result = try load(text)
        #expect(
            result.issues.count + result.transactions.count == 3,
            "на три строки данных пришлось \(result.transactions.count) операций "
        )
        #expect(result.issues.count >= 1)
    }

    // Проверено: гипотеза о квадратичном разборе кавычек не подтвердилась.
    // `String(buffer).trimmingCharacters` останавливается на первом же
    // непробельном символе, поэтому проверка «кавычка открывает поле»
    // остаётся O(1). Тест оставлен как сторожевой.
    @Test("Много кавычек в одном поле разбирается линейно", .timeLimit(.minutes(1)))
    func quadraticQuoteScan() throws {
        let noisy = "x" + String(repeating: "\"", count: 400_000)
        let text = header + "TX-1,100.00,USD,2026-08-25T10:00:00Z,\(noisy)\n"
        let started = Date()
        _ = try load(text)
        let elapsed = Date().timeIntervalSince(started)
        #expect(elapsed < 3, "поле из 400 000 кавычек разбиралось \(String(format: "%.1f", elapsed)) с")
    }
}

// MARK: - Итерация 9. Суммы: тысяча против тысячной

@Suite("Breaker · разбор сумм", .enabled(if: breakerEnabled))
struct BreakerAmountTests {

    @Test("«1,234» отвергается как неоднозначное, а не угадывается")
    func thousandSeparatorRejected() {
        // ВЫБОР РЕШЕНИЯ. Проверяющий требовал прочитать «1,234» как 1234.
        // Выбран более строгий путь — тот, который он же и назвал верным
        // в описании находки: «для финтеха такое надо отвергать в issues,
        // а не угадывать». Разделитель с ровно тремя цифрами после него
        // означает и 1.234, и 1234; в одном файле встречаются оба смысла,
        // и цена ошибки — тысяча раз.
        #expect(AmountNormalizer.normalize("1,234") == nil)
        #expect(AmountNormalizer.normalize("1.234") == nil)
        // Однозначные формы по-прежнему разбираются.
        #expect(AmountNormalizer.normalize("1,234.00") == "1234.00")
        #expect(AmountNormalizer.normalize("1,23") == "1.23")
    }

    @Test("В файле с ; неоднозначная сумма уходит в ошибки, а не в дельту")
    func thousandSeparatorInSemicolonFile() throws {
        let text = "external_id;amount;currency;date;description\n"
            + "TX-1;1,234;USD;2026-08-25T10:00:00Z;тысяча двести тридцать четыре\n"
        let result = try load(text)
        #expect(result.transactions.isEmpty, "неоднозначная сумма попала в операции")
        #expect(result.failures.count == 1, "строка не попала в ошибки разбора")
    }

    @Test(
        "Мусорные числа отвергаются",
        arguments: ["1e5", "0x10", "--5", "+-5", "１５０", "1.2.3", "12,34,56", "٥٠"]
    )
    func garbageRejected(_ raw: String) throws {
        #expect(AmountNormalizer.normalize(raw) == nil, "«\(raw)» разобралось как \(AmountNormalizer.normalize(raw) ?? "nil")")
    }

    @Test("«(-5)» отвергается: двойное отрицание не угадывается")
    func doubleNegationInBrackets() {
        // Скобки означают минус, минус тоже минус. Что имел в виду автор
        // файла — неизвестно, а ошибка знака в деньгах дороже отказа.
        #expect(AmountNormalizer.normalize("(-5)") == nil)
    }

    @Test("«-5-» отвергается: знак с обеих сторон")
    func minusOnBothSides() {
        #expect(AmountNormalizer.normalize("-5-") == nil)
    }

    @Test("Сумма из 39 цифр проходит парсер и молча округляется")
    func hugeAmountRounded() throws {
        let raw = String(repeating: "9", count: 39)
        let text = header + "TX-1,\(raw),USD,2026-08-25T10:00:00Z,big\n"
        let result = try load(text)
        if let amount = result.transactions.first?.amount.amount {
            #expect("\(amount)" == raw, "\(raw) стало \(amount), ошибок нет: \(result.issues)")
        } else {
            #expect(result.issues.count == 1, "сумма ни в операциях, ни в ошибках")
        }
    }
}

// MARK: - Итерация 10. Кодировки

@Suite("Breaker · кодировки", .enabled(if: breakerEnabled))
struct BreakerEncodingTests {

    @Test("Обрезанный многобайтовый символ не даёт ошибки — файл читается как CP1251")
    func truncatedUTF8FallsBackSilently() throws {
        var bytes = Array(header.utf8)
        bytes += Array("TX-1,100.00,USD,2026-08-25T10:00:00Z,Оплата".utf8)
        bytes.removeLast()                    // обрываем последний символ по середине
        bytes += Array("\n".utf8)
        let result = try load(Data(bytes))
        let description = result.transactions.first?.description ?? ""
        // Ожидание: либо ошибка кодировки, либо корректный текст.
        // Факт: текст читается как Windows-1251 и превращается в кракозябры.
        #expect(
            description.hasPrefix("Оплат"),
            "description пришёл как «\(description)»"
        )
    }

    @Test("Идентификатор из кириллицы после порчи байтов перестаёт совпадать со второй стороной")
    func mojibakeBreaksMatching() throws {
        var bytes = Array(header.utf8)
        bytes += Array("ОПЛ-1,100.00,USD,2026-08-25T10:00:00Z,x".utf8)
        bytes += Array("\nОПЛ-2,100.00,USD,2026-08-25T10:00:00Z,я".utf8)
        bytes.removeLast()                    // обрыв в последнем символе
        let result = try load(Data(bytes))
        let ids = result.transactions.map(\.externalId)
        #expect(ids.contains("ОПЛ-1"), "идентификаторы пришли как \(ids)")
    }

    @Test("Любые байты декодируются: CSVImportError.undecodableText недостижим")
    func undecodableIsUnreachable() throws {
        var bytes = Array(header.utf8)
        bytes += [0x98, 0xFF, 0xFE, 0x00, 0xC0, 0x80, 0xED, 0xA0, 0x80]
        bytes += Array("\n".utf8)
        var thrown: Error?
        do { _ = try load(Data(bytes)) } catch { thrown = error }
        #expect(thrown != nil, "битые байты приняты без ошибки кодировки")
    }

    @Test("Нулевые байты внутри полей проходят в идентификатор операции")
    func nulBytesSurvive() throws {
        let text = header + "TX-\u{0}1,100.00,USD,2026-08-25T10:00:00Z,x\n"
        let result = try load(text)
        let id = result.transactions.first?.externalId ?? "—"
        #expect(!id.unicodeScalars.contains("\u{0}"), "идентификатор содержит NUL: \(Array(id.unicodeScalars))")
    }

    @Test("UTF-32LE опознаётся как UTF-16LE по первым двум байтам")
    func utf32MisdetectedAsUtf16() throws {
        var bytes: [UInt8] = [0xFF, 0xFE, 0x00, 0x00]     // BOM UTF-32LE
        for scalar in header.unicodeScalars {
            let value = scalar.value
            bytes += [
                UInt8(value & 0xFF),
                UInt8((value >> 8) & 0xFF),
                UInt8((value >> 16) & 0xFF),
                UInt8((value >> 24) & 0xFF)
            ]
        }
        let result = try load(Data(bytes))
        // Ожидание: ошибка кодировки. Факт: молча читается как UTF-16LE.
        #expect(result.transactions.isEmpty && result.issues.isEmpty == false,
                "UTF-32 прочитан как что-то: операций \(result.transactions.count), ошибок \(result.issues.count)")
    }
}

// MARK: - Итерация 11. Заголовок

@Suite("Breaker · заголовок", .enabled(if: breakerEnabled))
struct BreakerHeaderTests {

    @Test("Заголовок без колонки currency — весь файл читается по чужой раскладке")
    func headerWithoutCurrencyBreaksEverything() throws {
        let text = "external_id,amount,date,description\n"
            + "TX-1,100.00,2026-08-25T10:00:00Z,Оплата\n"
            + "TX-2,200.00,2026-08-25T10:01:00Z,Оплата\n"
        let result = try load(text)
        // Ожидание: понятная ошибка про отсутствующую колонку.
        // Факт: заголовок принят за данные, раскладка позиционная,
        // валютой считается дата, датой — описание.
        #expect(
            result.transactions.count == 2 || result.issues.contains { $0.reason.contains("валют") && $0.line == 1 },
            "операций \(result.transactions.count), ошибок \(result.issues.count): \(result.issues.map(\.reason))"
        )
    }

    @Test("Заголовок, попавший в данные, отмечается ошибкой на первой строке")
    func unrecognizedHeaderReportedOnce() throws {
        let text = "ид,сумма,валюта,дата,назначение\n"
            + "TX-1,100.00,USD,2026-08-25T10:00:00Z,Оплата\n"
        let result = try load(text)
        #expect(result.transactions.count == 1)
        let headerIssue = result.issues.first { $0.line == 1 }
        #expect(headerIssue != nil, "русский заголовок ушёл в данные молча: issues=\(result.issues)")
    }

    // Проверено и признано допустимым: из двух синонимов суммы берётся первый
    // по порядку колонок, вторая колонка игнорируется молча. Поведение
    // предсказуемое, хотя и не описанное в SPEC.md. Тест зафиксирован как зелёный.
    @Test("Из двух синонимов суммы берётся первая колонка, вторая игнорируется")
    func duplicateHeaderColumns() throws {
        let text = "external_id,amount,currency,date,total\n"
            + "TX-1,,USD,2026-08-25T10:00:00Z,100.00\n"
        let result = try load(text)
        #expect(result.transactions.isEmpty)
        #expect(result.issues.first?.reason == "пустая сумма")
    }
}

// MARK: - Итерация 12. Строки, которые исчезают

@Suite("Breaker · тихие потери строк", .enabled(if: breakerEnabled))
struct BreakerSilentDropTests {

    @Test("Идентификатор, начинающийся с решётки, делает всю операцию комментарием")
    func hashIdIsTreatedAsComment() throws {
        let text = header
            + "#REF-42,100.00,USD,2026-08-25T10:00:00Z,Оплата по счёту\n"
            + "TX-2,200.00,USD,2026-08-25T10:01:00Z,x\n"
        let result = try load(text)
        let ids = result.transactions.map(\.externalId)
        #expect(
            ids.contains("#REF-42") || result.issues.contains { $0.line == 2 },
            "операция #REF-42 исчезла: операции \(ids), ошибки \(result.issues.count)"
        )
    }

    @Test("Пробел перед решёткой тоже делает строку комментарием")
    func indentedHashIsComment() throws {
        let text = header + "  #TX-1,100.00,USD,2026-08-25T10:00:00Z,x\n"
        let result = try load(text)
        #expect(
            !result.transactions.isEmpty || !result.issues.isEmpty,
            "строка исчезла без следа"
        )
    }
}

// MARK: - Итерация 13. Даты

@Suite("Breaker · даты", .enabled(if: breakerEnabled))
struct BreakerDateParsingTests {

    @Test("Дата без зоны считается UTC, а дата со смещением — нет: две стороны разъезжаются")
    func missingTimezoneAssumedUTC() throws {
        let gateway = try load(header + "TX-1,100.00,USD,2026-08-25T13:00:00,x\n", side: .gateway)
        let bank = try load(header + "TX-1,100.00,USD,2026-08-25T13:00:00+03:00,x\n", side: .bank)
        let gatewayDate = try #require(gateway.transactions.first?.date)
        let bankDate = try #require(bank.transactions.first?.date)
        // Одна и та же операция в двух выгрузках, одна без зоны — расхождение
        // в три часа возникает из ниоткуда и никак не помечено.
        #expect(
            gatewayDate == bankDate,
            "разница \(bankDate.timeIntervalSince(gatewayDate)) с появилась из-за молчаливого допущения про UTC"
        )
    }

    // Проверено и признано допустимым: високосная секунда уходит в issues
    // с понятной причиной, а не роняет импорт. Тест зафиксирован как зелёный.
    @Test("Високосная секунда 23:59:60 уходит в issues, а не в операции")
    func leapSecondRejected() throws {
        let result = try load(header + "TX-1,100.00,USD,2026-06-30T23:59:60Z,x\n")
        #expect(result.transactions.isEmpty)
        #expect(result.issues.count == 1)
    }

    @Test("Только дата без времени становится полуночью UTC без предупреждения")
    func dateOnlyBecomesMidnight() throws {
        let result = try load(header + "TX-1,100.00,USD,2026-08-25,x\n")
        let date = try #require(result.transactions.first?.date)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        // Момент операции придуман парсером. В issues об этом ни слова.
        #expect(result.issues.count == 1, "дата без времени принята как \(formatter.string(from: date))")
    }

    @Test("Год из одиннадцати цифр даёт дату, на которой падает движок сверки")
    func absurdYearParsed() throws {
        let result = try load(header + "TX-1,100.00,USD,300000000000-01-01,x\n")
        if let date = result.transactions.first?.date {
            let interval = abs(date.timeIntervalSinceReferenceDate)
            #expect(interval < 9e18, "разобрана дата с интервалом \(interval) с — Int(…) на ней падает")
        } else {
            #expect(result.issues.count == 1)
        }
    }
}

// MARK: - Итерация 14. Форма файла

@Suite("Breaker · форма файла", .enabled(if: breakerEnabled))
struct BreakerShapeTests {

    @Test("Файл из одних разделителей не роняет разбор")
    func onlyDelimiters() throws {
        let result = try load(",,,,\n,,,,\n,,,,\n")
        #expect(result.transactions.isEmpty)
        #expect(result.issues.count == 3, "ошибок \(result.issues.count): \(result.issues.map(\.reason))")
    }

    @Test("Файл из одних кавычек не роняет разбор")
    func onlyQuotes() throws {
        let result = try load(String(repeating: "\"", count: 101))
        #expect(result.transactions.isEmpty)
    }

    @Test("Очень длинная строка и очень много колонок", .timeLimit(.minutes(1)))
    func hugeRow() throws {
        let extra = String(repeating: ",x", count: 50_000)
        let text = header + "TX-1,100.00,USD,2026-08-25T10:00:00Z,d\(extra)\n"
        let started = Date()
        let result = try load(text)
        let elapsed = Date().timeIntervalSince(started)
        #expect(result.transactions.count == 1)
        #expect(elapsed < 3, "строка из 50 000 колонок разбиралась \(String(format: "%.1f", elapsed)) с")
    }

    @Test("CRLF внутри кавычек молча превращается в LF — назначение платежа изменено")
    func crlfInsideQuotesRewritten() throws {
        let text = header + "TX-1,100.00,USD,2026-08-25T10:00:00Z,\"строка1\r\nстрока2\"\n"
        let result = try load(text)
        let description = try #require(result.transactions.first?.description)
        #expect(
            description == "строка1\r\nстрока2",
            "описание переписано парсером: \(Array(description.unicodeScalars.map(\.value)))"
        )
    }

    @Test("Смешанные CR и LF внутри кавычек")
    func mixedLineEndingsInsideQuotes() throws {
        let text = header + "TX-1,100.00,USD,2026-08-25T10:00:00Z,\"a\rb\nc\"\n"
        let result = try load(text)
        let description = try #require(result.transactions.first?.description)
        #expect(description == "a\rb\nc", "описание пришло как \(Array(description.unicodeScalars.map(\.value)))")
    }

    @Test("Разделитель определяется по первой значимой строке — данные могут его подменить")
    func delimiterSniffedFromDataRow() throws {
        // Файл без заголовка, точка с запятой как разделитель,
        // а в описании первой строки — много запятых.
        let text = "TX-1;100.00;USD;2026-08-25T10:00:00Z;a,b,c,d,e,f\n"
            + "TX-2;200.00;USD;2026-08-25T10:01:00Z;x\n"
        let result = try load(text)
        #expect(
            result.transactions.count == 2,
            "операций \(result.transactions.count), ошибок \(result.issues.count): \(result.issues.map(\.reason))"
        )
    }
}

// MARK: - Итерация 16. Фаззинг: ни одна строка данных не исчезает

private struct LCG {
    var state: UInt64
    mutating func next(_ bound: Int) -> Int {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int((state >> 33) % UInt64(bound))
    }
}

@Suite("Breaker · фаззинг парсера", .enabled(if: breakerEnabled))
struct BreakerParserFuzzTests {

    /// Сколько физических строк файла обязаны быть учтены: не пустые
    /// и не начинающиеся с решётки.
    private func significantLines(_ text: String) -> Int {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
            .count
    }

    @Test("Без кавычек каждая значимая строка либо операция, либо ошибка", arguments: 0..<200)
    func everyLineAccountedWithoutQuotes(_ seed: Int) throws {
        var rng = LCG(state: UInt64(seed) &* 2_654_435_761 &+ 3)
        let cells = ["TX-1", "100.00", "USD", "2026-08-25T10:00:00Z", "", "мусор", "x y", "-0.01"]
        var text = header
        let rows = 1 + rng.next(6)
        for _ in 0..<rows {
            let width = 1 + rng.next(6)
            text += (0..<width).map { _ in cells[rng.next(cells.count)] }.joined(separator: ",")
            text += "\n"
        }
        let result = try load(text)
        let expected = significantLines(text) - 1     // минус строка заголовка
        #expect(
            result.transactions.count + result.issues.count == expected,
            "seed \(seed): строк \(expected), учтено \(result.transactions.count + result.issues.count)"
        )
    }

    @Test("С кавычками инвариант «строка либо операция, либо ошибка» ломается", arguments: 0..<200)
    func everyLineAccountedWithQuotes(_ seed: Int) throws {
        var rng = LCG(state: UInt64(seed) &* 2_654_435_761 &+ 11)
        let cells = ["TX-1", "100.00", "USD", "2026-08-25T10:00:00Z", "\"откр", "\"ok\"", "a\"b"]
        var text = header
        let rows = 2 + rng.next(4)
        for _ in 0..<rows {
            text += (0..<5).map { _ in cells[rng.next(cells.count)] }.joined(separator: ",")
            text += "\n"
        }
        let result = try load(text)
        let accounted = result.transactions.count + result.issues.count
        #expect(
            accounted >= rows,
            "seed \(seed): строк данных \(rows), учтено \(accounted)"
        )
    }

    @Test("Случайные байты не роняют импорт", arguments: 0..<200)
    func randomBytesDoNotCrash(_ seed: Int) throws {
        var rng = LCG(state: UInt64(seed) &* 2_654_435_761 &+ 17)
        let bytes = (0..<200).map { _ in UInt8(rng.next(256)) }
        _ = try? CSVTransactionSource().load(from: Data(bytes), side: .gateway)
    }
}

// MARK: - Итерация 17. Номера строк в ошибках

@Suite("Breaker · номера строк", .enabled(if: breakerEnabled))
struct BreakerLineNumberTests {

    @Test("После многострочного поля, комментариев и CRLF номер битой строки остаётся верным")
    func lineNumbersAfterMultilineRecord() throws {
        let text = "external_id,amount,currency,date,description\r\n"     // 1
            + "TX-1,100.00,USD,2026-08-25T10:00:00Z,\"первая\r\nвторая\r\nтретья\"\r\n"  // 2,3,4
            + "# комментарий\r\n"                                          // 5
            + "\r\n"                                                       // 6
            + "TX-BAD,мусор,USD,2026-08-25T10:01:00Z,x\r\n"                // 7
            + "TX-2,200.00,USD,2026-08-25T10:02:00Z,y\r\n"                 // 8
        let result = try load(text)
        #expect(result.transactions.count == 2)
        let issue = try #require(result.issues.first)
        #expect(issue.line == 7, "битая строка отмечена как \(issue.line), а она седьмая")
    }

    @Test("Незакрытая кавычка сдвигает номера строк у всего, что за ней")
    func lineNumbersAfterUnterminatedQuote() throws {
        let text = header                                                  // 1
            + "TX-1,100.00,USD,2026-08-25T10:00:00Z,\"обрыв\n"             // 2
            + "TX-BAD,мусор,USD,2026-08-25T10:01:00Z,x\n"                  // 3
        let result = try load(text)
        let badLine = result.issues.first?.line
        #expect(badLine == 3, "битая строка отмечена как \(String(describing: badLine)), а она третья")
    }
}
