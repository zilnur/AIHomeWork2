import Foundation

/// Боевое чтение файла, выбранного в системном диалоге.
///
/// Файл лежит вне песочницы приложения, поэтому доступ открывается явно
/// и закрывается сразу после чтения.
public struct SecurityScopedFileLoader: FileDataLoading {
    public init() {}

    public func read(at url: URL) throws -> SelectedFile {
        let opened = url.startAccessingSecurityScopedResource()
        defer { if opened { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        return SelectedFile(name: url.lastPathComponent, data: data)
    }
}
