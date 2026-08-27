import SwiftUI
import ReconDomain

/// Корневой экран: импорт, а дальше по стеку — сводка, список, карточка, экспорт.
public struct ReconFlowView: View {
    @State private var importModel: ImportViewModel
    @State private var path: [ReconRoute] = []

    public init(model: ImportViewModel) {
        _importModel = State(initialValue: model)
    }

    public var body: some View {
        NavigationStack(path: $path) {
            ImportView(model: importModel) {
                path.append(.summary)
            }
            .navigationDestination(for: ReconRoute.self) { route in
                destination(for: route)
            }
        }
    }

    @ViewBuilder
    private func destination(for route: ReconRoute) -> some View {
        if let result = importModel.result {
            switch route {
            case .summary:
                SummaryView(
                    model: SummaryViewModel(
                        summary: result.summary,
                        timeTolerance: importModel.timeTolerance
                    ),
                    hasDiscrepancies: !result.discrepancies.isEmpty,
                    onShowDiscrepancies: { path.append(.discrepancies) },
                    onExport: { path.append(.export) }
                )
            case .discrepancies:
                DiscrepancyListView(
                    model: DiscrepancyListViewModel(discrepancies: result.discrepancies),
                    onSelect: { path.append(.detail($0)) }
                )
            case let .detail(discrepancy):
                DiscrepancyDetailView(model: DiscrepancyDetailViewModel(discrepancy: discrepancy))
            case .export:
                ExportView(
                    model: ExportViewModel(
                        result: result,
                        issues: importModel.issues,
                        timeTolerance: importModel.timeTolerance
                    )
                )
            }
        } else {
            // Результат обнуляется при смене файлов — навигация может пережить
            // его на кадр. Пустой экран честнее, чем падение.
            ContentUnavailableView(
                "Результата нет",
                systemImage: "doc.questionmark",
                description: Text("Выберите файлы и запустите сверку заново.")
            )
        }
    }
}

#Preview("Поток целиком") {
    ReconFlowView(model: .preview())
}
