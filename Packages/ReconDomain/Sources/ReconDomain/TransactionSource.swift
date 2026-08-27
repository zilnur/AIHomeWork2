import Foundation

/// Насколько серьёзна находка при разборе.
public enum ImportSeverity: String, Hashable, Sendable, CaseIterable, Codable {
    /// Строку разобрать не удалось — операции из неё нет в результате.
    case failure
    /// Строка разобрана, но с ней что-то не так и человеку стоит взглянуть.
    ///
    /// Нужно затем, что в CSV есть неустранимая неоднозначность: запись,
    /// растянутая на несколько строк переводом строки внутри кавычек,
    /// синтаксически неотличима от «сбежавшей» кавычки, проглотившей
    /// следующие операции. Отличить их нельзя, промолчать — значит потерять
    /// деньги без следа, поэтому мы предупреждаем.
    case warning

    public var title: String {
        switch self {
        case .failure: "Не разобрано"
        case .warning: "Проверьте"
        }
    }
}

/// Находка при разборе одной строки.
///
/// Битая строка не роняет импорт: она попадает сюда, остальные разбираются.
/// Сюда же попадают предупреждения — см. `ImportSeverity.warning`.
public struct ImportIssue: Hashable, Sendable {
    /// Номер строки в исходном файле, считая с единицы.
    public let line: Int
    /// Причина, понятная человеку.
    public let reason: String
    /// Исходная строка как есть — чтобы было видно, на чём споткнулись.
    public let raw: String
    /// Отказ или предупреждение.
    public let severity: ImportSeverity
    /// Сколько физических строк исходного файла охватывает находка.
    ///
    /// Обычно 1. Больше — когда запись растянута переводом строки внутри
    /// кавычек. Число нужно, чтобы можно было проверить главное: ни одна
    /// строка файла не исчезла молча.
    public let linesCovered: Int

    public init(
        line: Int,
        reason: String,
        raw: String,
        severity: ImportSeverity = .failure,
        linesCovered: Int = 1
    ) {
        self.line = line
        self.reason = reason
        self.raw = raw
        self.severity = severity
        self.linesCovered = linesCovered
    }
}

/// Результат разбора одного файла.
public struct ImportResult: Hashable, Sendable {
    public let transactions: [Transaction]
    public let issues: [ImportIssue]

    public init(transactions: [Transaction], issues: [ImportIssue] = []) {
        self.transactions = transactions
        self.issues = issues
    }

    public static let empty = ImportResult(transactions: [], issues: [])

    /// Строки, которые разобрать не удалось.
    public var failures: [ImportIssue] { issues.filter { $0.severity == .failure } }
    /// Строки, разобранные с сомнением.
    public var warnings: [ImportIssue] { issues.filter { $0.severity == .warning } }
}

/// Источник операций.
///
/// **Контракт.** Реализуется в `ReconImport`, используется в `ReconComposition`.
/// Менять сигнатуру нельзя без согласования.
public protocol TransactionSource: Sendable {
    /// Разбирает содержимое файла в операции указанной стороны.
    ///
    /// Реализация обязана быть устойчивой: BOM, `;` вместо `,`, кавычки,
    /// CRLF, пустые поля и битые строки не должны приводить к падению.
    /// Всё, что разобрать не удалось, возвращается в `issues`.
    func load(from data: Data, side: Side) throws -> ImportResult
}
