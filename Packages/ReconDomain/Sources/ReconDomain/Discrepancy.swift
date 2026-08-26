import Foundation

/// Класс расхождения. Полный список — в `SPEC.md`, раздел «Правила сверки».
public enum DiscrepancyKind: String, Hashable, Sendable, CaseIterable, Codable {
    /// Операция есть у шлюза, у банка нет.
    case missingInBank
    /// Операция есть у банка, у шлюза нет.
    case missingInGateway
    /// Пара найдена, но суммы или валюты различаются.
    case amountMismatch
    /// Один `externalId` встречается больше одного раза на одной стороне.
    case duplicate
    /// Пара сопоставлена — любым из двух шагов, — но даты различаются.
    case timeShift

    public var title: String {
        switch self {
        case .missingInBank: "Нет в банке"
        case .missingInGateway: "Нет у шлюза"
        case .amountMismatch: "Разошлись суммы"
        case .duplicate: "Дубль"
        case .timeShift: "Сдвиг по времени"
        }
    }
}

/// Одно найденное расхождение.
///
/// Хотя бы одна из сторон (`gateway`, `bank`) всегда заполнена.
public struct Discrepancy: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let kind: DiscrepancyKind
    public let gateway: Transaction?
    public let bank: Transaction?
    /// Пояснение для карточки: что именно разошлось.
    public let note: String?

    public init(
        id: UUID = UUID(),
        kind: DiscrepancyKind,
        gateway: Transaction? = nil,
        bank: Transaction? = nil,
        note: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.gateway = gateway
        self.bank = bank
        self.note = note
    }

    /// Идентификатор операции — с той стороны, которая заполнена.
    public var externalId: String {
        gateway?.externalId ?? bank?.externalId ?? "—"
    }

    /// Любая из заполненных сторон — для показа суммы и даты в строке списка.
    public var anyTransaction: Transaction? {
        gateway ?? bank
    }
}

/// Сводка по результату сверки.
public struct ReconciliationSummary: Hashable, Sendable {
    /// Сколько операций пришло со стороны шлюза.
    public let gatewayCount: Int
    /// Сколько операций пришло со стороны банка.
    public let bankCount: Int
    /// Сколько пар сопоставлено.
    public let matchedCount: Int
    /// Количество расхождений по каждому классу.
    public let countsByKind: [DiscrepancyKind: Int]
    /// Денежная дельта «шлюз минус банк», отдельно по каждой валюте.
    ///
    /// Разные валюты не смешиваются — поэтому словарь, а не одно число.
    public let deltaByCurrency: [String: Decimal]

    public init(
        gatewayCount: Int,
        bankCount: Int,
        matchedCount: Int,
        countsByKind: [DiscrepancyKind: Int],
        deltaByCurrency: [String: Decimal]
    ) {
        self.gatewayCount = gatewayCount
        self.bankCount = bankCount
        self.matchedCount = matchedCount
        self.countsByKind = countsByKind
        self.deltaByCurrency = deltaByCurrency
    }

    /// Всего расхождений.
    public var totalDiscrepancies: Int {
        countsByKind.values.reduce(0, +)
    }
}

/// Результат сверки целиком.
public struct ReconciliationResult: Hashable, Sendable {
    public let summary: ReconciliationSummary
    public let discrepancies: [Discrepancy]

    public init(summary: ReconciliationSummary, discrepancies: [Discrepancy]) {
        self.summary = summary
        self.discrepancies = discrepancies
    }
}
