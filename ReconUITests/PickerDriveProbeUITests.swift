import XCTest

/// Разведка №2: можно ли **выбрать** файл в системном диалоге автоматикой.
///
/// `PickerProbeUITests` показал, что XCUITest не видит содержимого диалога.
/// Здесь проверялись две другие гипотезы — обе не подтвердились, и этот
/// файл существует, чтобы отрицательный результат был воспроизводим,
/// а не пересказан:
///
/// 1. **Диалог — отдельное приложение, его можно адресовать.**
///    `XCUIApplication(bundleIdentifier: "com.apple.DocumentManagerUICore")`
///    отвечает `Application ... is not running`: под этим идентификатором
///    процесса нет, адресовать нечего.
///
/// 2. **Тап по координате доставляется туда, где пиксель.**
///    Не доставляется. Диалог открыт, строка `day-gateway` видна (снимок
///    `10-диалог-до-тапа`), координата взята по ней — после тапа диалог
///    закрыт, а файл не выбран (снимок `11-после-тапа`). Событие ушло
///    в процесс приложения, тот закрыл лист.
///
/// Третий способ — клик по окну Симулятора средствами macOS, мимо XCTest, —
/// упирается не в код, а в разрешение «Универсальный доступ» для `osascript`
/// (`System Events` отвечает `-25211`). Выдаётся руками в настройках, поэтому
/// в прогоне его нет.
///
/// Практический вывод записан в `maestro/README.md`: читать диалог умеет
/// Maestro, выбирать файл — только человек. Для прогонов по экранам есть
/// отладочный ключ `demoScenario`.
///
/// Тест ничего не утверждает про выбор файла — он **измеряет** и оставляет
/// снимки. Включается отдельно:
///
/// ```bash
/// TEST_RUNNER_RECON_PICKER_PROBE=1 xcodebuild test -project Recon.xcodeproj \
///   -scheme Recon -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
///   -only-testing:ReconUITests/PickerDriveProbeUITests
/// ```
final class PickerDriveProbeUITests: XCTestCase {

    func testTapInsidePickerDoesNotReachIt() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["RECON_PICKER_PROBE"] != nil,
            "разведочный прогон; включить — TEST_RUNNER_RECON_PICKER_PROBE=1"
        )
        continueAfterFailure = true

        let app = XCUIApplication()
        app.launch()

        let choose = app.buttons["Выбрать файл"].firstMatch
        XCTAssertTrue(choose.waitForExistence(timeout: 10), "нет кнопки выбора файла")
        choose.tap()
        Thread.sleep(forTimeInterval: 4)
        add(screenshot(name: "10-диалог-до-тапа"))

        // Координата строки «day-gateway» в списке диалога: снята с прогона.
        let point = app.coordinate(withNormalizedOffset: CGVector(dx: 0.37, dy: 0.55))
        point.tap()
        Thread.sleep(forTimeInterval: 4)
        add(screenshot(name: "11-после-тапа-по-координате"))

        // Проверяется не «выбралось», а то, что граница на месте: если файл
        // вдруг выберется — значит, iOS изменилась и вывод в документации
        // устарел. Тогда этот тест обязан упасть и заставить переписать
        // maestro/README.md и REPORT.md.
        let selected = app.staticTexts["day-gateway.csv"].waitForExistence(timeout: 5)
        if selected {
            XCTFail(
                "тап по координате ВЫБРАЛ файл — граница процессов больше не мешает. "
                + "Переписать вывод в maestro/README.md, REPORT.md и sessions/STATE.md"
            )
        } else {
            print("=====ГРАНИЦА НА МЕСТЕ: тап закрыл диалог, файл не выбран=====")
        }
    }

    private func screenshot(name: String) -> XCTAttachment {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        return shot
    }
}
