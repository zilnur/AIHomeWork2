import Foundation
import Testing

/// Доступ к фикстурам репозитория.
///
/// Фикстуры лежат в корне репозитория, а пакет — в `Packages/ReconImport`,
/// поэтому путь считается от расположения этого файла. Копировать фикстуры
/// внутрь пакета нельзя: они общие для трёх веток, и вторая копия рано или
/// поздно разойдётся с первой.
enum Fixtures {
    static var directory: URL {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url.appendingPathComponent("fixtures")
    }

    static func data(_ relativePath: String) throws -> Data {
        try Data(contentsOf: directory.appendingPathComponent(relativePath))
    }
}

/// Разбирает ISO 8601 для ожиданий в тестах.
func isoDate(_ text: String) throws -> Date {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    return try #require(formatter.date(from: text))
}
