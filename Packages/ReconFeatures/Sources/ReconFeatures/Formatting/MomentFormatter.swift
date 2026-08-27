import Foundation

/// Показ момента операции.
///
/// Формат задан явной строкой, а не стилем локали: сверка — это сравнение
/// двух выписок глазами, и здесь предсказуемость важнее красоты.
/// Часовой пояс вынесен в параметр, иначе тесты зависели бы от машины.
public struct MomentFormatter: Sendable {
    /// Наружу — потому что от него зависит и имя файла отчёта.
    public let timeZone: TimeZone

    public init(timeZone: TimeZone = .current) {
        self.timeZone = timeZone
    }

    /// «25.08.2026 10:15».
    public func string(for date: Date) -> String {
        formatted(date, pattern: "dd.MM.yyyy HH:mm")
    }

    /// «25.08.2026 10:15:00» — для карточки, где важны секунды.
    public func detailedString(for date: Date) -> String {
        formatted(date, pattern: "dd.MM.yyyy HH:mm:ss")
    }

    private func formatted(_ date: Date, pattern: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.timeZone = timeZone
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}
