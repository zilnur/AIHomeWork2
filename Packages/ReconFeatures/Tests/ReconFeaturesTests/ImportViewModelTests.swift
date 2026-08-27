import Foundation
import Testing
import ReconDomain
@testable import ReconFeatures

@Suite("Экран импорта — состояния")
@MainActor
struct ImportViewModelTests {

    // MARK: Файлы не выбраны

    @Test("Пока файлов нет, сверку запустить нельзя")
    func awaitingFiles() {
        let model = ImportViewModel(
            engine: StubReconciliationEngine(),
            source: StubTransactionSource(),
            loader: FakeLoader()
        )
        #expect(model.state == .awaitingFiles)
        #expect(model.canReconcile == false)
        #expect(model.result == nil)
        #expect(model.issues.isEmpty)
    }

    @Test("Одного файла мало")
    func onlyOneFile() {
        let model = ImportViewModel(
            engine: StubReconciliationEngine(),
            source: StubTransactionSource(),
            loader: FakeLoader()
        )
        model.select(SelectedFile(name: "gateway.csv", data: Data()), for: .gateway)
        #expect(model.state == .awaitingFiles)
        #expect(model.canReconcile == false)
        #expect(model.file(for: .gateway)?.name == "gateway.csv")
        #expect(model.file(for: .bank) == nil)
    }

    @Test("Два файла — можно сверять")
    func bothFiles() {
        let model = Fixtures.readyModel(
            engine: StubReconciliationEngine(),
            source: StubTransactionSource()
        )
        #expect(model.state == .ready)
        #expect(model.canReconcile)
    }

    @Test("Снятие файла возвращает экран в исходное состояние")
    func clearFile() {
        let model = Fixtures.readyModel(
            engine: StubReconciliationEngine(),
            source: StubTransactionSource()
        )
        model.clear(.bank)
        #expect(model.state == .awaitingFiles)
        #expect(model.canReconcile == false)
    }

    @Test("Сверка без файлов ничего не ломает")
    func reconcileWithoutFiles() async {
        let model = ImportViewModel(
            engine: StubReconciliationEngine(),
            source: StubTransactionSource(),
            loader: FakeLoader()
        )
        await model.reconcile()
        #expect(model.state == .awaitingFiles)
        #expect(model.result == nil)
    }

    // MARK: Идёт сверка

    @Test("Пока сверка идёт, экран показывает занятость и кнопка заблокирована")
    func runningState() async {
        let gate = DispatchSemaphore(value: 0)
        let model = Fixtures.readyModel(
            engine: StubReconciliationEngine(),
            source: GatedSource(gate: gate)
        )
        let task = Task { await model.reconcile() }

        var attempts = 0
        while model.state != .reconciling && attempts < 5_000 {
            await Task.yield()
            attempts += 1
        }

        #expect(model.state == .reconciling)
        #expect(model.state.isBusy)
        #expect(model.canReconcile == false)

        gate.signal()
        await task.value
        #expect(model.state == .finished)
    }

    @Test("Файл сняли посреди сверки — старый результат не подменяет новый выбор")
    func staleResultIsDropped() async {
        let gate = DispatchSemaphore(value: 0)
        let model = Fixtures.readyModel(
            engine: FakeEngine(result: SampleData.result),
            source: GatedSource(gate: gate)
        )
        let task = Task { await model.reconcile() }

        var attempts = 0
        while model.state != .reconciling && attempts < 5_000 {
            await Task.yield()
            attempts += 1
        }
        #expect(model.state == .reconciling)

        // Кнопка «Убрать» во время сверки доступна — значит этот сценарий
        // достижим руками, а не только из теста.
        model.clear(.bank)
        gate.signal()
        await task.value

        // Результат относился к снятой паре файлов и показан быть не должен.
        #expect(model.result == nil)
        #expect(model.state == .awaitingFiles)
        #expect(model.issues.isEmpty)
    }

    // MARK: Ошибки

    @Test("Файл не прочитался — экран показывает ошибку")
    func unreadableFile() {
        let model = ImportViewModel(
            engine: StubReconciliationEngine(),
            source: StubTransactionSource(),
            loader: FakeLoader(error: TestError.boom)
        )
        model.select(url: URL(fileURLWithPath: "/tmp/gateway.csv"), for: .gateway)
        #expect(model.state.failureMessage?.contains("Не удалось прочитать файл") == true)
        #expect(model.file(for: .gateway) == nil)
    }

    @Test("Разбор сорвался — сверка не выполнена, результата нет")
    func sourceThrows() async {
        let model = Fixtures.readyModel(
            engine: StubReconciliationEngine(),
            source: ThrowingSource(error: MoneyError.invalidAmount("сто рублей"))
        )
        await model.reconcile()
        let message = try? #require(model.state.failureMessage)
        #expect(message?.contains("Сверка не выполнена") == true)
        #expect(message?.contains("сто рублей") == true)
        #expect(model.result == nil)
    }

    @Test("Движок сорвался — состояние ошибки, а не пустой результат")
    func engineThrows() async {
        let model = Fixtures.readyModel(
            engine: ThrowingEngine(error: MoneyError.currencyMismatch("USD", "EUR")),
            source: StubTransactionSource()
        )
        await model.reconcile()
        #expect(model.state.failureMessage?.contains("USD") == true)
        #expect(model.result == nil)
        #expect(model.state != .finished)
    }

    // MARK: Ошибки разбора отдельных строк

    @Test("Битые строки показываются с номерами и не отменяют сверку")
    func parseIssuesShown() async {
        let source = FakeSource(
            gateway: ImportResult(
                transactions: [Fixtures.transaction(side: .gateway)],
                issues: [
                    ImportIssue(line: 4, reason: "Нет колонки currency", raw: "TX-9,10.00"),
                    ImportIssue(line: 7, reason: "Не разобрать сумму", raw: "TX-10,abc,USD")
                ]
            ),
            bank: ImportResult(transactions: [Fixtures.transaction(side: .bank)])
        )
        let model = Fixtures.readyModel(engine: FakeEngine(result: SampleData.result), source: source)
        await model.reconcile()

        #expect(model.state == .finished)
        #expect(model.result != nil)
        #expect(model.hasIssues)
        #expect(model.issueCount == 2)
        // Сторона без ошибок в список не попадает — иначе пустой блок на экране.
        #expect(model.issues.count == 1)
        let group = try? #require(model.issues.first)
        #expect(group?.side == .gateway)
        #expect(group?.fileName == "gateway.csv")
        #expect(group?.title == "Шлюз · gateway.csv")
        #expect(group?.issues.map(\.line) == [4, 7])
    }

    @Test("Чистый разбор не показывает блок ошибок")
    func noIssues() async {
        let model = Fixtures.readyModel(
            engine: FakeEngine(result: SampleData.result),
            source: StubTransactionSource()
        )
        await model.reconcile()
        #expect(model.hasIssues == false)
        #expect(model.issueCount == 0)
        #expect(model.issues.isEmpty)
    }

    // MARK: Результат

    @Test("Успешная сверка отдаёт результат движка")
    func finished() async {
        let model = Fixtures.readyModel(
            engine: FakeEngine(result: SampleData.result),
            source: StubTransactionSource()
        )
        await model.reconcile()
        #expect(model.state == .finished)
        #expect(model.result == SampleData.result)
    }

    @Test("Расхождений нет — это тоже успешный результат")
    func finishedWithoutDiscrepancies() async {
        let model = Fixtures.readyModel(
            engine: FakeEngine(result: Fixtures.emptyResult),
            source: StubTransactionSource()
        )
        await model.reconcile()
        #expect(model.state == .finished)
        #expect(model.result?.discrepancies.isEmpty == true)
        #expect(model.result?.summary.totalDiscrepancies == 0)
    }

    @Test("Смена файла обесценивает прошлый результат")
    func changingFileDropsResult() async {
        let source = FakeSource(
            gateway: ImportResult(
                transactions: [],
                issues: [ImportIssue(line: 2, reason: "пусто", raw: "")]
            ),
            bank: .empty
        )
        let model = Fixtures.readyModel(engine: FakeEngine(result: SampleData.result), source: source)
        await model.reconcile()
        #expect(model.result != nil)
        #expect(model.hasIssues)

        model.select(SelectedFile(name: "gateway-2.csv", data: Data()), for: .gateway)
        #expect(model.result == nil)
        #expect(model.issues.isEmpty)
        #expect(model.state == .ready)
    }

    // MARK: Окно допуска

    @Test("По умолчанию окно допуска — пять минут из спецификации")
    func defaultTolerance() {
        let model = Fixtures.readyModel(
            engine: FakeEngine(result: SampleData.result),
            source: StubTransactionSource()
        )
        #expect(model.timeTolerance == 300)
    }

    @Test("Выбранное окно допуска доходит до движка")
    func toleranceReachesEngine() async {
        let box = RecordingEngine.Box()
        let model = Fixtures.readyModel(
            engine: RecordingEngine(box: box, result: SampleData.result),
            source: StubTransactionSource()
        )
        model.setTolerance(900)
        await model.reconcile()
        #expect(box.options?.timeTolerance == 900)
    }

    @Test("Смена окна обесценивает прошлый результат — как и смена файла")
    func changingToleranceDropsResult() async {
        let model = Fixtures.readyModel(
            engine: FakeEngine(result: SampleData.result),
            source: StubTransactionSource()
        )
        await model.reconcile()
        #expect(model.result != nil)

        // Сводка, посчитанная по другому окну, рядом с новым значением
        // на экране — прямой способ соврать.
        model.setTolerance(0)
        #expect(model.result == nil)
        #expect(model.state == .ready)
        #expect(model.timeTolerance == 0)
    }

    @Test("Окно нельзя сменить посреди сверки — иначе экран врёт, что свободен")
    func toleranceIsLockedWhileBusy() async {
        // Нашёл ревьюер: setTolerance звал invalidateResult, тот ставил
        // state = .ready — индикатор гас, кнопка «Сверить» оживала, а работа
        // продолжалась в Task.detached. Держалось это только на .disabled
        // у Picker, то есть инвариант жил в вёрстке, а не в модели.
        let gate = DispatchSemaphore(value: 0)
        let model = Fixtures.readyModel(
            engine: FakeEngine(result: SampleData.result),
            source: GatedSource(gate: gate)
        )
        let task = Task { await model.reconcile() }

        var attempts = 0
        while model.state != .reconciling && attempts < 5_000 {
            await Task.yield()
            attempts += 1
        }
        #expect(model.state == .reconciling)

        model.setTolerance(1800)
        #expect(model.state == .reconciling, "экран объявил себя свободным посреди сверки")
        #expect(model.state.isBusy)
        #expect(model.canReconcile == false)
        #expect(model.timeTolerance == 300, "окно сменилось, а сверка идёт по старому")

        gate.signal()
        await task.value
        #expect(model.state == .finished)
        // Сверка досчиталась по тому окну, которое было выбрано на старте.
        #expect(model.result != nil)
    }

    @Test("Повторный выбор того же окна результат не сбрасывает")
    func sameToleranceKeepsResult() async {
        let model = Fixtures.readyModel(
            engine: FakeEngine(result: SampleData.result),
            source: StubTransactionSource()
        )
        await model.reconcile()
        model.setTolerance(300)
        #expect(model.result != nil)
        #expect(model.state == .finished)
    }
}
