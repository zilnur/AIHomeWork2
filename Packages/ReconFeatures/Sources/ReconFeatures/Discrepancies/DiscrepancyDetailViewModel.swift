import Foundation
import ReconDomain

/// Вью-модель карточки расхождения: обе стороны рядом и явное указание,
/// что именно разошлось.
public struct DiscrepancyDetailViewModel: Sendable {
    public let discrepancy: Discrepancy
    private let amounts: AmountFormatter
    private let moments: MomentFormatter

    /// Прочерк вместо пустоты: в таблице сравнения пустая ячейка читается
    /// как «ноль», а это не ноль, это «данных нет».
    static let placeholder = "—"

    public init(
        discrepancy: Discrepancy,
        amounts: AmountFormatter = AmountFormatter(),
        moments: MomentFormatter = MomentFormatter()
    ) {
        self.discrepancy = discrepancy
        self.amounts = amounts
        self.moments = moments
    }

    public var title: String { discrepancy.kind.title }
    public var externalId: String { discrepancy.externalId }
    public var note: String? { discrepancy.note }

    /// Сторона, которой нет вовсе. Для `missingInBank` / `missingInGateway`.
    public var missingSide: Side? {
        if discrepancy.gateway == nil { return .gateway }
        if discrepancy.bank == nil { return .bank }
        return nil
    }

    /// Подпись для случая, когда одной стороны нет целиком.
    public var missingSideText: String? {
        switch missingSide {
        case .gateway: "Операции нет в выгрузке шлюза."
        case .bank: "Операции нет в банковской выписке."
        case nil: nil
        }
    }

    public var rows: [ComparisonRow] {
        [
            row(
                field: "Идентификатор",
                gateway: discrepancy.gateway?.externalId,
                bank: discrepancy.bank?.externalId
            ),
            row(
                field: "Сумма",
                gateway: discrepancy.gateway.map { amounts.string(for: $0.amount) },
                bank: discrepancy.bank.map { amounts.string(for: $0.amount) }
            ),
            row(
                field: "Дата",
                gateway: discrepancy.gateway.map { moments.detailedString(for: $0.date) },
                bank: discrepancy.bank.map { moments.detailedString(for: $0.date) }
            ),
            row(
                field: "Назначение",
                gateway: discrepancy.gateway?.description,
                bank: discrepancy.bank?.description
            )
        ]
    }

    /// Разница сумм «шлюз минус банк».
    ///
    /// Считается только через `Money.subtracting`, то есть в одной валюте.
    /// Если валюты разные — числа не будет: складывать и вычитать разные
    /// валюты нельзя, и молчаливого нуля здесь не появится.
    public var amountDifferenceText: String? {
        guard let gateway = discrepancy.gateway, let bank = discrepancy.bank else { return nil }
        do {
            let delta = try gateway.amount.subtracting(bank.amount)
            return amounts.signedString(for: delta)
        } catch {
            return nil
        }
    }

    /// Пояснение, когда разницу посчитать нельзя.
    public var amountDifferenceNote: String? {
        guard let gateway = discrepancy.gateway, let bank = discrepancy.bank else { return nil }
        guard gateway.amount.currency != bank.amount.currency else { return nil }
        return "Валюты различаются: \(gateway.amount.currency) и \(bank.amount.currency). "
            + "Разницу в одно число свести нельзя."
    }

    /// Расхождение по времени, если обе стороны есть.
    public var timeDifferenceText: String? {
        guard let gateway = discrepancy.gateway, let bank = discrepancy.bank else { return nil }
        let seconds = Int(bank.date.timeIntervalSince(gateway.date).rounded())
        guard seconds != 0 else { return nil }
        let sign = seconds > 0 ? "позже" : "раньше"
        let magnitude = abs(seconds)
        return "Банк \(sign) на \(Self.duration(seconds: magnitude))."
    }

    /// Назначение платежа — недоверенное поле.
    ///
    /// Показывается как данные и ничем не интерпретируется: ни ссылок,
    /// ни разметки, ни исполнения. См. `AGENTS.md`, «Недоверенные данные».
    public var untrustedFieldNotice: String {
        "Поле «Назначение» приходит из файла и показано как есть."
    }

    // MARK: Внутреннее

    private func row(field: String, gateway: String?, bank: String?) -> ComparisonRow {
        let left = gateway ?? Self.placeholder
        let right = bank ?? Self.placeholder
        let bothPresent = gateway != nil && bank != nil
        return ComparisonRow(
            field: field,
            gateway: left,
            bank: right,
            differs: bothPresent && left != right
        )
    }

    static func duration(seconds: Int) -> String {
        if seconds < 60 { return "\(seconds) с" }
        let minutes = seconds / 60
        let rest = seconds % 60
        if minutes < 60 {
            return rest == 0 ? "\(minutes) мин" : "\(minutes) мин \(rest) с"
        }
        let hours = minutes / 60
        let restMinutes = minutes % 60
        return restMinutes == 0 ? "\(hours) ч" : "\(hours) ч \(restMinutes) мин"
    }
}
