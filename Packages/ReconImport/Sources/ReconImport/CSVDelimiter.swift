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
    /// Определяет разделитель по нескольким строкам сразу.
    ///
    /// По одной строке ошибиться легко: если у файла нет заголовка, а в первом
    /// же описании платежа шесть запятой, они перебьют настоящую точку
    /// с запятой. Голосуем по нескольким строкам — данные больше не могут
    /// подменить разделитель в одиночку. Нашёл агент-ломатель.
    static func sniff(in lines: [String]) -> CSVDelimiter {
        var totals: [CSVDelimiter: Int] = [:]
        var votes: [CSVDelimiter: Int] = [:]
        for line in lines {
            let counts = occurrences(in: line)
            for (delimiter, count) in counts where count > 0 {
                totals[delimiter, default: 0] += count
            }
            // Голос строки — за тот разделитель, которого в ней больше всех.
            if let winner = CSVDelimiter.allCases
                .filter({ (counts[$0] ?? 0) > 0 })
                .max(by: { (counts[$0] ?? 0) < (counts[$1] ?? 0) }) {
                votes[winner, default: 0] += 1
            }
        }
        var best = CSVDelimiter.comma
        var bestVotes = 0
        var bestTotal = 0
        for delimiter in CSVDelimiter.allCases {
            let v = votes[delimiter] ?? 0
            let t = totals[delimiter] ?? 0
            if v > bestVotes || (v == bestVotes && v > 0 && t > bestTotal) {
                best = delimiter; bestVotes = v; bestTotal = t
            }
        }
        return best
    }

    private static func occurrences(in line: String) -> [CSVDelimiter: Int] {
        var counts: [CSVDelimiter: Int] = [:]
        var insideQuotes = false
        for character in line {
            if character == "\"" { insideQuotes.toggle(); continue }
            guard !insideQuotes else { continue }
            if let delimiter = CSVDelimiter(rawValue: character) {
                counts[delimiter, default: 0] += 1
            }
        }
        return counts
    }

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
