import Foundation

/// Разбор даты операции.
///
/// Основной формат по `SPEC.md` — ISO 8601 (`2026-08-25T10:15:00Z`).
/// Дополнительно принимаются варианты, которые реально встречаются
/// в выгрузках: без зоны, с пробелом вместо `T`, только дата,
/// а также русское `25.08.2026`. Всё, что не совпало целиком, — не дата.
///
/// Форматтеры — не `Sendable`, поэтому этот тип живёт только внутри одного
/// вызова `load` и никогда не хранится в самом источнике операций.
struct CSVDateParser {
    private let isoFormatters: [ISO8601DateFormatter]
    private let fallbackFormatters: [DateFormatter]

    init() {
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        isoFormatters = [plain, fractional]

        let patterns = [
            "yyyy-MM-dd'T'HH:mm:ss",
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd'T'HH:mm",
            "yyyy-MM-dd HH:mm",
            "yyyy-MM-dd",
            "dd.MM.yyyy HH:mm:ss",
            "dd.MM.yyyy HH:mm",
            "dd.MM.yyyy"
        ]
        fallbackFormatters = patterns.map { pattern in
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.dateFormat = pattern
            formatter.isLenient = false
            return formatter
        }
    }

    /// Момент операции и допущение, если его пришлось принять.
    struct Parsed {
        let date: Date
        /// Что было додумано за файл. `nil` — момент задан однозначно.
        ///
        /// Молчать здесь нельзя: выгрузка в местном времени и выписка
        /// со смещением разъезжались на величину смещения, и это выводило
        /// каждую пару за окно допуска. Нашёл агент-ломатель.
        let assumption: String?
    }

    /// Возвращает момент операции или `nil`, если строка на дату не похожа.
    func date(from raw: String) -> Parsed? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        for formatter in isoFormatters {
            if let date = formatter.date(from: trimmed) {
                return Parsed(date: date, assumption: nil)
            }
        }
        for (index, formatter) in fallbackFormatters.enumerated() {
            // `DateFormatter` умеет проглотить хвост после совпавшей части,
            // поэтому проверяем обратной сборкой: строка должна получиться та же.
            guard let date = formatter.date(from: trimmed),
                  formatter.string(from: date) == trimmed
            else { continue }
            return Parsed(date: date, assumption: Self.assumption(forPattern: index))
        }
        return nil
    }

    /// Пояснение к допущению для конкретного запасного формата.
    private static func assumption(forPattern index: Int) -> String {
        // Порядок совпадает с `patterns` в `init`.
        let dateOnly: Set<Int> = [4, 7]     // "yyyy-MM-dd" и "dd.MM.yyyy"
        if dateOnly.contains(index) {
            return "время не указано — принято за полночь UTC"
        }
        return "часовой пояс не указан — принят UTC"
    }
}
