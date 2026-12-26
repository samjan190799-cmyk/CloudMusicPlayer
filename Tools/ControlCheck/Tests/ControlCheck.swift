import XCTest

/// Ставит на симулятор виджет и кнопки CloudPlayer и нажимает их так же, как человек. Shazam и музыка должны включаться,
/// не открывая приложение. Снимки складывает в папку из `SHOTS`, туда же, в `controls.txt`, — что происходило.
/// Пока идёт «съёмка» (`film`), кадры один за другим делает `frames.py`: по ним видно анимации
final class ControlCheck: XCTestCase {
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private let app = XCUIApplication(bundleIdentifier: "com.samvel.cloudmusicplayer.V7J345DY58")

    func testControls() {
        continueAfterFailure = true
        // Приложение с данными фототура: шесть песен, плеер на паузе, Shazam «находит» всегда один и тот же ролик
        app.launchArguments = ["-ScreenshotTour", "seed"]
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 60), "приложение не открылось")
        pause(25)
        shot("app")

        widget()
        card()
        controlCenter()
        wave()
        overSheet()
        coldStart()
        styles()
        lockWidget()
    }

    // MARK: Виджет

    private func widget() {
        addWidget()
        showWidget()
        shot("widget-paused")
        list("widget")

        // Музыку включает приложение, а оно остаётся закрытым
        film("widget-play", seconds: 7) { pressWidget("Играть", at: CGVector(dx: 0.7, dy: 0.65)) }
        shot("widget-playing")
        let plays = exact("Пауза").waitForExistence(timeout: 8)
        report("виджет: музыка пошла — \(plays), приложение на экране — \(isAppOpen)")
        XCTAssertTrue(plays && !isAppOpen, "нажатие на виджет музыку не включило или открыло приложение")

        pressWidget("Убрать из избранного", at: CGVector(dx: 0.91, dy: 0.65))
        pause(3)
        shot("widget-unliked")
        report("виджет: ♥ снято — \(exact("Нравится").exists)")
        film("widget-next", seconds: 6) { pressWidget("Следующая песня", at: CGVector(dx: 0.81, dy: 0.65)) }
        shot("widget-next")
        list("widget-next")
    }

    /// Экран «Домой» бывает тёмным, прозрачным и окрашенным: от цветов виджета тогда мало что остаётся
    private func styles() {
        showWidget()
        editHome()
        let customize = springboard.buttons["Customize"].firstMatch
        guard customize.waitForExistence(timeout: 4) else {
            shot("style-no-menu")
            list("style")
            return
        }
        customize.tap()
        pause(3)
        shot("style-sheet")
        list("style")
        for style in ["Dark", "Clear", "Tinted", "Default"] {
            tap(style)
            pause(2.5)
            shot("style-" + style.lowercased())
        }
        home()
    }

    /// Плеер под часами на экране блокировки. Нужен только снимок, поэтому неудача проверку не срывает
    private func lockWidget() {
        lock()
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 1.5)
        pause(3)
        shot("lockwidget-gallery")
        for step in ["Customize", "Lock Screen", "Add Widget", "CloudPlayer", "Плеер"] {
            // В списке программ до CloudPlayer бывает нужно долистать
            for _ in 0..<4 where step == "CloudPlayer" && !element(step).isHittable {
                let start = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.88))
                start.press(forDuration: 0.05, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.66)))
                pause(1.5)
            }
            let next = element(step)
            guard next.waitForExistence(timeout: 5) else {
                report("экран блокировки: нет «\(step)»")
                shot("lockwidget-stuck")
                list("lockwidget")
                return
            }
            next.tap()
            pause(2.5)
            shot("lockwidget-" + (step == "Плеер" ? "added" : step == "CloudPlayer" ? "choice" : step.lowercased().replacingOccurrences(of: " ", with: "-")))
        }
        list("lockwidget")
    }

    /// Долгое касание пустого места экрана «Домой» включает правку, а «Edit» открывает меню
    private func editHome() {
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.74)).press(forDuration: 2)
        pause(2)
        let edit = springboard.buttons["Edit"].firstMatch
        if edit.waitForExistence(timeout: 4) {
            edit.tap()
            pause(1.5)
        }
    }

    private func addWidget() {
        home()
        editHome()
        shot("widget-edit")
        let add = springboard.buttons["Add Widget"].firstMatch
        guard add.waitForExistence(timeout: 4) else {
            shot("widget-no-menu")
            list("edit")
            XCTFail("нет «Add Widget»")
            return
        }
        add.tap()
        pause(4)
        let search = springboard.searchFields.firstMatch
        guard search.waitForExistence(timeout: 8) else {
            shot("widget-no-search")
            list("gallery")
            XCTFail("в списке виджетов нет поиска")
            return
        }
        search.tap()
        search.typeText("CloudPlayer")
        pause(3)
        shot("widget-search")
        list("widget-search")
        // То же слово стоит в самом поиске и в подсказках клавиатуры, а строка списка — между ними
        let named = springboard.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH[c] 'CloudPlayer'")).allElementsBoundByIndex
        let screen = springboard.frame.height
        guard let row = named.last(where: { $0.elementType != .searchField && $0.frame.minY > search.frame.maxY && $0.frame.maxY < screen * 0.62 && $0.isHittable }) else {
            XCTFail("в списке виджетов нет CloudPlayer")
            return
        }
        row.tap()
        pause(4)
        // Размеры листаются вбок: маленький, средний, большой
        shot("widget-gallery-small")
        list("widget-gallery")
        swipe(from: 0.85, to: 0.15)
        shot("widget-gallery-medium")
        swipe(from: 0.85, to: 0.15)
        shot("widget-gallery-large")
        swipe(from: 0.15, to: 0.85)
        let put = springboard.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Add Widget'")).allElementsBoundByIndex.last { $0.isHittable }
        guard let put = put else {
            list("widget-add")
            XCTFail("у виджета нет «Add Widget»")
            return
        }
        put.tap()
        pause(3)
        shot("widget-added")
        home()
    }

    /// Виджет на экране. У того, что на другой странице, места нет — одни нули
    private var placed: XCUIElement? {
        springboard.icons.matching(NSPredicate(format: "label CONTAINS[c] 'CloudPlayer'")).allElementsBoundByIndex.first { $0.frame.width > 200 }
    }

    /// Виджет встаёт на ту страницу экрана «Домой», где значок приложения, а кнопка «Домой» возвращает на первую
    private func showWidget() {
        home()
        for _ in 0..<3 where placed == nil {
            swipe(from: 0.9, to: 0.1, at: 0.68)
        }
        if placed == nil {
            shot("widget-lost")
            list("widget-lost")
        }
    }

    /// По подписи, а если до кнопок внутри виджета не добраться, — по месту на среднем виджете
    private func pressWidget(_ label: String, at place: CGVector) {
        let button = exact(label)
        if button.waitForExistence(timeout: 3) {
            button.tap()
            report("виджет: нажато «\(label)»")
            return
        }
        guard let widget = placed else {
            report("виджет: нет ни «\(label)», ни самого виджета")
            XCTFail("виджета на экране нет")
            return
        }
        widget.coordinate(withNormalizedOffset: place).tap()
        report("виджет: «\(label)» по подписи не нашлось, нажато место \(place) в \(widget.frame)")
    }

    private func swipe(from: Double, to: Double, at height: Double = 0.45) {
        let start = springboard.coordinate(withNormalizedOffset: CGVector(dx: from, dy: height))
        start.press(forDuration: 0.05, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: to, dy: height)))
        pause(2)
    }

    // MARK: Карточка Shazam

    private func card() {
        // Dynamic Island: раскрывается, сворачивается, через 9 с песня «нашлась», и он раскрывается снова
        film("island", seconds: 17) {
            pressWidget("Узнать песню", at: CGVector(dx: 0.89, dy: 0.18))
            pause(0.8)
            shot("island-listening")
            list("island")
            report("Shazam с виджета: приложение на экране — \(isAppOpen)")
            XCTAssertFalse(isAppOpen, "Shazam открыл приложение")
        }
        shot("island-found-compact")
        expandIsland()
        shot("island-found")
        list("island-found")
        tap("Нравится")
        pause(3)
        shot("island-liked")
        report("карточка: ♥ горит — \(isOn("Нравится"))")

        lock()
        shot("lock-found")
        list("lock")
        let allow = springboard.buttons["Allow"].firstMatch
        if allow.exists {
            allow.tap()
            pause(1.5)
            shot("lock-allowed")
        }
        film("lock", seconds: 14) { tap("Ещё раз") }
        shot("lock-found-again")
        film("lock-play", seconds: 14) { tap("Слушать") }
        shot("lock-playing")
        list("lock-playing")
        report("карточка: «Слушать» — приложение на экране: \(isAppOpen)")
        home()
        showWidget()
        shot("widget-found-song")
        list("widget-found-song")
        report("виджет: играет найденная песня — \(element("Big Buck Bunny").exists)")
    }

    /// Долгое касание раскрывает Dynamic Island
    private func expandIsland() {
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.035)).press(forDuration: 1.2)
        pause(1)
    }

    private func isOn(_ label: String) -> Bool {
        let button = exact(label)
        // Спросить о том, чего нет, — значит оборвать всю проверку
        guard button.exists else { return false }
        let value = button.value
        return (value as? String) == "1" || (value as? Int) == 1
    }

    /// Блокирует iPhone и снова зажигает экран
    private func lock() {
        let button = NSSelectorFromString("pressLockButton")
        guard XCUIDevice.shared.responds(to: button) else {
            report("симулятор не заблокировать")
            return
        }
        XCUIDevice.shared.perform(button)
        pause(2)
        XCUIDevice.shared.perform(button)
        pause(2)
    }

    // MARK: Пункт управления

    private func controlCenter() {
        add("Узнать песню")
        add("Играть / Пауза")
        openControlCenter()
        shot("control-center")
        list("center")
        // Музыка играет с карточки Shazam: кнопка ставит её на паузу, и виджет это знает
        press("Играть / Пауза")
        pause(4)
        shot("control-paused")
        home()
        showWidget()
        let paused = exact("Играть").waitForExistence(timeout: 8)
        shot("widget-paused-from-center")
        report("Пункт управления: музыка на паузе — \(paused), приложение на экране — \(isAppOpen)")
        XCTAssertTrue(paused, "нажатие в Пункте управления до плеера не дошло")

        openControlCenter()
        film("control-shazam", seconds: 6) {
            press("Узнать песню")
            pause(2)
            shot("control-shazam")
        }
        report("Shazam из Пункта управления: приложение на экране — \(isAppOpen)")
        XCTAssertFalse(isAppOpen, "Shazam открыл приложение")
        home()
        expandIsland()
        shot("island-cancel")
        tap("Отмена")
        pause(2)
        shot("island-cancelled")
        report("«Отмена»: карточки нет — \(!exact("Отмена").exists)")
    }

    /// Пункт управления открыт поверх приложения, а на вкладке — её собственный лист: Shazam закрывает этот лист
    /// и показывает свой, а прошлый потом должен открываться как обычно
    private func overSheet() {
        app.activate()
        pause(2)
        tap("Ассистент", in: app)
        tap("Память", in: app)
        guard app.navigationBars["Память"].waitForExistence(timeout: 6) else {
            shot("sheet")
            XCTFail("«Память» не открылась")
            return
        }
        pullControlCenter()
        press("Узнать песню")
        pause(1)
        home()
        if !isAppOpen { app.activate() }
        let shazam = app.navigationBars["Shazam"].waitForExistence(timeout: 12)
        pause(1)
        shot("sheet-shazam")
        report("поверх «Памяти» открылся Shazam: \(shazam), «Память» закрыта: \(!app.navigationBars["Память"].exists)")
        pause(10)
        shot("sheet-shazam-found")
        tap("Закрыть", in: app)
        tap("Память", in: app)
        let again = app.navigationBars["Память"].waitForExistence(timeout: 6)
        shot("sheet-again")
        report("«Память» открылась снова: \(again)")
        XCTAssertTrue(shazam && again, "лист и Shazam мешают друг другу")
    }

    private func openControlCenter() {
        home()
        pullControlCenter()
    }

    private func pullControlCenter() {
        let top = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.005))
        let down = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.6))
        top.press(forDuration: 0.05, thenDragTo: down)
        pause(3)
    }

    private func add(_ title: String) {
        openControlCenter()
        // Долгое касание пустого места под кнопками включает правку, «+» в левом верхнем углу делает то же
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.83)).press(forDuration: 1.6)
        pause(2)
        let gallery = element("Add a Control")
        if !gallery.waitForExistence(timeout: 3) {
            shot("control-not-editing")
            springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.06)).tap()
            pause(2)
        }
        guard gallery.waitForExistence(timeout: 4) else {
            shot("control-edit")
            list("edit")
            XCTFail("нет кнопки «Add a Control»")
            return
        }
        gallery.tap()
        pause(3)
        let search = springboard.searchFields.firstMatch
        if search.waitForExistence(timeout: 6) {
            search.tap()
            search.typeText("CloudPlayer")
            pause(3)
        }
        shot("control-gallery")
        let control = element(title)
        guard control.waitForExistence(timeout: 10) else {
            list("gallery")
            XCTFail("в списке нет «\(title)»")
            return
        }
        control.tap()
        pause(3)
        home()
    }

    private func press(_ title: String) {
        let control = element(title)
        guard control.waitForExistence(timeout: 6) else {
            shot("control-missing")
            list("press")
            XCTFail("в Пункте управления нет «\(title)»")
            return
        }
        control.tap()
        report("нажато «\(title)»")
    }

    /// Кнопка Shazam на самом виджете: пока слушает — на ней волна, второе нажатие отменяет
    private func wave() {
        showWidget()
        film("widget-shazam", seconds: 5) {
            pressWidget("Узнать песню", at: CGVector(dx: 0.89, dy: 0.18))
            pause(2)
            shot("widget-listening")
        }
        let listens = exact("Не слушать").exists
        pressWidget("Не слушать", at: CGVector(dx: 0.89, dy: 0.18))
        pause(3)
        shot("widget-cancelled")
        let idle = exact("Узнать песню").exists
        report("виджет: слушает — \(listens), после второго нажатия обычная кнопка — \(idle), карточки нет — \(!exact("Отмена").exists)")
        XCTAssertTrue(listens && idle && !isAppOpen, "кнопка Shazam на виджете не показывает, что слушает, или не отменяет")
    }

    /// Приложение закрыто совсем, как бывает чаще всего: iOS запускает его сама и на экран не выводит
    private func coldStart() {
        app.terminate()
        showWidget()
        var listens = false
        film("cold-shazam", seconds: 14) {
            pressWidget("Узнать песню", at: CGVector(dx: 0.89, dy: 0.18))
            listens = exact("Не слушать").waitForExistence(timeout: 8)
            shot("cold-listening")
        }
        expandIsland()
        shot("cold-found")
        // Название песни может стоять и на виджете, а эти слова — только на карточке
        let found = element("Найдено Shazam").exists || exact("Слушать").exists
        report("закрытое приложение: Shazam слушает — \(listens), нашёл — \(found), приложение на экране — \(isAppOpen)")
        XCTAssertTrue(listens && found && !isAppOpen, "закрытое приложение: Shazam не слушает или открыл его")

        app.terminate()
        showWidget()
        pressWidget("Играть", at: CGVector(dx: 0.7, dy: 0.65))
        let plays = exact("Пауза").waitForExistence(timeout: 20)
        shot("cold-playing")
        report("закрытое приложение: музыка пошла — \(plays), приложение на экране — \(isAppOpen)")
        XCTAssertTrue(plays && !isAppOpen, "закрытое приложение: музыка не включилась или открылось оно само")
    }

    // MARK: Мелочи

    private var isAppOpen: Bool { app.state == .runningForeground }

    private func home() {
        XCUIDevice.shared.press(.home)
        pause(2)
    }

    private func tap(_ label: String, in root: XCUIApplication? = nil) {
        let button = exact(label, in: root)
        guard button.waitForExistence(timeout: 6) else {
            report("нет кнопки «\(label)»")
            list("no-button", in: root)
            return
        }
        button.tap()
        report("нажато «\(label)»")
        pause(root == nil ? 0.5 : 2)
    }

    private func element(_ text: String) -> XCUIElement {
        springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", text)).firstMatch
    }

    private func exact(_ label: String, in root: XCUIApplication? = nil) -> XCUIElement {
        if let root = root { return root.buttons[label].firstMatch }
        return springboard.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    private func pause(_ seconds: Double) {
        Thread.sleep(forTimeInterval: seconds)
    }

    // MARK: Отчёт

    private let folder = ProcessInfo.processInfo.environment["SHOTS"].map { URL(fileURLWithPath: $0) }
    private let started = Date()
    private var lines: [String] = []

    private func shot(_ name: String) {
        guard let url = folder?.appendingPathComponent(name + ".png") else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
        report("снимок \(name)")
    }

    /// Пока лежит файл `film.txt`, `frames.py` снимает кадры подряд и складывает их в один снимок с этим именем
    private func film(_ name: String, seconds: Double, _ work: () -> Void) {
        let mark = folder?.appendingPathComponent("film.txt")
        try? mark.map { try name.write(to: $0, atomically: true, encoding: .utf8) }
        report("съёмка \(name)")
        let end = Date() + seconds
        pause(0.4)
        work()
        pause(max(end.timeIntervalSinceNow, 0.5))
        try? mark.map { try FileManager.default.removeItem(at: $0) }
        report("съёмка \(name) закончена")
    }

    /// Всё, у чего на экране есть подпись
    private func list(_ name: String, in root: XCUIApplication? = nil) {
        let lines = (root ?? springboard).debugDescription.components(separatedBy: "\n").filter { $0.contains("label: '") || $0.contains("identifier: '") }
        for line in lines.prefix(120) { report("[\(name)] " + line.trimmingCharacters(in: .whitespaces)) }
    }

    /// Слева — секунда проверки: видно, где симулятор задумался
    private func report(_ text: String) {
        lines.append(String(format: "CONTROL %5.1f  ", Date().timeIntervalSince(started)) + text)
        guard let url = folder?.appendingPathComponent("controls.txt") else { return }
        try? lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }
}
