import Foundation

/// Одна строка сравнения в карточке расхождения: поле и обе стороны рядом.
public struct ComparisonRow: Identifiable, Hashable, Sendable {
    public var id: String { field }
    /// Название поля: «Сумма», «Дата», «Назначение».
    public let field: String
    public let gateway: String
    public let bank: String
    /// Обе стороны заполнены и значения не совпали — это и есть «что различается».
    public let differs: Bool

    public init(field: String, gateway: String, bank: String, differs: Bool) {
        self.field = field
        self.gateway = gateway
        self.bank = bank
        self.differs = differs
    }
}
