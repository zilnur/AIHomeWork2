import Foundation
import ReconDomain
@testable import ReconFeatures

// Подставки для тестов вью-моделей. Заглушки из ReconDomain покрывают
// «всё хорошо», а здесь собраны случаи, которых там нет: ошибка разбора,
// ошибка движка, нечитаемый файл и управляемая пауза.

/// Источник, который отдаёт заранее заданные операции и ошибки разбора.
struct FakeSource: TransactionSource {
    var gateway: ImportResult = .empty
    var bank: ImportResult = .empty

    func load(from data: Data, side: Side) throws -> ImportResult {
        switch side {
        case .gateway: gateway
        case .bank: bank
        }
    }
}

/// Источник, который срывается целиком.
struct ThrowingSource: TransactionSource {
    let error: any Error

    func load(from data: Data, side: Side) throws -> ImportResult {
        throw error
    }
}

/// Источник, который держит паузу на первом файле, пока тест не отпустит.
/// Нужен, чтобы поймать состояние «идёт сверка» без гонок.
struct GatedSource: TransactionSource {
    let gate: DispatchSemaphore

    func load(from data: Data, side: Side) throws -> ImportResult {
        if side == .gateway {
            // Таймаут, чтобы упавший тест не подвесил весь прогон.
            _ = gate.wait(timeout: .now() + 5)
        }
        return .empty
    }
}

/// Движок, отдающий заранее заданный результат.
struct FakeEngine: ReconciliationEngine {
    let result: ReconciliationResult

    func reconcile(
        gateway: [Transaction],
        bank: [Transaction],
        options: ReconciliationOptions
    ) throws -> ReconciliationResult {
        result
    }
}

/// Движок, запоминающий настройки, с которыми его позвали.
///
/// Нужен затем, что «окно допуска выбрано на экране» и «окно допуска дошло
/// до движка» — разные утверждения, и второе проверяется только так.
/// Разбор уходит в отдельную задачу, поэтому запись под замком.
struct RecordingEngine: ReconciliationEngine {
    final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var value: ReconciliationOptions?

        var options: ReconciliationOptions? {
            lock.lock(); defer { lock.unlock() }
            return value
        }

        func record(_ options: ReconciliationOptions) {
            lock.lock(); defer { lock.unlock() }
            value = options
        }
    }

    let box: Box
    let result: ReconciliationResult

    func reconcile(
        gateway: [Transaction],
        bank: [Transaction],
        options: ReconciliationOptions
    ) throws -> ReconciliationResult {
        box.record(options)
        return result
    }
}

/// Движок, который срывается.
struct ThrowingEngine: ReconciliationEngine {
    let error: any Error

    func reconcile(
        gateway: [Transaction],
        bank: [Transaction],
        options: ReconciliationOptions
    ) throws -> ReconciliationResult {
        throw error
    }
}

/// Загрузчик файлов, не касающийся диска.
struct FakeLoader: FileDataLoading {
    var file: SelectedFile?
    var error: (any Error)?

    func read(at url: URL) throws -> SelectedFile {
        if let error { throw error }
        return file ?? SelectedFile(name: url.lastPathComponent, data: Data())
    }
}

enum TestError: Error, Equatable {
    case boom
}

// MARK: Готовые данные

enum Fixtures {
    static let utc = TimeZone(secondsFromGMT: 0)!
    static let moments = MomentFormatter(timeZone: utc)

    static func money(_ value: String, _ currency: String) -> Money {
        Money.literal(Decimal(string: value)!, currency)
    }

    static func transaction(
        id: String = "TX-1",
        amount: String = "100.00",
        currency: String = "USD",
        date: String = "2026-08-25T10:00:00Z",
        description: String? = nil,
        side: Side
    ) -> Transaction {
        Transaction(
            externalId: id,
            amount: money(amount, currency),
            date: SampleData.date(date),
            description: description,
            side: side
        )
    }

    static let emptySummary = ReconciliationSummary(
        gatewayCount: 0,
        bankCount: 0,
        matchedCount: 0,
        countsByKind: [:],
        deltaByCurrency: [:]
    )

    static let emptyResult = ReconciliationResult(summary: emptySummary, discrepancies: [])

    /// Готовая модель импорта с уже выбранными файлами.
    @MainActor
    static func readyModel(
        engine: any ReconciliationEngine,
        source: any TransactionSource
    ) -> ImportViewModel {
        let model = ImportViewModel(
            engine: engine,
            source: source,
            loader: FakeLoader()
        )
        model.select(SelectedFile(name: "gateway.csv", data: Data("g".utf8)), for: .gateway)
        model.select(SelectedFile(name: "bank.csv", data: Data("b".utf8)), for: .bank)
        return model
    }
}
