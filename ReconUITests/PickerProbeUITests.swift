import XCTest

/// Разведка: что видно внутри системного диалога документов.
///
/// Не проверка, а измерение — прежде чем тащить в проект внешний
/// инструмент автоматизации, стоит убедиться, что штатный XCUITest
/// действительно не справляется.
final class PickerProbeUITests: XCTestCase {

    func testDumpPickerHierarchy() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["RECON_PICKER_PROBE"] != nil,
            "разведочный прогон; включить — RECON_PICKER_PROBE=1"
        )

        let app = XCUIApplication()
        app.launchArguments = ["-seedDocuments"]
        app.launch()

        let choose = app.buttons["Выбрать файл"].firstMatch
        XCTAssertTrue(choose.waitForExistence(timeout: 10))
        choose.tap()

        XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 2)

        // Диалог открывается на вкладке «Недавние», а она пуста.
        // Файлы приложения лежат в «Обзор» → «На iPhone» → «Recon».
        let browse = app.buttons["Обзор"].firstMatch
        if browse.waitForExistence(timeout: 5) {
            browse.tap()
            Thread.sleep(forTimeInterval: 2)
        }
        for name in ["На iPhone", "Recon"] {
            let item = app.staticTexts[name].firstMatch
            if item.waitForExistence(timeout: 5) {
                item.tap()
                Thread.sleep(forTimeInterval: 2)
            } else {
                let cell = app.cells[name].firstMatch
                if cell.waitForExistence(timeout: 3) { cell.tap(); Thread.sleep(forTimeInterval: 2) }
            }
        }

        let dump = app.debugDescription
        print("=====ДЕРЕВО НАЧАЛО=====")
        print(dump)
        print("=====ДЕРЕВО КОНЕЦ=====")

        let attachment = XCTAttachment(string: dump)
        attachment.name = "picker-hierarchy"
        attachment.lifetime = .keepAlways
        add(attachment)

        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "picker-screen"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
