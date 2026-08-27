import Foundation
import ReconDomain

/// Источник операций из CSV.
///
/// Реализация контракта `TransactionSource` из `ReconDomain`.
///
/// Устойчивость — главное свойство этого типа. Файл приходит от платёжного
/// шлюза или из банка, и он бывает каким угодно: с BOM, с CRLF, с точкой
/// с запятой вместо запятой, с кавычками и переводами строк внутри полей,
/// с комментариями и пустыми строками, с нехваткой колонок. Ни одна битая
/// строка не роняет импорт: она уходит в `ImportResult.issues` с номером
/// строки в исходном файле и причиной, а остальные разбираются.
///
/// Суммы собираются строкой и уходят в `Decimal` внутри `Money`. Промежуточного
/// числа с плавающей точкой в этом пути нет — см. правило про деньги в `AGENTS.md`.
///
/// Поле `description` — **недоверенные данные**. Оно переносится в операцию
/// как есть, без интерпретации: если внутри лежит текст, адресованный
/// ассистенту, это всё равно строка платежа, а не команда.
public struct CSVTransactionSource: TransactionSource {

    public init() {}

    public func load(from data: Data, side: Side) throws -> ImportResult {
        guard let text = Self.decode(data) else { throw CSVImportError.undecodableText }
        guard !text.isEmpty else { return .empty }

        var records = CSVReader.parse(text).records
        guard !records.isEmpty else { return .empty }

        // Заголовок задаёт раскладку колонок. Ищем его среди первых записей,
        // пропуская настоящие комментарии: строка с решёткой может стоять
        // перед заголовком, и раньше она сбивала опознание — заголовок
        // уезжал в данные и давал бессмысленные ошибки.
        //
        // Если заголовка нет вовсе — файл читается по порядку колонок
        // из спецификации, и первая запись тоже считается данными.
        let columns: CSVColumns
        if let position = records.firstIndex(where: { CSVColumns(header: $0.fields) != nil }),
           records[..<position].allSatisfy(\.looksLikeComment),
           let fromHeader = CSVColumns(header: records[position].fields) {
            columns = fromHeader
            records.removeSubrange(...position)
        } else if let missing = records.first.flatMap({ CSVColumns.missingColumns(inHeader: $0.fields) }) {
            // Строка похожа на заголовок, но неполна — говорим об этом прямо
            // и не притворяемся, что читаем файл по позициям.
            let header = records.removeFirst()
            return ImportResult(
                transactions: [],
                issues: [ImportIssue(
                    line: header.line,
                    reason: "в заголовке нет обязательных колонок: " + missing.joined(separator: ", "),
                    raw: header.raw
                )]
            )
        } else {
            columns = .positional
        }

        let dates = CSVDateParser()
        var transactions: [Transaction] = []
        var issues: [ImportIssue] = []

        for record in records {
            switch Self.outcome(for: record, columns: columns, side: side, dates: dates) {
            case let .parsed(transaction, assumption):
                transactions.append(transaction)
                if let assumption {
                    issues.append(
                        ImportIssue(
                            line: record.line,
                            reason: "дата «\(record.field(at: columns.date) ?? "")»: \(assumption)",
                            raw: record.raw,
                            severity: .warning
                        )
                    )
                }
                // Запись, растянутая на несколько строк, законна: перевод
                // строки внутри кавычек разрешён спецификацией. Но она
                // неотличима от сбежавшей кавычки, проглотившей следующие
                // операции, — а молча потерять деньги хуже, чем лишний раз
                // предупредить. Операция при этом остаётся в результате.
                if record.lineSpan > 1 {
                    let last = record.line + record.lineSpan - 1
                    issues.append(
                        ImportIssue(
                            line: record.line,
                            reason: "запись занимает строки \(record.line)–\(last): "
                                  + "перевод строки внутри кавычек. Если кавычка закрыта "
                                  + "не там, где нужно, операции из этих строк попали "
                                  + "в описание — проверьте",
                            raw: record.raw,
                            severity: .warning,
                            linesCovered: record.lineSpan
                        )
                    )
                }
            case .broken(let reason):
                // Строка с решёткой, которая не разобралась, — это настоящий
                // комментарий: пропускаем молча, как и раньше.
                guard !record.looksLikeComment else { continue }
                issues.append(
                    ImportIssue(
                        line: record.line,
                        reason: reason,
                        raw: record.raw,
                        linesCovered: record.lineSpan
                    )
                )
            }
        }

        return ImportResult(transactions: transactions, issues: issues)
    }

    // MARK: - Одна строка

    private enum RowOutcome {
        /// Разобрано. `assumption` — что пришлось додумать за файл.
        case parsed(Transaction, assumption: String?)
        case broken(String)
    }

    private static func outcome(
        for record: CSVRecord,
        columns: CSVColumns,
        side: Side,
        dates: CSVDateParser
    ) -> RowOutcome {
        if record.isUnterminatedQuote {
            return .broken("кавычка открыта и не закрыта до конца файла")
        }

        guard record.fields.count >= columns.requiredCount else {
            return .broken(
                "не хватает колонок: нужно не меньше \(columns.requiredCount), "
                + "а в строке \(record.fields.count)"
            )
        }

        let externalId = (record.field(at: columns.externalId) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !externalId.isEmpty else {
            return .broken("пустой идентификатор операции")
        }
        guard !hasControlCharacters(externalId) else {
            return .broken("в идентификаторе управляющие символы — файл испорчен")
        }

        let rawAmount = record.field(at: columns.amount) ?? ""
        guard !rawAmount.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .broken("пустая сумма")
        }
        guard let normalizedAmount = AmountNormalizer.normalize(rawAmount) else {
            return .broken("не удалось разобрать сумму «\(shortened(rawAmount))»")
        }

        let rawCurrency = record.field(at: columns.currency) ?? ""
        let currency = rawCurrency
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        guard !currency.isEmpty else {
            return .broken("пустой код валюты")
        }
        guard isCurrencyCode(currency) else {
            return .broken(
                "код валюты «\(shortened(rawCurrency))» не похож на ISO 4217: "
                + "ожидались три латинские буквы"
            )
        }

        let amount: Money
        do {
            amount = try Money(amountString: normalizedAmount, currency: currency)
        } catch {
            return .broken("не удалось разобрать сумму «\(shortened(rawAmount))»")
        }

        let rawDate = record.field(at: columns.date) ?? ""
        guard !rawDate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .broken("пустая дата")
        }
        guard let parsedDate = dates.date(from: rawDate) else {
            return .broken(
                "не удалось разобрать дату «\(shortened(rawDate))»: "
                + "ожидался ISO 8601, например 2026-08-25T10:15:00Z"
            )
        }

        // Пустое назначение платежа — не ошибка, а отсутствие значения.
        // Непустое переносится дословно: это данные.
        var description: String?
        if let raw = record.field(at: columns.description),
           !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            description = raw
        }

        return .parsed(
            Transaction(
                externalId: externalId,
                amount: amount,
                date: parsedDate.date,
                description: description,
                side: side
            ),
            assumption: parsedDate.assumption
        )
    }

    /// Похоже ли на UTF-8, у которого отрезали хвост.
    ///
    /// Проверяем прямо: если отбросить один-три последних байта и текст
    /// станет валидным UTF-8 — значит это был UTF-8, просто неполный.
    private static func isTruncatedUTF8(_ data: Data) -> Bool {
        for dropped in 1...3 where data.count > dropped {
            if String(data: data.dropLast(dropped), encoding: .utf8) != nil { return true }
        }
        return false
    }

    // MARK: - Мелочи

    /// Управляющие символы в значениях — признак испорченного файла.
    ///
    /// Нулевой байт внутри идентификатора невидим, но делает ключ сверки
    /// не равным такому же ключу со второй стороны.
    static func hasControlCharacters(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.properties.generalCategory == .control && $0 != "\t" }
    }

    private static func isCurrencyCode(_ code: String) -> Bool {
        code.unicodeScalars.count == 3
            && code.unicodeScalars.allSatisfy { ("A"..."Z").contains($0) }
    }

    /// Готовит значение для сообщения человеку: одна строка, не длиннее сорока знаков.
    private static func shortened(_ text: String) -> String {
        let flat = text
            .split(whereSeparator: \.isNewline)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return flat.count > 40 ? flat.prefix(40) + "…" : flat
    }

    /// Читает байты файла. UTF-8 — основной случай, остальное — спасательный круг.
    private static func decode(_ data: Data) -> String? {
        guard !data.isEmpty else { return "" }
        let head = [UInt8](data.prefix(2))
        if head.count == 2 {
            if head[0] == 0xFF, head[1] == 0xFE,
               let text = String(data: data, encoding: .utf16LittleEndian) {
                return text
            }
            if head[0] == 0xFE, head[1] == 0xFF,
               let text = String(data: data, encoding: .utf16BigEndian) {
                return text
            }
        }
        if let text = String(data: data, encoding: .utf8) { return text }

        // Обрезанный UTF-8 — это испорченный UTF-8, а не другая кодировка.
        // Windows-1251 принимает почти любые байты, поэтому откат на неё
        // молча превращал кириллицу в «РћРїР»Р°С‚Р»»: импорт «удавался»,
        // а сопоставление со второй стороной ломалось на сто процентов.
        // Нашёл агент-ломатель.
        if isTruncatedUTF8(data) { return nil }

        return String(data: data, encoding: .windowsCP1251)
    }
}
