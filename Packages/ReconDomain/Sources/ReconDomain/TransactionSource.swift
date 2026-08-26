import Foundation

/// Строка, которую не удалось разобрать.
///
/// Битая строка не роняет импорт: она попадает сюда, остальные разбираются.
public struct ImportIssue: Hashable, Sendable {
    /// Номер строки в исходном файле, считая с единицы.
    public let line: Int
    /// Причина, понятная человеку.
    public let reason: String
    /// Исходная строка как есть — чтобы было видно, на чём споткнулись.
    public let raw: String

    public init(line: Int, reason: String, raw: String) {
        self.line = line
        self.reason = reason
        self.raw = raw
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
