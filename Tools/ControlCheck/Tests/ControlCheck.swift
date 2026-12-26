import XCTest

/// Ставит кнопки CloudPlayer в Пункт управления симулятора и нажимает их так же, как человек.
/// Снимки складывает в папку из `SHOTS`, что видит на экране — туда же, в `controls.txt`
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
        // Плеер стоял на паузе: если музыка пошла, в приложении теперь кнопка «Пауза»
        XCUIDevice.shared.press(.home)
        sleep(1)
        app.activate()
        let plays = app.buttons["Пауза"].waitForExistence(timeout: 10)
        shot("control-playing")
        report("музыка пошла, пока приложение было закрыто: \(plays)")
        XCTAssertTrue(plays, "нажатие в Пункте управления музыку не включило")

        // Кнопка, которая открывает приложение
        openControlCenter()
        press("Узнать песню")
        let opened = app.wait(for: .runningForeground, timeout: 20)
        sleep(4)
        shot("control-shazam")
        let title = app.navigationBars["Shazam"].exists
        report("после «Узнать песню» приложение открылось: \(opened), экран Shazam: \(title)")
        XCTAssertTrue(opened && title, "Shazam не открылся")
        list("shazam", in: app)

        overSheet()
    }

    /// На вкладке открыт её собственный лист, а Shazam нажимают в Пункте управления: кнопка закрывает лист,
    /// показывает Shazam, а лист потом должен открываться как обычно
    private func overSheet() {
        tap("Закрыть")
        tap("Ассистент")
        tap("Память")
        guard app.navigationBars["Память"].waitForExistence(timeout: 6) else {
            shot("control-sheet")
            XCTFail("«Память» не открылась")
            return
        }
        openControlCenter()
        press("Узнать песню")
        let shazam = app.navigationBars["Shazam"].waitForExistence(timeout: 12)
        sleep(2)
        shot("control-shazam-over-sheet")
        report("поверх «Памяти» открылся Shazam: \(shazam), «Память» закрыта: \(!app.navigationBars["Память"].exists)")
        tap("Закрыть")
        tap("Память")
        let again = app.navigationBars["Память"].waitForExistence(timeout: 6)
        shot("control-sheet-again")
        report("«Память» открылась снова: \(again)")
        XCTAssertTrue(shazam && again, "лист и Shazam мешают друг другу")
    }

    private func tap(_ label: String) {
        let button = app.buttons[label].firstMatch
        guard button.waitForExistence(timeout: 6) else {
            report("в приложении нет кнопки «\(label)»")
            return
        }
        button.tap()
        sleep(2)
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
        // Долгое касание пустого места под кнопками включает правку, «+» в левом верхнем углу делает то же
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.83)).press(forDuration: 1.6)
        sleep(2)
        let gallery = element("Add a Control")
        if !gallery.waitForExistence(timeout: 3) {
            shot("control-not-editing")
            springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.06)).tap()
            sleep(2)
        }
        shot("control-edit")
        guard gallery.waitForExistence(timeout: 4) else {
            list("edit")
            XCTFail("нет кнопки «Add a Control»")
            return
        }
        gallery.tap()
        sleep(3)
        shot("control-gallery-open")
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

    private let folder = ProcessInfo.processInfo.environment["SHOTS"].map { URL(fileURLWithPath: $0) }
    private var lines: [String] = []

    private func shot(_ name: String) {
        guard let url = folder?.appendingPathComponent(name + ".png") else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
    }

    /// Всё, у чего на экране есть подпись
    private func list(_ name: String, in root: XCUIApplication? = nil) {
        let lines = (root ?? springboard).debugDescription.components(separatedBy: "\n").filter { $0.contains("label: '") || $0.contains("identifier: '") }
        for line in lines.prefix(160) { report("[\(name)] " + line.trimmingCharacters(in: .whitespaces)) }
    }

    private func report(_ text: String) {
        lines.append("CONTROL \(text)")
        guard let url = folder?.appendingPathComponent("controls.txt") else { return }
        try? lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }
}
