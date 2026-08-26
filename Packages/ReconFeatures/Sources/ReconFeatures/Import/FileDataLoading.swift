import Foundation

/// Чтение выбранного файла с диска.
///
/// Отдельный протокол нужен ровно затем, чтобы вью-модель импорта
/// не зависела от файловой системы в тестах.
public protocol FileDataLoading: Sendable {
    func read(at url: URL) throws -> SelectedFile
}
