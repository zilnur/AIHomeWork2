import Foundation
import ReconDomain

/// Строка списка расхождений: класс, идентификатор, сумма, дата.
public struct DiscrepancyRow: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let kind: DiscrepancyKind
    public let externalId: String
    /// Сумма с кодом валюты. `nil` — если ни одна сторона не заполнена
    /// (по контракту так быть не должно, но молча падать здесь незачем).
    public let amountText: String?
    public let dateText: String?

    public init(
        id: UUID,
        kind: DiscrepancyKind,
        externalId: String,
        amountText: String?,
        dateText: String?
    ) {
        self.id = id
        self.kind = kind
        self.externalId = externalId
        self.amountText = amountText
        self.dateText = dateText
    }
}
