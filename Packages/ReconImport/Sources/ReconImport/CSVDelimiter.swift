import Foundation

/// Разделитель полей.
///
/// В выгрузках встречаются оба варианта: запятая в англоязычных системах
/// и точка с запятой там, где локаль использует запятую как десятичный
/// разделитель. Разделитель не задаётся снаружи, а определяется по заголовку.
enum CSVDelimiter: Character, CaseIterable, Sendable {
    case comma = ","
    case semicolon = ";"
    case tab = "\t"
    case pipe = "|"

    var scalar: Unicode.Scalar {
        rawValue.unicodeScalars.first ?? ","
    }

    /// Определяет разделитель по строке заголовка: побеждает тот, который
    /// встречается вне кавычек чаще всех. При равенстве — порядок `allCases`,
    /// то есть запятая как значение по умолчанию.
    static func sniff(in headerLine: String) -> CSVDelimiter {
        var counts: [CSVDelimiter: Int] = [:]
        var insideQuotes = false
        for character in headerLine {
            if character == "\"" {
                insideQuotes.toggle()
                continue
            }
            guard !insideQuotes else { continue }
            if let delimiter = CSVDelimiter(rawValue: character) {
                counts[delimiter, default: 0] += 1
            }
        }
        var best = CSVDelimiter.comma
        var bestCount = 0
        for delimiter in CSVDelimiter.allCases {
            let count = counts[delimiter] ?? 0
            if count > bestCount {
                best = delimiter
                bestCount = count
            }
        }
        return best
    }
}
