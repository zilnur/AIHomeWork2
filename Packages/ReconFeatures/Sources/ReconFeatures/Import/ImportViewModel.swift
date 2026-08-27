import Foundation
import ReconDomain

/// Вью-модель экрана импорта: два слота, запуск сверки, ошибки разбора.
///
/// Ничего не знает ни о парсере, ни о правилах сверки — только о контрактах
/// `TransactionSource` и `ReconciliationEngine` из `ReconDomain`. Поэтому
/// экраны собираются и проверяются до того, как готовы соседние ветки.
@MainActor
@Observable
public final class ImportViewModel {
    // MARK: Состояние

    public private(set) var state: ImportState = .awaitingFiles
    public private(set) var gatewayFile: SelectedFile?
    public private(set) var bankFile: SelectedFile?
    /// Строки, которые разобрать не удалось. Заполняется после сверки.
    public private(set) var issues: [SideIssues] = []
    /// Результат последней успешной сверки.
    public private(set) var result: ReconciliationResult?
    /// Окно допуска по времени, с которым пойдёт следующая сверка.
    ///
    /// Наружу — потому что его показывают и на экране импорта, и в сводке,
    /// и в отчёте: цифры сверки без правила, по которому они получены,
    /// значат меньше, чем кажется.
    public private(set) var timeTolerance: TimeInterval

    // MARK: Зависимости

    /// Номер текущего набора файлов. Растёт при каждой смене выбора.
    ///
    /// Нужен, чтобы результат сверки, запущенной по прошлому набору, не лёг
    /// поверх нового выбора: сверка идёт не мгновенно, и за это время
    /// пользователь успевает снять или заменить файл.
    private var selectionGeneration = 0

    private let engine: any ReconciliationEngine
    private let source: any TransactionSource
    private let loader: any FileDataLoading

    /// Зависимости обязательны и умолчаний не имеют.
    ///
    /// Заглушки удобны, но если подставить их по умолчанию, приложение
    /// однажды поедет на демоданных и никто этого не заметит. Для превью
    /// и тестов есть `ImportViewModel.preview()`.
    public init(
        engine: any ReconciliationEngine,
        source: any TransactionSource,
        loader: any FileDataLoading = SecurityScopedFileLoader(),
        options: ReconciliationOptions = .default
    ) {
        self.engine = engine
        self.source = source
        self.loader = loader
        self.timeTolerance = options.timeTolerance
    }

    /// Модель на заглушках — для SwiftUI-превью и ручного прогона до слияния веток.
    public static func preview() -> ImportViewModel {
        let model = ImportViewModel(
            engine: StubReconciliationEngine(),
            source: StubTransactionSource(),
            loader: PreviewFileLoader()
        )
        model.select(SelectedFile(name: "gateway.csv", data: Data()), for: .gateway)
        model.select(SelectedFile(name: "bank.csv", data: Data()), for: .bank)
        return model
    }

    // MARK: Выбор файлов

    /// Файл выбран и уже прочитан.
    public func select(_ file: SelectedFile, for side: Side) {
        switch side {
        case .gateway: gatewayFile = file
        case .bank: bankFile = file
        }
        invalidateResult()
    }

    /// Файл выбран в системном диалоге. Чтение может сорваться — тогда это ошибка экрана.
    public func select(url: URL, for side: Side) {
        do {
            select(try loader.read(at: url), for: side)
        } catch {
            state = .failed("Не удалось прочитать файл: \(FailureText.describe(error))")
        }
    }

    /// Снять выбор со слота.
    public func clear(_ side: Side) {
        switch side {
        case .gateway: gatewayFile = nil
        case .bank: bankFile = nil
        }
        invalidateResult()
    }

    /// Сменить окно допуска.
    ///
    /// Обесценивает прошлый результат ровно так же, как смена файла: сводка,
    /// посчитанная по другому окну, рядом с новым значением на экране —
    /// прямой способ соврать. Повторный выбор того же значения результат
    /// не трогает, иначе экран сбрасывался бы от касания меню.
    ///
    /// Пока сверка идёт, окно не меняется. Иначе `invalidateResult` ставил
    /// состояние `.ready` поверх `.reconciling`: индикатор гас, кнопка
    /// «Сверить» оживала, а работа продолжалась в отдельной задаче — экран
    /// объявлял себя свободным, не будучи свободным. Держалось это только
    /// на `.disabled` у выбора на экране, то есть инвариант жил в вёрстке,
    /// а не в модели. Нашёл независимый ревьюер.
    public func setTolerance(_ interval: TimeInterval) {
        guard !state.isBusy else { return }
        guard interval != timeTolerance else { return }
        timeTolerance = interval
        invalidateResult()
    }

    public func file(for side: Side) -> SelectedFile? {
        switch side {
        case .gateway: gatewayFile
        case .bank: bankFile
        }
    }

    /// Кнопка «Сверить» активна, когда выбраны оба файла и сверка не идёт.
    public var canReconcile: Bool {
        gatewayFile != nil && bankFile != nil && !state.isBusy
    }

    /// Нашлись ли ошибки разбора — отдельно от того, удалась ли сверка.
    public var hasIssues: Bool { issues.contains { !$0.issues.isEmpty } }

    /// Сколько строк не разобралось всего.
    public var issueCount: Int { issues.reduce(0) { $0 + $1.issues.count } }
    /// Строк, которые разобрать не удалось.
    public var failureCount: Int {
        issues.reduce(0) { $0 + $1.issues.filter { $0.severity == .failure }.count }
    }
    /// Строк, разобранных с сомнением.
    public var warningCount: Int {
        issues.reduce(0) { $0 + $1.issues.filter { $0.severity == .warning }.count }
    }

    // MARK: Сверка

    /// Разбирает оба файла и сверяет их.
    ///
    /// Битые строки не отменяют сверку: они попадают в `issues`, остальные
    /// операции сравниваются. Так требует `SPEC.md`, и это же означает,
    /// что «есть ошибки разбора» и «сверка не удалась» — разные состояния.
    public func reconcile() async {
        guard let gateway = gatewayFile, let bank = bankFile else {
            state = .awaitingFiles
            return
        }
        guard !state.isBusy else { return }

        state = .reconciling
        issues = []
        result = nil

        let generation = selectionGeneration
        let source = self.source
        let engine = self.engine
        let options = ReconciliationOptions(timeTolerance: timeTolerance)

        do {
            // Разбор и сверка уходят с главного потока: на большой выписке
            // это заметная работа, а индикатор должен успеть отрисоваться.
            let outcome = try await Task.detached(priority: .userInitiated) {
                let gatewayImport = try source.load(from: gateway.data, side: .gateway)
                let bankImport = try source.load(from: bank.data, side: .bank)
                let result = try engine.reconcile(
                    gateway: gatewayImport.transactions,
                    bank: bankImport.transactions,
                    options: options
                )
                return Outcome(
                    result: result,
                    gatewayIssues: gatewayImport.issues,
                    bankIssues: bankImport.issues
                )
            }.value

            // Пока считали, выбор файлов мог смениться. Тогда этот результат
            // относится к другой паре файлов и показывать его нельзя.
            guard generation == selectionGeneration else { return }

            issues = [
                SideIssues(side: .gateway, fileName: gateway.name, issues: outcome.gatewayIssues),
                SideIssues(side: .bank, fileName: bank.name, issues: outcome.bankIssues)
            ].filter { !$0.issues.isEmpty }
            result = outcome.result
            state = .finished
        } catch {
            guard generation == selectionGeneration else { return }
            state = .failed("Сверка не выполнена. \(FailureText.describe(error))")
        }
    }

    // MARK: Внутреннее

    /// Смена файлов обесценивает прошлый результат: показывать сводку
    /// по старой паре файлов рядом с новыми именами — прямой способ соврать.
    private func invalidateResult() {
        selectionGeneration += 1
        result = nil
        issues = []
        state = (gatewayFile != nil && bankFile != nil) ? .ready : .awaitingFiles
    }

    private struct Outcome: Sendable {
        let result: ReconciliationResult
        let gatewayIssues: [ImportIssue]
        let bankIssues: [ImportIssue]
    }
}

/// Загрузчик для превью: файловой системы не касается.
struct PreviewFileLoader: FileDataLoading {
    func read(at url: URL) throws -> SelectedFile {
        SelectedFile(name: url.lastPathComponent, data: Data())
    }
}
