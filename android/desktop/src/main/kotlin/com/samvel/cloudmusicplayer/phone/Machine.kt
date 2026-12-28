package com.samvel.cloudmusicplayer.phone

import com.samvel.cloudmusicplayer.BuildConfig
import com.samvel.cloudmusicplayer.R
import com.samvel.cloudmusicplayer.core.Core
import com.samvel.cloudmusicplayer.player.Time
import java.awt.Desktop
import java.awt.Toolkit
import java.awt.datatransfer.DataFlavor
import java.awt.datatransfer.StringSelection
import java.io.File
import java.lang.management.ManagementFactory
import java.net.NetworkInterface
import java.net.URI

/** Слова, которые зависят от устройства: общие экраны одни и те же на телефоне и на компьютере */
object Words {
    const val HERE = "на компьютере"
    const val ON_THIS = "на этом компьютере"
    const val AS_SYSTEM = "Как в Windows"
    const val PLACE = "Место на компьютере"
    const val SPEAKER = "Колонки ноутбука"
    const val SHARE_LINK = "Скопируйте её там и нажмите здесь — или просто Ctrl+V"
    const val HOW_TO_CONNECT = "Где взять код: на новом устройстве откройте CloudPlayer → Настройки → Вход → «Войти по коду»"
    const val SILENT = "Не слышно — прибавьте громкость внизу окна и в самой Windows и проверьте, что там выбраны нужные колонки или наушники"
    const val NO_SPEAKERS = "Колонок и наушников нет. Подключите их и нажмите ▶"
    const val COPY_FIRST = "Сначала скопируйте ссылку в YouTube или Shazam"
    const val HOLD = "Нажмите правой кнопкой на"
    const val HOLD_LINE = "Нажмите правой кнопкой на строку"
    const val CARRY = "Потяните, чтобы переставить"
    const val ABOUT = "CloudPlayer для Windows · версия ${BuildConfig.VERSION_NAME}"
}

/** То, что телефон и компьютер делают каждый по-своему, а экранам и плееру нужно одинаково. У Android — такой же объект в `app` */
object Machine {
    /** Миллисекунды, которые идут ровно: перевод часов на них не влияет */
    val clock: Long get() = Time.now

    // MARK: Где что лежит

    /** Настройки и медиатека. Их папка переживает переустановку программы */
    val settings: File by lazy { folder("APPDATA", "") }
    private val local: File by lazy { folder("LOCALAPPDATA", "local") }

    /** Скачанные песни */
    val songs: File by lazy { File(local, "songs").apply { mkdirs() } }
    /** То, что можно стереть: обложки, песни на время, ответы каталогов */
    val cache: File by lazy { File(local, "cache").apply { mkdirs() } }
    val freeSpace: Long get() = songs.usableSpace

    /** У проверок — своя папка: `-Dcloudplayer.home=…` */
    private fun folder(variable: String, inner: String): File {
        val own = System.getProperty("cloudplayer.home")
        val place = if (own != null) File(own, inner) else File(System.getenv(variable) ?: File(System.getProperty("user.home"), ".local/share").path, "CloudPlayer")
        return place.apply { mkdirs() }
    }

    fun size(bytes: Long): String {
        var value = bytes.toDouble()
        for (unit in listOf("Б", "КБ", "МБ")) { if (value < 1000) return round(value) + " " + unit; value /= 1024 }
        return round(value) + " ГБ"
    }

    private fun round(value: Double) = if (value < 10) "%.1f".format(value).removeSuffix(",0").removeSuffix(".0").replace('.', ',') else "%.0f".format(value)

    fun licenses(): String = listOf("licenses.txt", "licenses-computer.txt").joinToString("\n\n") { name -> javaClass.getResourceAsStream("/$name")!!.bufferedReader().use { it.readText().trim() } }

    // MARK: Другие программы

    fun copy(text: String) = clipboard { it.setContents(StringSelection(text), null) } ?: Unit

    /** Текст из буфера обмена. Читаем только по нажатию */
    fun pasted(): String = clipboard { if (it.isDataFlavorAvailable(DataFlavor.stringFlavor)) it.getData(DataFlavor.stringFlavor) as? String else null }.orEmpty()

    /** Буфер один на всю Windows: пока его держит другая программа, он «занят» — пробуем ещё */
    private fun <T> clipboard(work: (java.awt.datatransfer.Clipboard) -> T): T? {
        repeat(5) {
            try { return work(Toolkit.getDefaultToolkit().systemClipboard) } catch (_: IllegalStateException) { Thread.sleep(30) } catch (e: Exception) { Core.log("Буфер обмена: ${e.message}"); return null }
        }
        return null
    }

    fun open(link: String): Boolean = runCatching { Desktop.getDesktop().browse(URI(link)) }.isSuccess

    /** Дата и время в параметрах Windows */
    fun openClock() { open("ms-settings:dateandtime") }

    /** Общего окна «Поделиться» нет: ссылка сразу в буфере обмена */
    const val canShare = false
    @Suppress("UNUSED_PARAMETER")
    fun share(text: String, title: String) { copy(text); Messages.show("Скопировано — вставьте, куда нужно", R.drawable.ic_copy) }

    /** Рамку окна красит само окно — вслед за экраном */
    @Suppress("UNUSED_PARAMETER")
    fun dress(isNight: Boolean?) = Unit

    // MARK: Для проверки звука

    fun network(): String {
        val names = runCatching { NetworkInterface.networkInterfaces().filter { it.isUp && !it.isLoopback && it.inetAddresses().findAny().isPresent }.map { "${it.displayName} ${it.name}".lowercase() }.toList() }.getOrDefault(emptyList())
        val kind = when {
            names.any { "wi-fi" in it || "wireless" in it || "wlan" in it || "802.11" in it } -> "Wi-Fi"
            names.isNotEmpty() -> "кабель"
            else -> "сеть неизвестная"
        }
        return if (names.any { name -> listOf("vpn", "wireguard", "wintun", "tap-", "tun").any { it in name } }) "$kind через VPN" else kind
    }

    /** Что за устройство: по снимку экрана это должно быть видно вместе с итогом */
    val about: String get() {
        val memory = (ManagementFactory.getOperatingSystemMXBean() as? com.sun.management.OperatingSystemMXBean)?.let { "память ${size(it.totalMemorySize)}, свободно ${size(it.freeMemorySize)}" }
        return "${System.getProperty("os.name")} ${System.getProperty("os.version")} · ${System.getProperty("os.arch")}\n" + listOfNotNull("CloudPlayer ${BuildConfig.VERSION_NAME}", memory).joinToString(" · ")
    }
}
