import XCTest

/// Ставит на симулятор виджет и кнопки CloudPlayer и нажимает их так же, как человек. Shazam и музыка должны включаться,
/// не открывая приложение. Снимки складывает в папку из `SHOTS`, туда же, в `controls.txt`, — что происходило.
/// Пока идёт «съёмка» (`film`), кадры один за другим делает `frames.py`: по ним видно анимации.
///
/// Mac на GitHub бывает в несколько раз медленнее iPhone, поэтому появления ждём долго, а спрашиваем о нём редко (`wait`):
/// пока SpringBoard перечисляет, что у него на экране, он ничего не рисует. Части проверки идут на разных Mac
final class ControlCheck: XCTestCase {
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private let app = XCUIApplication(bundleIdentifier: "com.samvel.cloudmusicplayer.V7J345DY58")

    /// Приложение открывали, теперь оно в фоне: виджет, карточка Shazam, Пункт управления
    func testCard() {
        start()
        widget()
        card()
        controlCenter()
        wave()
        lockWidget()
    }

    /// Играет наша же музыка, и нажимают Shazam. В симуляторе с iOS 26.2 такое нажатие дошло до приложения только через
    /// минуту-две, когда iPhone заблокировали, а с музыкой на паузе доходило за секунды. Что в это время делает iOS,
    /// рассказывает `story.py`
    func testMusic() {
        start()
        add("Узнать песню")
        overMusic("виджет", name: "widget") { pressShazam() }
        overMusic("Пункт управления", name: "center") {
            openControlCenter()
            press("Узнать песню")
            pause(2)
            shot("music-center")
            home()
        }
    }

    /// Приложение закрыто, не получило микрофон или само на экране
    func testLaunch() {
        start()
        coldStart()
        again()
        overSheet()
        styles()
    }

    private func start() {
        continueAfterFailure = true
        // По этому времени `controls.txt` сходится с журналом приложения и записями iOS (`story.py`)
        let clock = DateFormatter()
        clock.dateFormat = "HH:mm:ss"
        report("начало в \(clock.string(from: started))")
        // Приложение с данными фототура: шесть песен, плеер на паузе, Shazam «находит» всегда один и тот же ролик
        app.launchArguments = ["-ScreenshotTour", "seed"]
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 60), "приложение не открылось")
        pause(25)
        shot("app")
        addWidget()
        showWidget()
    }

    // MARK: Виджет

    private func widget() {
        shot("widget-paused")
        list("widget")

        // Музыку включает приложение, а оно остаётся закрытым
        film("widget-play", seconds: 7) { pressWidget("Играть", at: Place.play) }
        let plays = wait { exact("Пауза").exists }
        shot("widget-playing")
        report("виджет: музыка пошла — \(plays), приложение на экране — \(isAppOpen)")
        XCTAssertTrue(plays && !isAppOpen, "нажатие на виджет музыку не включило или открыло приложение")

        pressWidget("Убрать из избранного", at: Place.heart)
        let unliked = wait { exact("Нравится").exists }
        shot("widget-unliked")
        report("виджет: ♥ снято — \(unliked)")
        film("widget-next", seconds: 6) { pressWidget("Следующая песня", at: Place.next) }
        shot("widget-next")
        list("widget-next")
        // Shazam дальше нажимаем в тишине, а при своей музыке — в `testMusic`
        pressWidget("Пауза", at: Place.play)
        let pauses = wait { exact("Играть").exists }
        report("виджет: музыка на паузе — \(pauses)")
        XCTAssertTrue(pauses, "нажатие на виджет музыку не остановило")
    }

    /// Места на среднем виджете — на случай, если до кнопок внутри не добраться по подписи
    private enum Place {
        static let play = CGVector(dx: 0.7, dy: 0.65), next = CGVector(dx: 0.81, dy: 0.65), heart = CGVector(dx: 0.91, dy: 0.65)
        static let shazam = CGVector(dx: 0.89, dy: 0.18)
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
            // Новая iOS открывает правку сразу, не спрашивая, какой экран менять, а «Add Widgets» на нём без подписи
            if step == "Lock Screen", !element(step).waitForExistence(timeout: 6) { continue }
            if step == "Add Widget", !element(step).waitForExistence(timeout: 4) {
                if #available(iOS 26.0, *) { touch(0.5, 0.79) } else { touch(0.5, 0.31) }
                pause(3)
                shot("lockwidget-add")
                continue
            }
            // В списке программ до CloudPlayer бывает нужно долистать
            for _ in 0..<4 where step == "CloudPlayer" && !element(step).isHittable {
                let start = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.88))
                start.press(forDuration: 0.05, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.66)))
                pause(1.5)
            }
            let next = element(step)
            guard next.waitForExistence(timeout: 10) else {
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
        guard wait(8, until: { searchField != nil }), let search = searchField else {
            shot("widget-no-search")
            list("gallery")
            XCTFail("в списке виджетов нет поиска")
            return
        }
        type("CloudPlayer", in: search)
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

    /// Поле поиска, которое сейчас на экране: у библиотеки приложений своё, за правым краем
    private var searchField: XCUIElement? {
        springboard.searchFields.allElementsBoundByIndex.first { $0.isHittable }
    }

    /// Клавиатура выезжает не сразу, а iOS 18 подменяет при этом и само поле: набираем там, где курсор
    private func type(_ text: String, in field: XCUIElement) {
        field.tap()
        if !springboard.keyboards.firstMatch.waitForExistence(timeout: 8) {
            searchField?.tap()
            pause(3)
        }
        springboard.typeText(text)
        pause(3)
    }

    /// Виджет на экране. У того, что на другой странице, места нет — одни нули, а в iOS 27 оно за краем
    private var placed: XCUIElement? {
        let screen = springboard.frame
        return springboard.icons.matching(NSPredicate(format: "label CONTAINS[c] 'CloudPlayer'")).allElementsBoundByIndex
            .first { $0.frame.width > 200 && screen.contains($0.frame) }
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
            pressed = Date()
            report("виджет: нажато «\(label)»")
            return
        }
        guard let widget = placed else {
            report("виджет: нет ни «\(label)», ни самого виджета")
            XCTFail("виджета на экране нет")
            return
        }
        widget.coordinate(withNormalizedOffset: place).tap()
        pressed = Date()
        report("виджет: «\(label)» по подписи не нашлось, нажато место \(place) в \(widget.frame)")
    }

    private func swipe(from: Double, to: Double, at height: Double = 0.45) {
        let start = springboard.coordinate(withNormalizedOffset: CGVector(dx: from, dy: height))
        start.press(forDuration: 0.05, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: to, dy: height)))
        pause(2)
    }

    // MARK: Карточка Shazam

    private func card() {
        // Dynamic Island: раскрывается, сворачивается, через 12 с песня «нашлась», и он раскрывается снова
        film("island", seconds: 15) { pressShazam() }
        report("Shazam с виджета: приложение на экране — \(isAppOpen)")
        XCTAssertFalse(isAppOpen, "Shazam открыл приложение")
        let isFound = waitForSong()
        shot("island-found")
        heart?.tap()
        let isLiked = wait(20) { heart.map(isOn) ?? false }
        shot("island-liked")
        list("island-liked")
        report("карточка: песня — \(isFound), ♥ горит — \(isLiked)")
        XCTAssertTrue(isFound, "на карточке нет песни")

        lock()
        shot("lock-found")
        list("lock")
        // Первую карточку на экране блокировки iOS просит разрешить
        let allow = springboard.buttons["Allow"].firstMatch
        if allow.exists {
            allow.tap()
            pause(2)
            shot("lock-allowed")
        }
        tap("Ещё раз")
        let isAgain = wait(20) { element("Слушаю").exists }
        film("lock", seconds: 5) {}
        shot("lock-listening")
        let isFoundAgain = wait { exact("Слушать").exists }
        shot("lock-found-again")
        tap("Слушать")
        pause(8)
        shot("lock-playing")
        list("lock-playing")
        report("экран блокировки: «Ещё раз» слушает — \(isAgain), нашёл — \(isFoundAgain), после «Слушать» приложение на экране — \(isAppOpen)")
        home()
        showWidget()
        let isPlaying = wait { element("Big Buck Bunny").exists }
        shot("widget-found-song")
        report("виджет: играет найденная песня — \(isPlaying)")
    }

    private func pressShazam() {
        pressWidget("Узнать песню", at: Place.shazam)
    }

    /// Волна на кнопке загорается сразу, а называться иначе кнопка начинает, когда об этом сказало приложение
    private var isListening: Bool { exact("Не слушать").exists || element("Слушаю").exists }

    private func waitForSong() -> Bool { onCard { exact("Слушать").exists } }

    /// Дождаться чего-то на карточке. Dynamic Island вскоре сворачивается — тогда раскрываем его сами
    private func onCard(_ seconds: Double = 40, _ isThere: () -> Bool) -> Bool {
        wait(seconds) {
            if isThere() { return true }
            expandIsland()
            return isThere()
        }
    }

    /// Музыка играет — нажимаем Shazam и ждём, ничего не трогая. Приложение получило нажатие, если кнопка на виджете
    /// переименовалась или на карточке уже песня
    private func overMusic(_ place: String, name: String, _ press: () -> Void) {
        showWidget()
        if !exact("Пауза").exists { pressWidget("Играть", at: Place.play) }
        let plays = wait { exact("Пауза").exists }
        shot("music-\(name)-playing")
        let isHere = { self.isListening || self.exact("Слушать").exists }
        var hears = false
        var after = 0
        film("island-music-\(name)", seconds: 8) {
            press()
            hears = wait(45, until: isHere)
            after = Int(Date().timeIntervalSince(pressed))
        }
        report("играет музыка — \(plays), Shazam (\(place)): \(hears ? "слушает через \(after) с" : "за 45 с не дошло"), приложение на экране — \(isAppOpen)")
        shot("music-\(name)-listening")
        XCTAssertTrue(plays && hears && !isAppOpen, "\(place): пока играет своя музыка, Shazam не слушает или открыл приложение")
        if !hears {
            lock()
            hears = wait(30, until: isHere)
            shot("music-\(name)-locked")
            report("после блокировки: \(hears ? "слушает через \(Int(Date().timeIntervalSince(pressed))) с" : "тоже нет")")
            home()
        }
        let isFound = waitForSong()
        shot("music-\(name)-found")
        showWidget()
        let isBack = wait { exact("Пауза").exists }
        report("нашёл — \(isFound), своя музыка играет дальше — \(isBack)")
    }

    /// ♥ на карточке. Такой же есть на виджете, но Dynamic Island — выше него
    private var heart: XCUIElement? {
        springboard.switches.matching(NSPredicate(format: "label == %@ OR label == %@", "Нравится", "Убрать из избранного"))
            .allElementsBoundByIndex.first { $0.frame.midY < 100 }
    }

    /// Долгое касание раскрывает Dynamic Island
    private func expandIsland() {
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.035)).press(forDuration: 1.2)
        pause(1)
    }

    private func isOn(_ button: XCUIElement) -> Bool {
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
        pause(4)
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
        let paused = wait { exact("Играть").exists }
        shot("widget-paused-from-center")
        report("Пункт управления: музыка на паузе — \(paused), приложение на экране — \(isAppOpen)")
        XCTAssertTrue(paused, "нажатие в Пункте управления до плеера не дошло")

        openControlCenter()
        press("Узнать песню")
        pause(2)
        shot("control-shazam")
        report("Shazam из Пункта управления: приложение на экране — \(isAppOpen)")
        XCTAssertFalse(isAppOpen, "Shazam открыл приложение")
        home()
        expandIsland()
        let canCancel = exact("Отмена").waitForExistence(timeout: 8)
        shot("island-cancel")
        // На медленном Mac песня к этому времени уже нашлась
        guard canCancel else { return report("карточка: «Отмена» не показалась вовремя") }
        exact("Отмена").tap()
        let isGone = wait(15) { !exact("Отмена").exists }
        shot("island-cancelled")
        report("«Отмена»: карточки нет — \(isGone && !exact("Слушать").exists)")
    }

    /// Пункт управления открыт поверх приложения, а на вкладке — её собственный лист: Shazam закрывает этот лист
    /// и показывает свой, а прошлый потом должен открываться как обычно
    private func overSheet() {
        add("Узнать песню")
        // Заново: в прошлый раз на экране мог остаться открытым Shazam
        app.launchArguments = []
        app.launch()
        pause(8)
        tap("Ассистент", in: app)
        tap("Память", in: app)
        guard app.navigationBars["Память"].waitForExistence(timeout: 20) else {
            shot("sheet")
            XCTFail("«Память» не открылась")
            return
        }
        pullControlCenter()
        press("Узнать песню")
        pause(1)
        // Касание пустого места убирает Пункт управления, а под ним — приложение
        touch(0.5, 0.83)
        let sheet = app.navigationBars["Shazam"]
        if !sheet.waitForExistence(timeout: 20) {
            home()
            app.activate()
        }
        let shazam = sheet.waitForExistence(timeout: 20)
        shot("sheet-shazam")
        report("поверх «Памяти» открылся Shazam: \(shazam), «Память» закрыта: \(!app.navigationBars["Память"].exists)")
        let isFound = app.staticTexts["Big Buck Bunny"].firstMatch.waitForExistence(timeout: 30)
        shot("sheet-shazam-found")
        report("на экране Shazam песня нашлась: \(isFound)")
        tap("Закрыть", in: app)
        _ = wait(10) { !sheet.exists }
        tap("Ассистент", in: app)
        tap("Память", in: app)
        let again = app.navigationBars["Память"].waitForExistence(timeout: 20)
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
        if !gallery.waitForExistence(timeout: 5) {
            shot("control-not-editing")
            touch(0.08, 0.06)
            pause(2)
        }
        guard gallery.waitForExistence(timeout: 8) else {
            shot("control-edit")
            list("edit")
            XCTFail("нет кнопки «Add a Control»")
            return
        }
        gallery.tap()
        pause(3)
        if wait(6, until: { searchField != nil }), let search = searchField {
            type("CloudPlayer", in: search)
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
        guard control.waitForExistence(timeout: 15) else {
            shot("control-missing")
            list("press")
            XCTFail("в Пункте управления нет «\(title)»")
            return
        }
        control.tap()
        pressed = Date()
        report("нажато «\(title)»")
    }

    /// Кнопка Shazam на самом виджете: пока слушает — на ней волна, второе нажатие отменяет. Песня «находится» через 12 с,
    /// поэтому нажимаем, как только кнопка переименуется, а как загорелась волна, видно на съёмке
    private func wave() {
        showWidget()
        film("widget-shazam", seconds: 3) { pressShazam() }
        let cancel = exact("Не слушать")
        let listens = cancel.waitForExistence(timeout: 20)
        if listens { cancel.tap() }
        shot("widget-listening")
        let idle = wait(20) { exact("Узнать песню").exists }
        shot("widget-cancelled")
        report("виджет: слушает — \(listens), после второго нажатия обычная кнопка — \(idle), карточки нет — \(!exact("Отмена").exists && !exact("Слушать").exists)")
        XCTAssertTrue(listens && idle && !isAppOpen, "кнопка Shazam на виджете не показывает, что слушает, или не отменяет")
    }

    /// Приложение закрыто совсем, как бывает чаще всего: iOS запускает его сама и на экран не выводит
    private func coldStart() {
        app.terminate()
        showWidget()
        film("cold-shazam", seconds: 8) { pressShazam() }
        let listens = wait { isListening }
        shot("cold-listening")
        let found = waitForSong()
        shot("cold-found")
        report("закрытое приложение: Shazam слушает — \(listens), нашёл — \(found), приложение на экране — \(isAppOpen)")
        XCTAssertTrue(listens && found && !isAppOpen, "закрытое приложение: Shazam не слушает или открыл его")

        // Карточка ушла из Dynamic Island — и процесс, которого никто не видел, закрывается: второй раз микрофона ему не дадут
        let isClosed = app.wait(for: .notRunning, timeout: 60)
        showWidget()
        pressShazam()
        let isSecond = wait { isListening }
        shot("cold-second")
        report("закрытое приложение: доделав всё, закрылось само — \(isClosed), второе нажатие слушает — \(isSecond)")
        XCTAssertTrue(isClosed && isSecond && !isAppOpen, "закрытое приложение: второе нажатие Shazam не сработало")

        app.terminate()
        showWidget()
        pressWidget("Играть", at: Place.play)
        let plays = wait { exact("Пауза").exists }
        shot("cold-playing")
        report("закрытое приложение: музыка пошла — \(plays), приложение на экране — \(isAppOpen)")
        XCTAssertTrue(plays && !isAppOpen, "закрытое приложение: музыка не включилась или открылось оно само")
        // Приложение закрыли, пока Shazam слушал: карточку, которая от него осталась, убирает новый запуск.
        // В Dynamic Island её могла бы заслонить музыка, а на экране блокировки видно всё
        lock()
        let isLeft = !wait(10) { !element("Слушаю").exists }
        shot("cold-leftover")
        report("карточка закрытого приложения осталась — \(isLeft)")
        XCTAssertFalse(isLeft, "карточка закрытого приложения всё ещё «слушает»")
        home()
    }

    /// Микрофона iOS не дала — так бывает, когда рядом звучит ролик из другой программы. Карточка просит нажать ещё раз,
    /// приложение тем временем закрывается само, и следующее нажатие запускает новое: ему микрофон дают
    private func again() {
        app.terminate()
        app.launchArguments = ["-shazamRefuses", "YES"]
        app.launch()
        pause(10)
        showWidget()
        film("again", seconds: 8) { pressShazam() }
        shot("again")
        let asks = onCard(20) { element("Нажмите ещё раз").exists }
        let isClosed = app.wait(for: .notRunning, timeout: 30)
        pause(3)
        shot("again-closed")
        let stays = onCard(10) { element("Нажмите ещё раз").exists }
        shot("again-stays")
        list("again")
        report("микрофона не дали: просит нажать ещё раз — \(asks), закрылось само — \(isClosed), карточка без него осталась — \(stays), приложение на экране — \(isAppOpen)")
        if onCard(10, { exact("Ещё раз").exists }) { tap("Ещё раз") } else { pressShazam() }
        let listens = wait { isListening }
        shot("again-listening")
        let found = waitForSong()
        shot("again-found")
        report("второе нажатие: слушает — \(listens), нашёл — \(found), приложение на экране — \(isAppOpen)")
        XCTAssertTrue(asks && isClosed && stays && listens && found && !isAppOpen, "после отказа второе нажатие не слушает или открыло приложение")
    }

    // MARK: Мелочи

    private var isAppOpen: Bool { app.state == .runningForeground }

    /// Дождались — уходим сразу. Спрашивать чаще нельзя: за вопросами SpringBoard не успевает рисовать
    private func wait(_ seconds: Double = 40, until isReady: () -> Bool) -> Bool {
        let end = Date() + seconds
        while !isReady() {
            guard Date() < end else { return false }
            pause(1.5)
        }
        return true
    }

    private func touch(_ x: Double, _ y: Double) {
        springboard.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap()
    }

    private func home() {
        XCUIDevice.shared.press(.home)
        pause(2)
    }

    private func tap(_ label: String, in root: XCUIApplication? = nil) {
        let button = exact(label, in: root)
        guard button.waitForExistence(timeout: 15) else {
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
    /// Когда в последний раз нажали кнопку на виджете или в Пункте управления
    private var pressed = Date()
    private static var lines: [String] = []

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
        Self.lines.append(String(format: "CONTROL %5.1f  ", Date().timeIntervalSince(started)) + text)
        guard let url = folder?.appendingPathComponent("controls.txt") else { return }
        try? Self.lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }
}
