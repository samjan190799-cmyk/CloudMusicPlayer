package com.samvel.cloudmusicplayer.phone

import android.app.ActivityManager
import android.app.UiModeManager
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.SystemClock
import android.provider.Settings
import android.text.format.Formatter
import androidx.core.net.toUri
import com.samvel.cloudmusicplayer.BuildConfig
import com.samvel.cloudmusicplayer.app
import java.io.File

/** Слова, которые зависят от устройства: общие экраны одни и те же на телефоне и на компьютере */
object Words {
    const val HERE = "на телефоне"
    const val ON_THIS = "на этом телефоне"
    const val AS_SYSTEM = "Как в телефоне"
    const val PLACE = "Место на телефоне"
    const val SPEAKER = "Динамик телефона"
    const val SHARE_LINK = "Или нажмите там «Поделиться» и выберите CloudPlayer"
    const val HOW_TO_CONNECT = "Где взять код: на новом устройстве откройте CloudPlayer → Настройки → Вход → «Войти по коду». Можно и не набирать: наведите на QR-код камеру этого телефона"
    const val SILENT = "Не слышно — прибавьте громкость и проверьте, что выбран звук приложений, а не радио или Bluetooth"
    const val NO_SPEAKERS = "Устройство не дало включить звук. Проверьте наушники или Bluetooth и нажмите ▶"
    const val COPY_FIRST = "Сначала скопируйте ссылку в YouTube или Shazam"
    const val HOLD = "Зажмите"
    const val HOLD_LINE = "Удерживайте строку"
    const val CARRY = "Удерживайте, чтобы переставить"
    const val ABOUT = "CloudPlayer для Android · версия ${BuildConfig.VERSION_NAME}"
}

/** То, что телефон и компьютер делают каждый по-своему, а экранам и плееру нужно одинаково. У компьютера — такой же объект в `desktop` */
object Machine {
    /** Миллисекунды с включения устройства: перевод часов на них не влияет */
    val clock: Long get() = SystemClock.elapsedRealtime()

    /** Скачанные песни */
    val songs: File by lazy { File(app.filesDir, "songs").apply { mkdirs() } }
    val freeSpace: Long get() = app.filesDir.usableSpace
    fun size(bytes: Long): String = Formatter.formatShortFileSize(app, bytes)

    fun licenses(): String = app.assets.open("licenses.txt").bufferedReader().use { it.readText() }

    // MARK: Другие приложения

    fun copy(text: String) = app.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("CloudPlayer", text))

    /** Текст из буфера обмена. Читаем только по нажатию */
    fun pasted(): String = app.getSystemService(ClipboardManager::class.java).primaryClip?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.coerceToText(app)?.toString().orEmpty()

    fun open(link: String): Boolean = runCatching { app.startActivity(Intent(Intent.ACTION_VIEW, link.toUri()).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }.isSuccess

    /** Дата и время в настройках телефона */
    fun openClock() { runCatching { app.startActivity(Intent(Settings.ACTION_DATE_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) } }

    const val canShare = true
    fun share(text: String, title: String) {
        val intent = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text)
        app.startActivity(Intent.createChooser(intent, title).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    /** Заставка при запуске и системные окна — в той же теме. `isNight` = null — как в телефоне */
    fun dress(isNight: Boolean?) {
        if (Build.VERSION.SDK_INT < 31) return
        app.getSystemService(UiModeManager::class.java).setApplicationNightMode(when (isNight) { null -> UiModeManager.MODE_NIGHT_AUTO; true -> UiModeManager.MODE_NIGHT_YES; false -> UiModeManager.MODE_NIGHT_NO })
    }

    // MARK: Для проверки звука

    fun network(): String {
        val manager = app.getSystemService(ConnectivityManager::class.java)
        val network = manager.getNetworkCapabilities(manager.activeNetwork) ?: return "сеть неизвестная"
        val kind = when {
            network.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "Wi-Fi"
            network.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "сим-карта"
            network.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "кабель"
            network.hasTransport(NetworkCapabilities.TRANSPORT_BLUETOOTH) -> "Bluetooth"
            else -> "есть"
        }
        return if (network.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) "$kind через VPN" else kind
    }

    /** Что за устройство: по снимку экрана это должно быть видно вместе с итогом */
    val about: String get() {
        val memory = ActivityManager.MemoryInfo().also { app.getSystemService(ActivityManager::class.java).getMemoryInfo(it) }
        return "${Build.MANUFACTURER} ${Build.MODEL} · Android ${Build.VERSION.RELEASE} (${Build.VERSION.SDK_INT}) · ${Build.SUPPORTED_ABIS.first()}\n" +
            "CloudPlayer ${BuildConfig.VERSION_NAME} · память ${size(memory.totalMem)}, свободно ${size(memory.availMem)}"
    }
}
