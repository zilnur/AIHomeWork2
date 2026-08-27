import Foundation
import ReconDomain

/// Окно допуска по времени, выбираемое на экране импорта.
///
/// Домен принимает любой неотрицательный `TimeInterval`, но человеку
/// не нужен ползунок на 300 значений: у сверки есть несколько осмысленных
/// режимов, и все они здесь. Пять минут — значение из `SPEC.md` §3,
/// оно же по умолчанию.
///
/// Ноль — не вырожденный случай, а отдельный режим: «сводить только те
/// операции, у которых момент совпал секунда в секунду». Им пользуются,
/// когда фолбэк подозревают в лишних сопоставлениях.
public enum ToleranceOption: TimeInterval, CaseIterable, Identifiable, Sendable {
    case exact = 0
    case oneMinute = 60
    case fiveMinutes = 300
    case fifteenMinutes = 900
    case thirtyMinutes = 1800

    public var id: TimeInterval { rawValue }

    /// Значение из спецификации.
    public static let `default` = ToleranceOption.fiveMinutes

    public var title: String {
        switch self {
        case .exact: "Точное совпадение"
        case .oneMinute: "1 минута"
        case .fiveMinutes: "5 минут"
        case .fifteenMinutes: "15 минут"
        case .thirtyMinutes: "30 минут"
        }
    }

    /// Короткая подпись для сводки и отчёта: «5 мин», «точное совпадение».
    public var shortTitle: String {
        switch self {
        case .exact: "точное совпадение"
        case .oneMinute: "1 мин"
        case .fiveMinutes: "5 мин"
        case .fifteenMinutes: "15 мин"
        case .thirtyMinutes: "30 мин"
        }
    }

    /// Подпись для произвольного окна — на случай, если значение пришло
    /// не из этого набора (`ReconciliationOptions` принимает любой
    /// неотрицательный интервал, например из настроек сборки).
    ///
    /// Своего варианта в наборе может не найтись, и врать про «5 мин»
    /// в этом случае нельзя: показываем то, что есть на самом деле.
    ///
    /// Значение, которое движок отвергнет (отрицательное, `inf`, `nan`),
    /// называется прямо. Раньше здесь получались «-60.0 с» и «nan с»:
    /// подпись строится раньше, чем движок проверяет вход. Нашёл ревьюер.
    public static func shortTitle(for interval: TimeInterval) -> String {
        if let option = ToleranceOption(rawValue: interval) { return option.shortTitle }
        guard interval.isFinite, interval >= 0,
              let seconds = Int(exactly: interval.rounded()), seconds > 0
        else { return "значение не годится" }
        if seconds % 60 == 0 { return "\(seconds / 60) мин" }
        return "\(seconds) с"
    }

    /// Полная подпись для пункта меню.
    public static func title(for interval: TimeInterval) -> String {
        ToleranceOption(rawValue: interval)?.title ?? shortTitle(for: interval)
    }

    /// Значения для выбора на экране, включая текущее.
    ///
    /// Если окно задано мимо набора, оно всё равно должно быть в списке
    /// и быть выбранным. Иначе экран импорта показывал бы значение
    /// по умолчанию, а сводка и отчёт — настоящее: два места расходятся
    /// ровно в том, ради чего выбор окна и вводился. Нашёл ревьюер.
    ///
    /// Значение, которое движок всё равно отвергнет, в список не попадает:
    /// предлагать заведомо нерабочий пункт хуже, чем не предлагать.
    public static func choices(including current: TimeInterval) -> [TimeInterval] {
        let base = allCases.map(\.rawValue)
        guard current.isFinite, current >= 0, !base.contains(current) else { return base }
        return (base + [current]).sorted()
    }
}
