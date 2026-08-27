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
        } else {
            columns = .positional
        }

        let dates = CSVDateParser()
        var transactions: [Transaction] = []
        var issues: [ImportIssue] = []

        for record in records {
            switch Self.outcome(for: record, columns: columns, side: side, dates: dates) {
            case .parsed(let transaction):
                transactions.append(transaction)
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
                            severity: .warning
                        )
                    )
                }
            case .broken(let reason):
                // Строка с решёткой, которая не разобралась, — это настоящий
                // комментарий: пропускаем молча, как и раньше.
                guard !record.looksLikeComment else { continue }
                issues.append(ImportIssue(line: record.line, reason: reason, raw: record.raw))
            }
        }

        return ImportResult(transactions: transactions, issues: issues)
    }

    // MARK: - Одна строка

    private enum RowOutcome {
        case parsed(Transaction)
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
        guard let date = dates.date(from: rawDate) else {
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
                date: date,
                description: description,
                side: side
            )
        )
    }

    // MARK: - Мелочи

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
        return String(data: data, encoding: .windowsCP1251)
    }
}
