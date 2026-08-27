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
        let model = ImportViewModel(
            engine: Reconciler(),
            source: CSVTransactionSource(),
            options: options
        )
        #if DEBUG
        Self.preloadDemoFixturesIfRequested(into: model)
        #endif
        return model
    }

    #if DEBUG
    /// Подставляет демоданные из бандла, если приложение запущено с ключом
    /// `-demoFixtures`.
    ///
    /// Нужно ради UI-тестов: выбор файла идёт через системный диалог
    /// документов, который живёт в другом процессе и надёжно не
    /// автоматизируется. Ключ позволяет прогнать весь остальной путь —
    /// сводку, список, фильтр, карточку, экспорт — стабильно.
    ///
    /// Сам диалог при этом не остаётся непроверенным: на него есть отдельный
    /// UI-тест, помеченный как хрупкий.
    ///
    /// Собирается только в отладочной сборке: в релизе этого кода нет.
    static func preloadDemoFixturesIfRequested(into model: ImportViewModel) {
        // Разные запускающие пишут ключи по-разному: XCUITest передаёт
        // «-demoFixtures», Maestro — «demoFixtures=true». Сверяемся по
        // вхождению имени, иначе ключ работает только у одного из двух.
        let arguments = ProcessInfo.processInfo.arguments
        func has(_ key: String) -> Bool { arguments.contains { $0.contains(key) } }

        // `seedDocuments` кладёт демоданные в «Документы» приложения, чтобы
        // их было видно в системном диалоге. Модель при этом не трогается:
        // тест диалога должен выбирать файл сам, иначе он ничего не проверяет.
        if has("seedDocuments") { seedDocuments() }
        guard has("demoFixtures") else { return }
        load("gateway", into: model, as: .gateway)
        load("bank", into: model, as: .bank)
    }

    private static func seedDocuments() {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        for name in ["gateway", "bank"] {
            guard let source = Bundle.main.url(forResource: name, withExtension: "csv") else { continue }
            let target = documents.appendingPathComponent("\(name).csv")
            try? FileManager.default.removeItem(at: target)
            try? FileManager.default.copyItem(at: source, to: target)
        }
    }

    private static func load(_ name: String, into model: ImportViewModel, as side: Side) {
        guard let url = Bundle.main.url(forResource: name, withExtension: "csv"),
              let data = try? Data(contentsOf: url) else {
            assertionFailure("демоданные \(name).csv не найдены в бандле")
            return
        }
        model.select(SelectedFile(name: "\(name).csv", data: data), for: side)
    }
    #endif
}
