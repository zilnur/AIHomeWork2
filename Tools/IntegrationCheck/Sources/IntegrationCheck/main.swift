import Foundation
import ReconDomain
import ReconImport

// Сквозная проверка: настоящие файлы → парсер → движок сверки.
// Домен и парсер писались независимо и до этого момента друг друга не видели.

// Корень репозитория ищем от расположения пакета, чтобы проверка
// не зависела от того, откуда её запустили.
let repoRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()  // IntegrationCheck
    .deletingLastPathComponent()  // Sources
    .deletingLastPathComponent()  // IntegrationCheck (пакет)
    .deletingLastPathComponent()  // Tools
    .deletingLastPathComponent()  // корень
let base = repoRoot.appendingPathComponent("fixtures").path
let source = CSVTransactionSource()
let engine = Reconciler()

func load(_ name: String, _ side: Side) throws -> ImportResult {
    let data = try Data(contentsOf: URL(fileURLWithPath: "\(base)/\(name)"))
    return try source.load(from: data, side: side)
}

let gw = try load("gateway.csv", .gateway)
let bk = try load("bank.csv", .bank)

print("Разбор:")
print("  шлюз: \(gw.transactions.count) операций, ошибок \(gw.issues.count)")
print("  банк: \(bk.transactions.count) операций, ошибок \(bk.issues.count)")

let result = try engine.reconcile(gateway: gw.transactions, bank: bk.transactions)
let s = result.summary

print("\nСводка:")
print("  операций шлюза: \(s.gatewayCount), банка: \(s.bankCount)")
print("  сопоставлено пар: \(s.matchedCount)")
print("  расхождений: \(s.totalDiscrepancies)")

print("\nПо классам:")
for kind in DiscrepancyKind.allCases {
    if let n = s.countsByKind[kind], n > 0 { print("  \(kind.rawValue): \(n)") }
}

print("\nДельта по валютам:")
for (cur, d) in s.deltaByCurrency.sorted(by: { $0.key < $1.key }) {
    print("  \(cur): \(d)")
}

print("\nРасхождения:")
for d in result.discrepancies {
    print("  \(d.kind.rawValue.padding(toLength: 18, withPad: " ", startingAt: 0)) \(d.externalId)  \(d.note ?? "")")
}

// Сверка с эталоном fixtures/EXPECTED.md
print("\n--- сверка с эталоном ---")
var ok = true
@MainActor func check(_ label: String, _ got: String, _ want: String) {
    let mark = got == want ? "OK  " : "МИМО"
    if got != want { ok = false }
    print("  \(mark) \(label): получено \(got), ожидалось \(want)")
}
check("операций шлюза", "\(s.gatewayCount)", "7")
check("операций банка", "\(s.bankCount)", "6")
check("сопоставлено пар", "\(s.matchedCount)", "5")
check("всего расхождений", "\(s.totalDiscrepancies)", "7")
check("timeShift", "\(s.countsByKind[.timeShift] ?? 0)", "2")
check("amountMismatch", "\(s.countsByKind[.amountMismatch] ?? 0)", "1")
check("missingInBank", "\(s.countsByKind[.missingInBank] ?? 0)", "2")
check("missingInGateway", "\(s.countsByKind[.missingInGateway] ?? 0)", "1")
check("duplicate", "\(s.countsByKind[.duplicate] ?? 0)", "1")
check("дельта USD", "\(s.deltaByCurrency["USD"] ?? 0)", "59.5")
check("дельта EUR", "\(s.deltaByCurrency["EUR"] ?? 0)", "99.99")

print(ok ? "\nИТОГ: сквозная проверка сошлась с эталоном" : "\nИТОГ: ЕСТЬ РАСХОЖДЕНИЯ С ЭТАЛОНОМ")

// --- второй сквозняк: устойчивость парсера на «грязном» файле ---
print("\n--- разбор messy-gateway.csv ---")
let messy = try load("messy-gateway.csv", .gateway)
print("  разобрано операций: \(messy.transactions.count) (ожидалось 4)")
print("  отказов: \(messy.failures.count) (ожидалось 3)")
print("  предупреждений: \(messy.warnings.count) (ожидалось 1 — многострочное описание)")
for t in messy.transactions {
    print("    \(t.externalId)  \(t.amount)  \(t.description ?? "—")")
}
for i in messy.issues {
    print("    [\(i.severity.rawValue)] строка \(i.line): \(i.reason)")
}
await check("разобрано операций", "\(messy.transactions.count)", "4")
await check("отказов", "\(messy.failures.count)", "3")
await check("предупреждений", "\(messy.warnings.count)", "1")
print(ok ? "\nОБЩИЙ ИТОГ: обе сквозные проверки сошлись" : "\nОБЩИЙ ИТОГ: ЕСТЬ РАСХОЖДЕНИЯ")
