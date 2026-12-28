package com.samvel.cloudmusicplayer.smoke

import android.graphics.Bitmap
import android.os.Build
import android.os.SystemClock
import android.util.Log
import android.view.accessibility.AccessibilityWindowInfo
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.By
import androidx.test.uiautomator.BySelector
import androidx.test.uiautomator.Configurator
import androidx.test.uiautomator.UiDevice
import androidx.test.uiautomator.UiObject2
import androidx.test.uiautomator.Until
import java.io.File
import java.util.regex.Pattern
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Готовая сборка — та самая, что ставится на телефоны, — глазами человека: только нажатия и то, что видно на экране.
 * Сжатие кода может сломать то, что в обычной сборке работает. Итог — строками «WALK» в журнале телефона
 */
@RunWith(AndroidJUnit4::class)
class SmokeTest {
    private val tools = InstrumentationRegistry.getInstrumentation()
    private val device = UiDevice.getInstance(tools)
    private val density = tools.context.resources.displayMetrics.density
    private var failed = 0

    private fun say(text: String) { Log.i("WALK", text) }
    private fun check(name: String, isGood: Boolean, detail: Any = "") { if (!isGood) failed += 1; say((if (isGood) "OK    " else "НЕТ   ") + name + if ("$detail".isEmpty()) "" else " — $detail") }
    private fun pause(ms: Long) = SystemClock.sleep(ms)
    private fun shell(command: String): String = device.executeShellCommand(command)
    private fun sees(what: BySelector, seconds: Int = 8): Boolean = device.wait(Until.hasObject(what), seconds * 1000L) == true

    private fun wait(seconds: Int, isReady: () -> Boolean): Boolean {
        val end = SystemClock.elapsedRealtime() + seconds * 1000L
        while (SystemClock.elapsedRealtime() < end) { if (isReady()) return true; pause(300) }
        return isReady()
    }

    private fun tap(what: BySelector, seconds: Int = 8): Boolean {
        val found = device.wait(Until.findObject(what), seconds * 1000L) ?: return false
        return runCatching { found.click() }.isSuccess
    }

    private fun shot(name: String, after: Long = 1_300) {
        pause(after)
        val picture = tools.uiAutomation.takeScreenshot() ?: return
        val small = Bitmap.createScaledBitmap(picture.copy(Bitmap.Config.ARGB_8888, false), 480, 480 * picture.height / picture.width, true)
        val folder = File(tools.context.getExternalFilesDir(null), "walk").apply { mkdirs() }
        File(folder, "$name.jpg").outputStream().use { small.compress(Bitmap.CompressFormat.JPEG, 80, it) }
    }

    private fun swipeUp() = device.swipe(device.displayWidth / 2, device.displayHeight * 7 / 10, device.displayWidth / 2, device.displayHeight * 3 / 10, 24)

    /** Плавность: сколько кадров опоздало, пока палец листает экран. Видеокарты у эмулятора нет, поэтому важно сравнение экранов и версий, а не сами числа */
    private fun smoothness(name: String) {
        shell("dumpsys gfxinfo $APP reset")
        repeat(4) { swipeUp() }
        val report = shell("dumpsys gfxinfo $APP").lines().map { it.trim() }
        fun line(start: String) = report.firstOrNull { it.startsWith(start) }?.substringAfter(": ") ?: "?"
        say("Плавность, $name: кадров ${line("Total frames rendered")}, опоздали ${line("Janky frames")}, половина быстрее ${line("50th percentile")}, 90% быстрее ${line("90th percentile")}")
    }

    /** Играет ли — спрашиваем у системы: она показывает это в шторке и на экране блокировки */
    private fun isPlaying(): Boolean = shell("dumpsys media_session").substringAfter("package=$APP", "").take(2_500).let { Regex("""state=(PLAYING\(3\)|3)[,)]""").containsMatchIn(it) }

    private fun launch(): String = shell("am start -W -n $APP/.MainActivity").lines().filter { "Time" in it || "LaunchState" in it }.joinToString(", ") { it.trim() }

    @Test
    fun readyBuild() {
        Configurator.getInstance().waitForIdleTimeout = 300
        shell("pm clear $APP")
        if (Build.VERSION.SDK_INT >= 33) shell("pm grant $APP android.permission.POST_NOTIFICATIONS")
        say("Готовая сборка, первый запуск: ${launch()}")
        check("Готовая сборка открылась", sees(By.textContains("Моя волна"), 25) && sees(By.text("Радио")))
        shot("90-release-home", 5_000)
        smoothness("главная")
        // Нажали на вкладку, которая уже открыта, — список уезжает в начало
        tap(By.desc("Главная"))

        check("Поиск открывается", tap(By.desc("Поиск")) && sees(By.clazz("android.widget.EditText")))
        device.findObject(By.clazz("android.widget.EditText"))?.let { it.click(); it.text = "Zivert" }
        pause(500)
        val key = submit()
        val isGone = wait(5) { !isTyping() }
        // Enter на медленном эмуляторе приходит раньше самой клавиатуры; как он работает в приложении, проверяет `KeyboardTest`
        if (key) check("«Найти» убирает клавиатуру", isGone) else say("Кнопку «Найти» не нашли, нажали Enter: клавиатура ${if (isGone) "ушла" else "осталась"}")
        hideKeyboard()
        check("Поиск нашёл Zivert", wait(30) { device.findObjects(By.textContains("Zivert")).size >= 3 }, "строк ${device.findObjects(By.textContains("Zivert")).size}")
        shot("91-release-search", 2_500)
        smoothness("поиск")
        check("Листаем найденное — клавиатура сама не открылась", !isTyping())
        hideKeyboard()

        tap(By.desc("Главная"))
        var isRadio = tap(By.text("Эфир"), 2)
        repeat(3) { if (!isRadio) { swipeUp(); isRadio = tap(By.text("Эфир"), 2) } }
        val card = if (isRadio) stationCard() else null
        check("Каталог радиостанций показан", card != null)
        runCatching { card?.click() }
        val isOn = wait(25) { isPlaying() }
        check("Прямой эфир играет", isOn)
        shot("92-release-radio", 3_000)
        device.pressHome()
        pause(5_000)
        check("В фоне играет дальше", !isOn || isPlaying())
        launch()

        // Сжатие кода могло сломать JavaScript: его библиотека зовёт наш код по именам
        tap(By.desc("Настройки"))
        repeat(3) { if (!device.hasObject(By.text("Проверка звука"))) swipeUp() }
        tap(By.text("Проверка звука"))
        val isReady = wait(90) { device.hasObject(By.textStartsWith("готово")) || device.hasObject(By.textContains("Сфотографируйте")) || device.hasObject(By.textContains("повторите проверку")) }
        shot("93-release-check", 6_000)
        val seen = device.findObjects(By.pkg(APP)).mapNotNull(::words).filter { it.length > 3 }.joinToString("; ")
        if (device.hasObject(By.textContains("не открылась")) || device.hasObject(By.textContains("не скачалась"))) say("YouTube серверу программу не дал: $seen")
        else check("YouTube готов и в сжатой сборке", isReady && device.hasObject(By.textStartsWith("готово")), seen)
        device.pressBack()

        for (tab in listOf("Ассистент", "Медиатека", "Настройки")) check("Вкладка «$tab»", tap(By.desc(tab)) && wait(6) { device.hasObject(By.text(tab)) || tab == "Ассистент" })
        repeat(8) { if (!device.hasObject(By.text("Журнал"))) swipeUp() }
        val hasJournal = tap(By.text("Журнал")) && sees(By.desc("Скопировать"))
        check("Журнал открылся", hasJournal)
        if (hasJournal) say("Журнал готовой сборки:\n" + device.findObjects(By.pkg(APP)).mapNotNull(::words).filter { it.length > 60 }.joinToString("\n"))
        shot("93-release-journal", 500)

        shell("am force-stop $APP")
        pause(1_000)
        say("Готовая сборка, второй запуск: ${launch()}")
        check("После перезапуска станция на месте", sees(By.desc("Играть"), 15) || sees(By.desc("Пауза"), 1))
        shot("94-release-again", 2_500)

        // Приложение закрыто, а на наушниках нажали «играть»
        device.pressHome()
        pause(3_000)
        shell("am kill $APP")
        pause(1_000)
        val isClosed = shell("pidof $APP").isBlank()
        shell("input keyevent 126")
        check("Кнопка на наушниках включает последнюю музыку", !isOn || wait(25) { isPlaying() }, if (isClosed) "приложение было закрыто" else "приложение ещё жило")
        assertEquals("Не прошло проверок", 0, failed)
    }

    /** «Найти» нажимаем на самой клавиатуре, а если её кнопок не видно — Enter. Отвечает, нашлась ли кнопка */
    private fun submit(): Boolean {
        val key = device.wait(Until.findObject(By.pkg(Pattern.compile(".*(inputmethod|latin).*")).desc(Pattern.compile("(?i)(search|поиск|найти)"))), 3_000)
        val isPressed = key != null && runCatching { key.click() }.isSuccess
        if (!isPressed) device.pressEnter()
        pause(1_000)
        return isPressed
    }

    /** Оставшись открытой, клавиатура закрыла бы нижние кнопки: дальше проверялась бы уже она, а не приложение */
    private fun hideKeyboard() { if (isTyping()) { device.pressBack(); pause(800) } }

    private fun isTyping(): Boolean = tools.uiAutomation.windows.any { it.type == AccessibilityWindowInfo.TYPE_INPUT_METHOD }

    /** Карточка станции: по ширине и высоте её не спутать с другими кнопками */
    private fun stationCard(): UiObject2? {
        var found: UiObject2? = null
        wait(25) {
            found = device.findObjects(By.clickable(true).pkg(APP)).firstOrNull { val box = runCatching { it.visibleBounds }.getOrNull(); box != null && box.height() in (66 * density).toInt()..(82 * density).toInt() && box.width() in (200 * density).toInt()..(245 * density).toInt() }
            found != null
        }
        return found
    }

    private fun words(item: UiObject2): String? = runCatching { item.text }.getOrNull()

    private companion object { const val APP = "com.samvel.cloudmusicplayer" }
}
