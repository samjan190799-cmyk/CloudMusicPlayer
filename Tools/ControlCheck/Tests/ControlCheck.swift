import XCTest

/// Ставит кнопки CloudPlayer в Пункт управления симулятора и нажимает их так же, как человек.
/// Снимки складывает в папку из `SHOTS`, что видит на экране — в журнал строками `CONTROL …`
final class ControlCheck: XCTestCase {
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private let app = XCUIApplication(bundleIdentifier: "com.samvel.cloudmusicplayer.V7J345DY58")

    func testControls() {
        continueAfterFailure = true
        // Приложение с данными фототура: шесть песен, плеер на паузе
        app.launchArguments = ["-ScreenshotTour", "seed"]
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 60), "приложение не открылось")
        sleep(25)
        shot("control-app")

        add("Узнать песню")
        add("Играть / Пауза")
        openControlCenter()
        shot("control-center")
        list("center")

        // Кнопка, которая работает в фоне: приложение остаётся закрытым, а музыка идёт
        press("Играть / Пауза")
        sleep(6)
        shot("control-played")
        list("played")
        report("после «Играть / Пауза» приложение на экране: \(app.state == .runningForeground)")

        // Кнопка, которая открывает приложение
        press("Узнать песню")
        let opened = app.wait(for: .runningForeground, timeout: 20)
        sleep(4)
        shot("control-shazam")
        let title = app.navigationBars["Shazam"].exists
        report("после «Узнать песню» приложение открылось: \(opened), экран Shazam: \(title)")
        XCTAssertTrue(opened && title, "Shazam не открылся")
        list("shazam", in: app)
    }

    // MARK: Пункт управления

    private func openControlCenter() {
        XCUIDevice.shared.press(.home)
        sleep(2)
        let top = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.005))
        let down = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.6))
        top.press(forDuration: 0.05, thenDragTo: down)
        sleep(3)
    }

    private func add(_ title: String) {
        openControlCenter()
        // Пустое место под кнопками: долгое касание включает правку
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.83)).press(forDuration: 1.6)
        sleep(2)
        shot("control-edit")
        let gallery = element("Add a Control")
        guard gallery.waitForExistence(timeout: 6) else {
            list("edit")
            XCTFail("нет кнопки «Add a Control»")
            return
        }
        gallery.tap()
        sleep(3)
        let search = springboard.searchFields.firstMatch
        if search.waitForExistence(timeout: 6) {
            search.tap()
            search.typeText("CloudPlayer")
            sleep(3)
        }
        shot("control-gallery")
        let control = element(title)
        guard control.waitForExistence(timeout: 10) else {
            list("gallery")
            XCTFail("в списке нет «\(title)»")
            return
        }
        report("в списке есть «\(title)»")
        control.tap()
        sleep(3)
        shot("control-added")
        XCUIDevice.shared.press(.home)
        sleep(2)
    }

    private func press(_ title: String) {
        let control = element(title)
        guard control.waitForExistence(timeout: 6) else {
            list("press")
            XCTFail("в Пункте управления нет «\(title)»")
            return
        }
        control.tap()
        report("нажато «\(title)»")
    }

    private func element(_ text: String) -> XCUIElement {
        springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", text)).firstMatch
    }

    // MARK: Отчёт

    private func shot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["SHOTS"] else { return }
        let url = URL(fileURLWithPath: folder).appendingPathComponent(name + ".png")
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
    }

    /// Всё, у чего на экране есть подпись
    private func list(_ name: String, in root: XCUIApplication? = nil) {
        let lines = (root ?? springboard).debugDescription.components(separatedBy: "\n").filter { $0.contains("label: '") || $0.contains("identifier: '") }
        for line in lines.prefix(160) { report("[\(name)] " + line.trimmingCharacters(in: .whitespaces)) }
    }

    private func report(_ text: String) {
        print("CONTROL \(text)")
    }
}
