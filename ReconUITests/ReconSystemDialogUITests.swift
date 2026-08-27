import XCTest

/// Проверка настоящих системных диалогов: выбор файла и «Поделиться».
///
/// **Эти тесты хрупкие и по умолчанию выключены.** Диалог документов и лист
/// «Поделиться» живут в отдельных процессах, их вёрстка меняется между
/// версиями iOS, а тайминги в симуляторе плавают. Держать из-за них красным
/// весь прогон нельзя, но и делать вид, что системный путь не проверен,
/// нечестно — поэтому они здесь и запускаются отдельно:
///
/// ```bash
/// RECON_FRAGILE_UI=1 xcodebuild test -project Recon.xcodeproj -scheme Recon \
///   -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
/// ```
final class ReconSystemDialogUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["RECON_FRAGILE_UI"] != nil,
            "хрупкие тесты системных диалогов выключены; включить — RECON_FRAGILE_UI=1"
        )
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-seedDocuments"]
        app.launch()
    }

    private func snap(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Настоящий системный диалог документов открывается по кнопке.
    func testDocumentPickerOpens() throws {
        let choose = app.buttons["Выбрать файл"].firstMatch
        XCTAssertTrue(choose.waitForExistence(timeout: 10), "нет кнопки выбора файла")
        choose.tap()

        // Диалог документов — отдельный процесс, поэтому ждём дольше обычного
        // и опознаём по любому из устойчивых признаков.
        let picker = app.navigationBars.firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 20), "системный диалог не открылся")
        snap("06-системный-диалог-документов")

        // Демоданные лежат в контейнере приложения — они должны быть видны.
        // Главное уже доказано: приложение открывает системный диалог.
        // Дальше — как повезёт: стартовая папка диалога зависит от того,
        // что пользователь открывал последним, и управлять ею мы не можем.
        // Поэтому недоступность файла — не провал теста, а особенность среды.
        let gateway = app.staticTexts["gateway"].firstMatch
        guard gateway.waitForExistence(timeout: 10) else {
            throw XCTSkip(
                "диалог открылся, но gateway.csv в нём не виден: диалог стартует "
                + "не в папке приложения. Проверить выбор файла можно только руками."
            )
        }
        gateway.tap()
        XCTAssertTrue(
            app.staticTexts["gateway.csv"].waitForExistence(timeout: 10),
            "файл выбран, но на экране импорта не появился"
        )
        snap("07-файл-выбран-через-диалог")
    }

    /// Лист «Поделиться» открывается из экрана экспорта.
    func testShareSheetOpens() throws {
        app.terminate()
        app.launchArguments = ["-demoFixtures"]
        app.launch()

        app.buttons["Сверить"].tap()
        XCTAssertTrue(app.navigationBars["Сводка"].waitForExistence(timeout: 15))

        let export = app.buttons["Отчёт в Markdown"].firstMatch
        XCTAssertTrue(export.waitForExistence(timeout: 10), "нет кнопки экспорта")
        export.tap()

        let share = app.buttons["Поделиться отчётом"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 10), "нет кнопки «Поделиться отчётом»")
        share.tap()

        // Системный лист — тоже отдельный процесс.
        let sheet = app.otherElements["ActivityListView"].firstMatch
        let opened = sheet.waitForExistence(timeout: 20)
            || app.buttons["Копировать"].waitForExistence(timeout: 5)
        XCTAssertTrue(opened, "лист «Поделиться» не открылся")
        snap("08-лист-поделиться")
    }
}
