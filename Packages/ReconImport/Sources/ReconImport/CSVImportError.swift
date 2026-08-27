import Foundation

/// Ошибки импорта, которые нельзя списать на одну битую строку.
///
/// Всё, что касается отдельной строки, возвращается в `ImportResult.issues`
/// и импорт не роняет. Сюда попадает только то, после чего разбирать нечего.
public enum CSVImportError: Error, Equatable, Sendable {
    /// Байты файла не удалось прочитать ни одной из известных кодировок.
    case undecodableText
}

extension CSVImportError: CustomStringConvertible {
    public var description: String {
        switch self {
        case .undecodableText:
            "Не удалось определить кодировку файла: ожидались UTF-8, UTF-16 или Windows-1251"
        }
    }
}
