import Foundation
import ReconDomain

/// Перевод ошибки в текст для человека.
///
/// `localizedDescription` у обычного Swift-перечисления даёт бессмысленное
/// «The operation couldn't be completed», поэтому известные ошибки домена
/// расписаны здесь руками. Расширение живёт в `ReconFeatures` — контракты
/// в `ReconDomain` не трогаем.
public enum FailureText {
    public static func describe(_ error: Error) -> String {
        if let money = error as? MoneyError {
            return describe(money)
        }
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain {
            return nsError.localizedDescription
        }
        return String(describing: error)
    }

    public static func describe(_ error: MoneyError) -> String {
        switch error {
        case let .currencyMismatch(left, right):
            "Разные валюты: \(left) и \(right). Такие суммы не складываются."
        case let .invalidAmount(raw):
            "Не удалось разобрать сумму «\(raw)»."
        case let .invalidCurrency(raw):
            "«\(raw)» не похоже на код валюты: нужны три латинские буквы, как USD."
        case .overflow:
            "Сумма слишком велика — результат не помещается в точное число."
        }
    }
}
