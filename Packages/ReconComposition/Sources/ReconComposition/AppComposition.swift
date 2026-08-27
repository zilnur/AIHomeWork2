import ReconDomain
import ReconFeatures
import ReconImport
import SwiftUI

/// Сборка зависимостей приложения.
///
/// Единственное место, где встречаются настоящий парсер (`ReconImport`)
/// и настоящий движок сверки (`ReconDomain`). Экраны о них не знают —
/// они работают через контракты, поэтому и писались независимо.
///
/// Заглушек здесь нет намеренно: `ImportViewModel` требует зависимости
/// без умолчаний, и приложение не может случайно поехать на демоданных.
@MainActor
public struct AppComposition {
    private let options: ReconciliationOptions

    public init(options: ReconciliationOptions = .default) {
        self.options = options
    }

    /// Корневой экран приложения, собранный на настоящих реализациях.
    public func rootView() -> some View {
        ReconFlowView(model: makeImportViewModel())
    }

    /// Вью-модель стартового экрана.
    ///
    /// Вынесена отдельно, чтобы её можно было проверить тестом,
    /// не поднимая интерфейс.
    public func makeImportViewModel() -> ImportViewModel {
        ImportViewModel(
            engine: Reconciler(),
            source: CSVTransactionSource(),
            options: options
        )
    }
}
