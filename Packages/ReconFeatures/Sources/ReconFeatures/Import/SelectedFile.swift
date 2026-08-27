import Foundation
import ReconDomain

/// Выбранный пользователем файл: имя для показа и содержимое для разбора.
///
/// Вью-модель принимает уже прочитанные байты, а не `URL`. Так её можно
/// проверить тестом без файловой системы и без песочницы.
public struct SelectedFile: Hashable, Sendable {
    /// Имя файла как его видит человек.
    public let name: String
    /// Содержимое. Недоверенные данные: внутри может быть что угодно.
    public let data: Data

    public init(name: String, data: Data) {
        self.name = name
        self.data = data
    }

    /// Размер для подписи под именем файла.
    public var byteCount: Int { data.count }
}
