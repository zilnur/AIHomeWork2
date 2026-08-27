import Foundation

/// Раскладка колонок: в каком столбце какое поле операции.
///
/// Порядок колонок в выгрузках не гарантирован, поэтому раскладка строится
/// по заголовку. Если заголовок не узнан, используется порядок из `SPEC.md`:
/// `external_id, amount, currency, date, description`.
struct CSVColumns: Hashable, Sendable {
    let externalId: Int
    let amount: Int
    let currency: Int
    let date: Int
    let description: Int?

    /// Порядок колонок по умолчанию — как в спецификации.
    static let positional = CSVColumns(
        externalId: 0, amount: 1, currency: 2, date: 3, description: 4
    )

    /// Сколько колонок должно быть в записи, чтобы её вообще можно было понять.
    var requiredCount: Int {
        max(externalId, amount, currency, date) + 1
    }

    /// Каких обязательных колонок не хватает, если строка похожа на заголовок.
    ///
    /// Раньше неполный заголовок просто не опознавался, файл читался
    /// по позиционной раскладке, и валютой становилась дата — человек
    /// получал ворох бессмысленных ошибок вместо одной внятной.
    /// Нашёл агент-ломатель.
    static func missingColumns(inHeader header: [String]) -> [String]? {
        var found: Set<Field> = []
        for cell in header {
            if let field = Field(headerCell: cell) { found.insert(field) }
        }
        // Меньше двух опознанных колонок — это не заголовок, а данные.
        guard found.count >= 2 else { return nil }
        let required: [(Field, String)] = [
            (.externalId, "external_id"), (.amount, "amount"),
            (.currency, "currency"), (.date, "date")
        ]
        let missing = required.filter { !found.contains($0.0) }.map(\.1)
        return missing.isEmpty ? nil : missing
    }

    /// Пытается прочитать раскладку из строки заголовка.
    ///
    /// Возвращает `nil`, если строка на заголовок не похожа — тогда вызывающий
    /// считает её обычной записью и работает по порядку из спецификации.
    init?(header: [String]) {
        var found: [Field: Int] = [:]
        for (index, cell) in header.enumerated() {
            guard let field = Field(headerCell: cell) else { continue }
            if found[field] == nil { found[field] = index }
        }
        guard let externalId = found[.externalId],
              let amount = found[.amount],
              let currency = found[.currency],
              let date = found[.date]
        else { return nil }
        self.externalId = externalId
        self.amount = amount
        self.currency = currency
        self.date = date
        self.description = found[.description]
    }

    private init(externalId: Int, amount: Int, currency: Int, date: Int, description: Int?) {
        self.externalId = externalId
        self.amount = amount
        self.currency = currency
        self.date = date
        self.description = description
    }

    /// Поле операции и синонимы, под которыми оно встречается в заголовках.
    private enum Field: CaseIterable {
        case externalId, amount, currency, date, description

        var aliases: Set<String> {
            switch self {
            case .externalId:
                ["externalid", "id", "txid", "transactionid", "operationid", "reference", "ref"]
            case .amount:
                ["amount", "sum", "value", "total"]
            case .currency:
                ["currency", "ccy", "currencycode"]
            case .date:
                ["date", "datetime", "timestamp", "time", "operationdate", "createdat"]
            case .description:
                ["description", "purpose", "comment", "details", "narrative", "note", "memo"]
            }
        }

        /// Заголовки приходят с разным регистром, пробелами и разделителями:
        /// `External ID`, `external_id`, `external-id` — это одно и то же.
        init?(headerCell: String) {
            let significant = headerCell.lowercased().unicodeScalars.filter {
                CharacterSet.alphanumerics.contains($0)
            }
            let key = String(String.UnicodeScalarView(significant))
            guard !key.isEmpty else { return nil }
            guard let match = Self.allCases.first(where: { $0.aliases.contains(key) }) else {
                return nil
            }
            self = match
        }
    }
}
