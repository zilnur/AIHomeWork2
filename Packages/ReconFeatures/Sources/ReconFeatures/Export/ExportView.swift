import SwiftUI
import ReconDomain

/// Экран экспорта: предпросмотр отчёта и системный share sheet.
@MainActor
public struct ExportView: View {
    /// Тоже `@State`: у модели экспорта момент формирования фиксируется
    /// в `init`, и при пересоздании экрана текст на экране начал бы
    /// расходиться со временем в уже записанном файле.
    @State private var model: ExportViewModel

    @State private var fileURL: URL?
    @State private var writeFailure: String?

    public init(model: ExportViewModel) {
        _model = State(initialValue: model)
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Отчёт в Markdown")
                        .font(.title2.weight(.semibold))
                    Text("\(model.fileName) · строк: \(model.lineCount)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                shareControl

                if let writeFailure {
                    FailureBanner(message: writeFailure)
                }

                Text(model.text)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Экспорт")
        .task { prepareFile() }
    }

    @ViewBuilder
    private var shareControl: some View {
        if let fileURL {
            ShareLink(item: fileURL, subject: Text("Отчёт о сверке")) {
                Text("Поделиться отчётом")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
        } else {
            // Файл записать не удалось — текст всё равно можно отдать.
            ShareLink(item: model.text, subject: Text("Отчёт о сверке")) {
                Text("Поделиться текстом отчёта")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
    }

    private func prepareFile() {
        do {
            fileURL = try model.writeTemporaryFile()
            writeFailure = nil
        } catch {
            fileURL = nil
            writeFailure = "Не удалось сохранить файл отчёта: \(FailureText.describe(error)) "
                + "Отчёт можно отправить текстом."
        }
    }
}

#Preview("Экспорт") {
    NavigationStack {
        ExportView(model: ExportViewModel(result: SampleData.result))
    }
}
