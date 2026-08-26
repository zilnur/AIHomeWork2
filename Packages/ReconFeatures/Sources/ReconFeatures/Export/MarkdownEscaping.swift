import Foundation

/// Экранирование недоверенного текста перед вставкой в Markdown-таблицу.
///
/// В отчёт попадают поля из CSV: назначение платежа и исходные битые строки.
/// Их пишет посторонний человек. Вертикальная черта разломает таблицу,
/// перевод строки — тоже, а решётка в начале строки превратит данные
/// в заголовок. Поэтому текст приводится к одной безопасной строке.
/// Содержимое при этом не выполняется и не интерпретируется — это данные.
enum MarkdownEscaping {
    static func cell(_ text: String?) -> String {
        guard let text, !text.isEmpty else { return "—" }
        var escaped = ""
        escaped.reserveCapacity(text.count)
        for character in text {
            switch character {
            case "\\": escaped += "\\\\"
            case "|": escaped += "\\|"
            case "\r": continue
            case "\n", "\t": escaped += " "
            default:
                if character.isNewline {
                    escaped += " "
                } else {
                    escaped.append(character)
                }
            }
        }
        let collapsed = escaped
            .split(separator: " ", omittingEmptySubsequences: true)
            .joined(separator: " ")
        return collapsed.isEmpty ? "—" : collapsed
    }
}
