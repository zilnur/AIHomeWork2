import Foundation
import ReconDomain

/// Сборка отчёта о сверке в Markdown.
///
/// Чистая функция от результата: ни файловой системы, ни share sheet —
/// поэтому её можно проверить тестом целиком.
public struct MarkdownReport: Sendable {
    private let amounts: AmountFormatter
    private let moments: MomentFormatter

    public init(amounts: AmountFormatter = AmountFormatter(), moments: MomentFormatter = MomentFormatter()) {
        self.amounts = amounts
        self.moments = moments
    }

    /// Текст отчёта.
    ///
    /// - Parameters:
    ///   - result: результат сверки.
    ///   - issues: строки, которые разобрать не удалось.
    ///   - generatedAt: момент формирования отчёта; параметр, а не `Date()`,
    ///     чтобы отчёт был воспроизводим в тесте.
    ///   - timeTolerance: окно допуска, с которым считали. Без него отчёт
    ///     показывает цифры, не называя правила, по которому они получены,
    ///     а правило теперь выбирает человек.
    public func text(
        for result: ReconciliationResult,
        issues: [SideIssues] = [],
        generatedAt: Date,
        timeTolerance: TimeInterval = ToleranceOption.default.rawValue
    ) -> String {
        var lines: [String] = []
        lines.append("# Отчёт о сверке")
        lines.append("")
        lines.append("Сформирован: \(moments.detailedString(for: generatedAt))")
        lines.append("")
        lines.append(contentsOf: summarySection(result.summary, timeTolerance: timeTolerance))
        lines.append(contentsOf: deltaSection(result.summary))
        lines.append(contentsOf: kindsSection(result.summary))
        lines.append(contentsOf: discrepanciesSection(result.discrepancies))
        lines.append(contentsOf: issuesSection(issues))
        return lines.joined(separator: "\n")
    }

    /// Имя файла для share sheet.
    public func fileName(generatedAt: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = moments.timeZone
        formatter.dateFormat = "yyyy-MM-dd-HHmm"
        return "recon-\(formatter.string(from: generatedAt)).md"
    }

    // MARK: Разделы

    private func summarySection(
        _ summary: ReconciliationSummary,
        timeTolerance: TimeInterval
    ) -> [String] {
        [
            "## Сводка",
            "",
            "| Показатель | Значение |",
            "|---|---|",
            "| Операций у шлюза | \(summary.gatewayCount) |",
            "| Операций у банка | \(summary.bankCount) |",
            "| Сопоставлено пар | \(summary.matchedCount) |",
            "| Расхождений | \(summary.totalDiscrepancies) |",
            "| Окно допуска | \(ToleranceOption.shortTitle(for: timeTolerance)) |",
            ""
        ]
    }

    private func deltaSection(_ summary: ReconciliationSummary) -> [String] {
        var lines = ["## Денежная дельта", "", "Шлюз минус банк, отдельно по каждой валюте.", ""]
        guard !summary.deltaByCurrency.isEmpty else {
            lines.append("Дельты нет.")
            lines.append("")
            return lines
        }
        lines.append("| Валюта | Дельта |")
        lines.append("|---|---|")
        let sorted = summary.deltaByCurrency.sorted { $0.key < $1.key }
        for (currency, amount) in sorted {
            // Валюта уже проверена при создании операций: в сводку попадают
            // только коды из разобранных сумм. Если она всё же испорчена,
            // печатаем сырое значение, но отчёт не роняем.
            guard let money = try? Money(amount: amount, currency: currency) else {
                lines.append("| \(currency) | \(amount) |")
                continue
            }
            lines.append("| \(currency) | \(amounts.signedString(for: money)) |")
        }
        lines.append("")
        return lines
    }

    private func kindsSection(_ summary: ReconciliationSummary) -> [String] {
        var lines = ["## Расхождения по классам", ""]
        let counts = DiscrepancyKind.allCases.compactMap { kind -> (DiscrepancyKind, Int)? in
            guard let count = summary.countsByKind[kind], count > 0 else { return nil }
            return (kind, count)
        }
        guard !counts.isEmpty else {
            lines.append("Расхождений не найдено.")
            lines.append("")
            return lines
        }
        lines.append("| Класс | Количество |")
        lines.append("|---|---|")
        for (kind, count) in counts {
            lines.append("| \(kind.title) | \(count) |")
        }
        lines.append("")
        return lines
    }

    private func discrepanciesSection(_ discrepancies: [Discrepancy]) -> [String] {
        var lines = ["## Список расхождений", ""]
        guard !discrepancies.isEmpty else {
            lines.append("Расхождений не найдено.")
            lines.append("")
            return lines
        }
        lines.append("| # | Класс | Идентификатор | Шлюз | Банк | Пояснение |")
        lines.append("|---|---|---|---|---|---|")
        for (index, item) in discrepancies.enumerated() {
            let gateway = item.gateway.map { side($0) } ?? "—"
            let bank = item.bank.map { side($0) } ?? "—"
            lines.append(
                "| \(index + 1) | \(item.kind.title) | \(MarkdownEscaping.cell(item.externalId)) "
                + "| \(gateway) | \(bank) | \(MarkdownEscaping.cell(item.note)) |"
            )
        }
        lines.append("")
        lines.append("Назначение платежа приходит из исходного файла и приведено как есть.")
        lines.append("")
        return lines
    }

    private func issuesSection(_ issues: [SideIssues]) -> [String] {
        let filled = issues.filter { !$0.issues.isEmpty }
        var lines = ["## Замечания при разборе", ""]
        guard !filled.isEmpty else {
            lines.append("Все строки разобраны.")
            lines.append("")
            return lines
        }
        lines.append("| Файл | Уровень | Строка | Причина | Исходная строка |")
        lines.append("|---|---|---|---|---|")
        for group in filled {
            // Отказы идут первыми: строка, не попавшая в сверку, важнее строки,
            // которую всего лишь стоит проверить.
            let ordered = group.issues.filter { $0.severity == .failure }
                        + group.issues.filter { $0.severity == .warning }
            for issue in ordered {
                lines.append(
                    "| \(MarkdownEscaping.cell(group.title)) "
                    + "| \(MarkdownEscaping.cell(issue.severity.title)) | \(issue.line) "
                    + "| \(MarkdownEscaping.cell(issue.reason)) | \(MarkdownEscaping.cell(issue.raw)) |"
                )
            }
        }
        lines.append("")
        return lines
    }

    /// Одна сторона в строке таблицы: сумма, дата и назначение.
    private func side(_ transaction: Transaction) -> String {
        let parts = [
            amounts.string(for: transaction.amount),
            moments.detailedString(for: transaction.date),
            transaction.description ?? "—"
        ]
        // Экранируем один раз, уже собранную строку: двойное экранирование
        // превратило бы «\\|» в мусор.
        return MarkdownEscaping.cell(parts.joined(separator: " · "))
    }
}
