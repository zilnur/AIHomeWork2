import Foundation

/// Низкоуровневый разбор CSV: текст → записи.
///
/// Читатель ничего не знает про операции и деньги. Его задача — пережить
/// грязный файл и отдать поля вместе с номером строки, на которой запись
/// началась. Всё остальное решает `CSVTransactionSource`.
///
/// Что умеет:
/// - BOM в начале файла — снимается;
/// - CRLF и одиночный CR — приводятся к LF;
/// - разделитель `,` `;` таб или `|` — определяется по строке заголовка;
/// - кавычки: запятые и переводы строк внутри, удвоенная кавычка `""` как экран;
/// - пустые строки и строки-комментарии `#` — пропускаются молча;
/// - лишние пробелы вокруг незакавыченного значения — срезаются.
enum CSVReader {

    /// Разбирает текст файла на записи и заодно сообщает, какой разделитель нашёлся.
    static func parse(_ text: String) -> (delimiter: CSVDelimiter, records: [CSVRecord]) {
        let scalars = prepared(text)
        let delimiter = CSVDelimiter.sniff(in: significantLines(scalars, limit: 12))
        return (delimiter, records(scalars, delimiter: delimiter.scalar))
    }

    // MARK: - Подготовка

    /// Снимает BOM и приводит переводы строк к `\n` — но только вне кавычек.
    ///
    /// Работаем на уровне скаляров, а не символов, потому что в Swift пара
    /// CR+LF — это один `Character`, и посимвольный разбор на CRLF-файле
    /// начинает вести себя не так, как ожидаешь.
    ///
    /// Внутри кавычек переводы строк не трогаем: там лежит назначение
    /// платежа, то есть данные. Раньше `\r\n` внутри поля молча становился
    /// `\n`, и текст, пришедший от постороннего, менялся при разборе.
    /// Нашёл агент-ломатель.
    private static func prepared(_ text: String) -> [Unicode.Scalar] {
        var source = Array(text.unicodeScalars)
        if source.first == "\u{FEFF}" { source.removeFirst() }
        var result: [Unicode.Scalar] = []
        result.reserveCapacity(source.count)
        var index = 0
        var insideQuotes = false
        while index < source.count {
            let scalar = source[index]
            if scalar == "\"" {
                insideQuotes.toggle()
                result.append(scalar)
                index += 1
                continue
            }
            if scalar == "\r", !insideQuotes {
                result.append("\n")
                if index + 1 < source.count && source[index + 1] == "\n" { index += 1 }
            } else {
                result.append(scalar)
            }
            index += 1
        }
        return result
    }

    /// Первые непустые строки, не считая комментариев, — по ним ищется разделитель.
    private static func significantLines(_ scalars: [Unicode.Scalar], limit: Int) -> [String] {
        var lines: [String] = []
        var index = 0
        while index < scalars.count, lines.count < limit {
            let end = endOfLine(scalars, from: index)
            let line = string(scalars, index..<end)
            if isSignificant(line) { lines.append(line) }
            index = end < scalars.count ? end + 1 : end
        }
        return lines
    }

    private static func isSignificant(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && !trimmed.hasPrefix("#")
    }

    // MARK: - Разбор записей

    private static func records(
        _ scalars: [Unicode.Scalar],
        delimiter: Unicode.Scalar
    ) -> [CSVRecord] {
        var result: [CSVRecord] = []
        var index = 0
        var line = 1

        while index < scalars.count {
            // Граница записи: здесь и только здесь имеет смысл смотреть,
            // не пустая ли это строка и не комментарий ли. Внутри кавычек
            // решётка — обычный символ.
            let lineEnd = endOfLine(scalars, from: index)
            let rawLine = string(scalars, index..<lineEnd)
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            // Пустая строка — точно ничего. А вот решётка ещё ничего не значит:
            // решение принимается там, где видно, разбирается ли строка
            // как операция.
            guard !trimmed.isEmpty else {
                index = lineEnd < scalars.count ? lineEnd + 1 : lineEnd
                line += 1
                continue
            }
            let looksLikeComment = trimmed.hasPrefix("#")

            let startLine = line
            let rawStart = index
            var fields: [String] = []
            var buffer = String.UnicodeScalarView()
            var quoted = false
            var closed = false
            var insideQuotes = false

            scan: while index < scalars.count {
                let scalar = scalars[index]

                if insideQuotes {
                    if scalar == "\"" {
                        if index + 1 < scalars.count && scalars[index + 1] == "\"" {
                            buffer.append("\"")   // удвоенная кавычка — это кавычка
                            index += 2
                        } else {
                            insideQuotes = false
                            closed = true
                            index += 1
                        }
                    } else {
                        if scalar == "\n" { line += 1 }   // перевод строки внутри поля
                        buffer.append(scalar)
                        index += 1
                    }
                    continue
                }

                if scalar == "\"" {
                    // Кавычка открывает поле, только если до неё ничего
                    // содержательного не было. Кавычка посреди значения —
                    // это просто символ, а не повод считать строку битой.
                    if !closed && String(buffer).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        buffer = String.UnicodeScalarView()
                        quoted = true
                        insideQuotes = true
                    } else {
                        buffer.append(scalar)
                    }
                    index += 1
                } else if scalar == delimiter {
                    fields.append(value(buffer, quoted: quoted))
                    buffer = String.UnicodeScalarView()
                    quoted = false
                    closed = false
                    index += 1
                } else if scalar == "\n" {
                    break scan
                } else {
                    // Пробелы после закрывающей кавычки незначимы.
                    if !(closed && scalar.properties.isWhitespace) {
                        buffer.append(scalar)
                    }
                    index += 1
                }
            }

            if insideQuotes {
                // Кавычка открылась и не закрылась до конца файла. Всё, что
                // после неё, втянулось в буфер — включая следующие строки
                // с их операциями. Молча отдать такую запись значит потерять
                // деньги без следа, поэтому запись помечается битой, а разбор
                // продолжается со следующей физической строки: по SPEC §2
                // остальные строки обязаны разобраться.
                let firstLineEnd = endOfLine(scalars, from: rawStart)
                result.append(
                    CSVRecord(
                        line: startLine,
                        fields: [],
                        raw: string(scalars, rawStart..<firstLineEnd),
                        looksLikeComment: looksLikeComment,
                        isUnterminatedQuote: true
                    )
                )
                index = firstLineEnd < scalars.count ? firstLineEnd + 1 : firstLineEnd
                line = startLine + 1
                continue
            }

            fields.append(value(buffer, quoted: quoted))
            // `line` увеличивался на каждом переводе строки внутри кавычек,
            // поэтому разница со `startLine` и есть число захваченных строк.
            result.append(
                CSVRecord(
                    line: startLine,
                    fields: fields,
                    raw: string(scalars, rawStart..<index),
                    looksLikeComment: looksLikeComment,
                    lineSpan: line - startLine + 1
                )
            )
            if index < scalars.count { index += 1 }   // съедаем перевод строки
            line += 1
        }

        return result
    }

    /// Незакавыченное значение чистится от лишних пробелов, закавыченное — нет.
    private static func value(_ buffer: String.UnicodeScalarView, quoted: Bool) -> String {
        let text = String(buffer)
        return quoted ? text : text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Мелочи

    private static func endOfLine(_ scalars: [Unicode.Scalar], from index: Int) -> Int {
        var end = index
        while end < scalars.count && scalars[end] != "\n" { end += 1 }
        return end
    }

    private static func string(_ scalars: [Unicode.Scalar], _ range: Range<Int>) -> String {
        var view = String.UnicodeScalarView()
        view.reserveCapacity(range.count)
        for position in range { view.append(scalars[position]) }
        return String(view)
    }
}
