import SwiftUI
import UniformTypeIdentifiers
import ReconDomain

/// Экран импорта: два слота, кнопка «Сверить», ошибки разбора.
@MainActor
public struct ImportView: View {
    private let model: ImportViewModel
    private let onFinished: () -> Void

    /// Для какой стороны сейчас открыт системный диалог.
    ///
    /// Живёт до тех пор, пока не отработает замыкание с результатом: именно
    /// оттуда мы узнаём, в какой слот класть выбранный файл.
    @State private var pickingSide: Side?

    /// Показан ли системный диалог.
    ///
    /// Отдельное поле, а не `pickingSide != nil`, и это принципиально.
    /// Раньше признак показа был связкой, выведенной из `pickingSide`,
    /// и её сеттер обнулял сторону при закрытии диалога. SwiftUI закрывает
    /// диалог **до** вызова замыкания с результатом — к моменту, когда
    /// приходил выбранный файл, сторона была уже `nil`, замыкание выходило
    /// по `guard`, и файл молча выбрасывался. Выбрать файл руками было
    /// нельзя вообще: слот оставался пустым, ошибку экран не показывал.
    ///
    /// Прогоны этого не ловили: и UI-тесты, и Maestro подставляют
    /// демоданные ключом `-demoFixtures`, а тест на диалог проверяет только,
    /// что диалог открылся. Нашлось ручным прогоном на симуляторе.
    @State private var isPickingFile = false

    public init(model: ImportViewModel, onFinished: @escaping () -> Void) {
        self.model = model
        self.onFinished = onFinished
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                slot(for: .gateway)
                slot(for: .bank)
                toleranceArea
                actionArea
                if let message = model.state.failureMessage {
                    FailureBanner(message: message)
                }
                if model.hasIssues {
                    IssuesSection(
                        groups: model.issues,
                        failures: model.failureCount,
                        warnings: model.warningCount
                    )
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Сверка")
        .fileImporter(
            isPresented: $isPickingFile,
            allowedContentTypes: [.commaSeparatedText, .plainText, .text],
            allowsMultipleSelection: false
        ) { outcome in
            // Сторону забираем здесь и только здесь: закрытие диалога её
            // больше не трогает, поэтому к этому моменту она ещё жива.
            let side = pickingSide
            pickingSide = nil
            guard let side else { return }
            switch outcome {
            case let .success(urls):
                if let url = urls.first { model.select(url: url, for: side) }
            case .failure:
                break
            }
        }
    }

    // MARK: Части экрана

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Выберите два файла")
                .font(.title2.weight(.semibold))
            Text("Выгрузка платёжного шлюза и банковская выписка в формате CSV.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private func slot(for side: Side) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(side.title)
                .font(.headline)
            if let file = model.file(for: side) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "doc.text")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(file.name)
                            .font(.body)
                        Text(byteText(file.byteCount))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Button("Убрать") { model.clear(side) }
                        .buttonStyle(.borderless)
                }
            } else {
                Text("Файл не выбран")
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
            Button(model.file(for: side) == nil ? "Выбрать файл" : "Заменить файл") {
                pickingSide = side
                isPickingFile = true
            }
            .buttonStyle(.bordered)
            .disabled(model.state.isBusy)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
    }

    /// Выбранное окно как связка для `Picker`.
    ///
    /// Вынесено из тела `Picker` отдельным свойством с явным типом: внутри
    /// `ViewBuilder` то же выражение не укладывалось в тайм-аут вывода типов,
    /// и сборка падала не в этом файле, а каскадом по всему модулю.
    ///
    /// Тип связки — `TimeInterval`, а не `ToleranceOption`: окно может быть
    /// задано мимо набора, и тогда `ToleranceOption(rawValue:)` возвращал
    /// `nil`, а подстановка умолчания показывала «5 минут» при настоящих
    /// «2 мин» в сводке и отчёте. Нашёл ревьюер.
    private var toleranceBinding: Binding<TimeInterval> {
        Binding(
            get: { self.model.timeTolerance },
            set: { self.model.setTolerance($0) }
        )
    }

    /// Окно допуска для второго шага сопоставления.
    ///
    /// Стоит до кнопки «Сверить», а не после результата: правило, по которому
    /// считали, человек должен выбрать осознанно, а не обнаружить постфактум.
    private var toleranceArea: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Заголовок отдельной строкой: `Picker` в стиле меню собственную
            // подпись не рисует, и на экране оставалось голое «5 минут»
            // без единого намёка, что это такое. Поймано на скриншоте.
            HStack(alignment: .firstTextBaseline) {
                Text("Окно допуска")
                    .font(.headline)
                Spacer(minLength: 8)
                Picker("Окно допуска", selection: toleranceBinding) {
                    ForEach(ToleranceOption.choices(including: model.timeTolerance), id: \.self) { value in
                        Text(ToleranceOption.title(for: value)).tag(value)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .disabled(model.state.isBusy)
            }

            Text("На сколько могут расходиться даты, чтобы операции с одинаковой "
                 + "суммой считались одной. По идентификатору пара находится всегда.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder
    private var actionArea: some View {
        if model.state.isBusy {
            HStack(spacing: 12) {
                ProgressView()
                Text("Идёт сверка…")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Button {
                Task {
                    await model.reconcile()
                    if model.result != nil { onFinished() }
                }
            } label: {
                Text("Сверить")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!model.canReconcile)
        }
    }

    private func byteText(_ count: Int) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: Int64(count))
    }
}

/// Красная плашка с текстом ошибки.
struct FailureBanner: View {
    let message: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            Text(message)
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// Список строк, которые разобрать не удалось.
///
/// Показывается и когда сверка прошла: битая строка не роняет импорт,
/// но человек должен увидеть, что часть данных не учтена.
struct IssuesSection: View {
    let groups: [SideIssues]
    let failures: Int
    let warnings: Int

    /// Отказ и предупреждение — разные вещи, и путать их нельзя:
    /// отказавшая строка в сверку не попала, а предупреждённая попала.
    private var headline: String {
        switch (failures, warnings) {
        case (0, let w): "Строк с предупреждением: \(w)"
        case (let f, 0): "Не удалось разобрать строк: \(f)"
        case (let f, let w): "Не разобрано строк: \(f), с предупреждением: \(w)"
        }
    }

    private var explanation: String {
        var parts: [String] = []
        if failures > 0 { parts.append("Неразобранные строки в сверку не попали.") }
        if warnings > 0 {
            parts.append("Строки с предупреждением разобраны, но их стоит проверить глазами.")
        }
        return parts.joined(separator: " ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(headline)
                .font(.headline)
            Text(explanation)
                .font(.caption)
                .foregroundStyle(.secondary)
            ForEach(groups) { group in
                VStack(alignment: .leading, spacing: 6) {
                    Text(group.title)
                        .font(.subheadline.weight(.semibold))
                    ForEach(group.issues, id: \.self) { issue in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(issue.severity.title) · строка \(issue.line): \(issue.reason)")
                                .font(.callout)
                            Text(issue.raw)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }
}

#Preview("Файлы не выбраны") {
    NavigationStack {
        ImportView(
            model: ImportViewModel(
                engine: StubReconciliationEngine(),
                source: StubTransactionSource(),
                loader: PreviewFileLoader()
            ),
            onFinished: {}
        )
    }
}

#Preview("Оба файла выбраны") {
    NavigationStack {
        ImportView(model: .preview(), onFinished: {})
    }
}
