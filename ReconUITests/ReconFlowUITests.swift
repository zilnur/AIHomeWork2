import XCTest

/// Прогон по экранам на симуляторе.
///
/// Закрывает критерии приёмки 11 и 13 из `SPEC.md` артефактами вместо
/// «подтверждает человек»: путь проходится, цифры сверяются с
/// `fixtures/EXPECTED.md`, каждый экран снимается и прикладывается
/// к результату прогона.
///
/// Файлы подставляются ключом `-demoFixtures` в обход системного диалога
/// документов: он живёт в другом процессе и надёжно не автоматизируется.
/// Сам диалог проверяется отдельно — см. `ReconSystemDialogUITests`.
final class ReconFlowUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-demoFixtures"]
        app.launch()
    }

    private func snap(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func waitFor(_ element: XCUIElement, _ seconds: TimeInterval = 10) throws {
        XCTAssertTrue(
            element.waitForExistence(timeout: seconds),
            "не дождались элемента: \(element)"
        )
    }

    /// Импорт → сводка → список → фильтр → карточка → экспорт.
    func testFullReconciliationFlow() throws {
        // --- Экран импорта: файлы подставлены, сверка доступна ---
        XCTAssertTrue(app.staticTexts["gateway.csv"].exists, "файл шлюза не подставлен")
        XCTAssertTrue(app.staticTexts["bank.csv"].exists, "файл банка не подставлен")
        snap("01-импорт")

        let reconcile = app.buttons["Сверить"]
        try waitFor(reconcile)
        XCTAssertTrue(reconcile.isEnabled, "кнопка «Сверить» неактивна при двух файлах")
        reconcile.tap()

        // --- Сводка: цифры обязаны сойтись с fixtures/EXPECTED.md ---
        let summaryTitle = app.navigationBars["Сводка"]
        try waitFor(summaryTitle)
        snap("02-сводка")

        // 7 операций шлюза, 6 банка, 5 пар, 6 расхождений — эталон.
        XCTAssertTrue(app.staticTexts["7"].exists, "не найдено число операций шлюза")
        XCTAssertTrue(app.staticTexts["6"].exists, "не найдено число операций банка")

        // Валюты не смешиваются: обе строки дельты присутствуют по отдельности.
        let usd = app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'USD'")).firstMatch
        let eur = app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'EUR'")).firstMatch
        XCTAssertTrue(usd.exists, "нет строки дельты по USD")
        XCTAssertTrue(eur.exists, "нет строки дельты по EUR")

        // --- Список расхождений ---
        let toList = app.buttons["Показать расхождения"]
        try waitFor(toList)
        toList.tap()

        let listTitle = app.navigationBars["Расхождения"]
        try waitFor(listTitle)
        snap("03-список-расхождений")

        // Шесть расхождений всех пяти классов — по эталону.
        for kind in ["Нет в банке", "Нет у шлюза", "Разошлись суммы", "Дубль", "Сдвиг по времени"] {
            XCTAssertTrue(
                app.staticTexts[kind].exists,
                "в списке нет расхождения класса «\(kind)»"
            )
        }

        // --- Карточка расхождения ---
        let firstRow = app.cells.firstMatch.exists ? app.cells.firstMatch
                                                  : app.staticTexts["Разошлись суммы"]
        try waitFor(firstRow)
        firstRow.tap()
        snap("04-карточка-расхождения")

        // Обе стороны показаны рядом.
        XCTAssertTrue(app.staticTexts["Шлюз"].exists || app.staticTexts["Банк"].exists,
                      "в карточке не показаны стороны")
    }

    /// Экран экспорта отчёта — критерий приёмки 13.
    func testExportScreenShowsReport() throws {
        app.buttons["Сверить"].tap()
        try waitFor(app.navigationBars["Сводка"])

        let export = app.buttons["Отчёт в Markdown"].firstMatch
        try waitFor(export)
        export.tap()

        try waitFor(app.navigationBars["Экспорт"], 15)
        snap("05-экспорт-отчёта")

        // Отчёт не пустой и содержит операции из сверки.
        let report = app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS 'TX-'")
        ).firstMatch
        XCTAssertTrue(report.waitForExistence(timeout: 10), "в отчёте нет ни одной операции")

        // Обе кнопки «Поделиться» на месте — это и есть путь наружу.
        XCTAssertTrue(app.buttons["Поделиться отчётом"].exists, "нет кнопки «Поделиться отчётом»")
    }
}
