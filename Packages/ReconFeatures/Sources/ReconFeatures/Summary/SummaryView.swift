import SwiftUI
import ReconDomain

/// Экран сводки: крупные цифры, денежная дельта по валютам, переход к списку.
@MainActor
public struct SummaryView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private let model: SummaryViewModel
    private let hasDiscrepancies: Bool
    private let onShowDiscrepancies: () -> Void
    private let onExport: () -> Void

    public init(
        model: SummaryViewModel,
        hasDiscrepancies: Bool,
        onShowDiscrepancies: @escaping () -> Void,
        onExport: @escaping () -> Void
    ) {
        self.model = model
        self.hasDiscrepancies = hasDiscrepancies
        self.onShowDiscrepancies = onShowDiscrepancies
        self.onExport = onExport
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.headline)
                        .font(.title.weight(.semibold))
                    Text(model.toleranceText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                metrics

                deltaSection

                if !model.kindCounts.isEmpty {
                    kindsSection
                }

                VStack(spacing: 12) {
                    Button {
                        onShowDiscrepancies()
                    } label: {
                        Text("Показать расхождения")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!hasDiscrepancies)

                    Button {
                        onExport()
                    } label: {
                        Text("Отчёт в Markdown")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Сводка")
    }

    /// Крупные цифры сводки.
    ///
    /// Кегль задан текстовым стилем, а не числом: `.system(size: 34)` не
    /// реагирует на Dynamic Type, и человек с крупным системным шрифтом
    /// получал главные цифры экрана прежним мелким кеглем.
    ///
    /// На accessibility-размерах сетка уходит в одну колонку. Две колонки
    /// там слишком узки: «Расхождений» переносилось как «Рас-хожде…» —
    /// подпись главной цифры экрана становилась нечитаемой. Поймано
    /// на скриншоте при accessibility-extra-large, `.fixedSize` не помог.
    private var metricColumns: [GridItem] {
        dynamicTypeSize.isAccessibilitySize
            ? [GridItem(.flexible())]
            : [GridItem(.flexible()), GridItem(.flexible())]
    }

    private var metrics: some View {
        LazyVGrid(columns: metricColumns, spacing: 16) {
            ForEach(model.metrics) { metric in
                VStack(alignment: .leading, spacing: 4) {
                    Text(metric.value)
                        .font(.system(.largeTitle, design: .rounded).weight(.semibold))
                        .monospacedDigit()
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                    Text(metric.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }

    @ViewBuilder
    private var deltaSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Денежная дельта")
                .font(.headline)
            Text("Шлюз минус банк. По каждой валюте отдельно — суммы в разных валютах не складываются.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if model.deltas.isEmpty {
                Text("Дельты нет.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(model.deltas) { delta in
                    HStack {
                        Text(delta.currency)
                            .font(.body.weight(.medium))
                        Spacer(minLength: 12)
                        Text(model.text(for: delta))
                            .font(.body.monospacedDigit())
                            .foregroundStyle(delta.isBalanced ? Color.secondary : Color.primary)
                    }
                    .padding(.vertical, 6)
                    Divider()
                }
            }
        }
    }

    private var kindsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("По классам")
                .font(.headline)
            ForEach(model.kindCounts) { entry in
                HStack {
                    Text(entry.kind.title)
                    Spacer(minLength: 12)
                    Text("\(entry.count)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }
        }
    }
}

#Preview("Сводка с расхождениями") {
    NavigationStack {
        SummaryView(
            model: SummaryViewModel(summary: SampleData.result.summary),
            hasDiscrepancies: true,
            onShowDiscrepancies: {},
            onExport: {}
        )
    }
}

#Preview("Чистая сверка") {
    NavigationStack {
        SummaryView(
            model: SummaryViewModel(
                summary: ReconciliationSummary(
                    gatewayCount: 12,
                    bankCount: 12,
                    matchedCount: 12,
                    countsByKind: [:],
                    deltaByCurrency: ["USD": 0]
                )
            ),
            hasDiscrepancies: false,
            onShowDiscrepancies: {},
            onExport: {}
        )
    }
}
