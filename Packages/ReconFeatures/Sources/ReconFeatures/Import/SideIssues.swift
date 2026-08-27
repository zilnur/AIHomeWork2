import Foundation
import ReconDomain

/// Ошибки разбора одного файла, сгруппированные для показа на экране импорта.
///
/// Битая строка не роняет импорт (см. `SPEC.md`), поэтому список ошибок
/// живёт рядом с успешным результатом, а не вместо него.
public struct SideIssues: Identifiable, Hashable, Sendable {
    public var id: Side { side }
    public let side: Side
    /// Имя файла — иначе непонятно, в какой из двух выписок искать строку.
    public let fileName: String
    public let issues: [ImportIssue]

    public init(side: Side, fileName: String, issues: [ImportIssue]) {
        self.side = side
        self.fileName = fileName
        self.issues = issues
    }

    /// «Шлюз · gateway.csv»
    public var title: String { "\(side.title) · \(fileName)" }
}
