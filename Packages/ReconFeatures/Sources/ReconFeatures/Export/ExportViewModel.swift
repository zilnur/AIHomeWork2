import Foundation
import ReconDomain

/// Вью-модель экрана экспорта: готовый текст отчёта и файл для share sheet.
///
/// Значение, а не объект: менять на этом экране нечего, а `lazy` в паре
/// с `@Observable` даёт лишнюю мутабельность на ровном месте.
public struct ExportViewModel: Sendable {
    public let result: ReconciliationResult
    public let issues: [SideIssues]
    /// Момент формирования фиксируется при создании модели, а не при каждом
    /// обращении: иначе текст на экране и текст в файле разошлись бы.
    public let generatedAt: Date
    /// Окно допуска, с которым получен результат.
    public let timeTolerance: TimeInterval
    /// Текст отчёта в Markdown.
    public let text: String

    private let report: MarkdownReport

    public init(
        result: ReconciliationResult,
        issues: [SideIssues] = [],
        generatedAt: Date = Date(),
        timeTolerance: TimeInterval = ToleranceOption.default.rawValue,
        report: MarkdownReport = MarkdownReport()
    ) {
        self.result = result
        self.issues = issues
        self.generatedAt = generatedAt
        self.timeTolerance = timeTolerance
        self.report = report
        self.text = report.text(
            for: result,
            issues: issues,
            generatedAt: generatedAt,
            timeTolerance: timeTolerance
        )
    }

    public var fileName: String { report.fileName(generatedAt: generatedAt) }

    /// Сколько строк в отчёте — подпись под предпросмотром.
    public var lineCount: Int {
        text.split(separator: "\n", omittingEmptySubsequences: false).count
    }

    /// Записывает отчёт во временный файл и отдаёт ссылку.
    ///
    /// Share sheet отдаёт файлом, а не простым текстом: `.md` откроется
    /// как отчёт, а текст пришлось бы вставлять руками.
    public func writeTemporaryFile() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("recon-report", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(fileName)
        try Data(text.utf8).write(to: url, options: .atomic)
        return url
    }
}
