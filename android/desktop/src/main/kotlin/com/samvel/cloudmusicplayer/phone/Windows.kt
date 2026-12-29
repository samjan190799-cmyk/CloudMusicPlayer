package com.samvel.cloudmusicplayer.phone

import com.samvel.cloudmusicplayer.core.Core
import java.io.File
import java.net.ProxySelector

/**
 * То, чего Java о Windows не умеет: шифрование ключей, цвет рамки, карточка с песней и кнопки на клавиатуре.
 * Сами функции — в `desktop/windows/helper.c`. Без этой библиотеки (проверки на Linux) всё остальное работает, как обычно
 */
object Windows {
    /** Установщик кладёт библиотеку рядом с программой и говорит, где она */
    val isHere: Boolean = System.getProperty("cloudplayer.helper")?.let { path -> runCatching { System.load(File(path).absolutePath) }.onFailure { Core.log("Windows: ${it.message}") }.isSuccess } ?: false

    /** Прочитать это сможет только тот же человек на том же компьютере */
    fun lock(bytes: ByteArray): ByteArray = if (isHere) protect(bytes, true) ?: throw IllegalStateException("Windows не зашифровала ключи") else bytes
    fun unlock(bytes: ByteArray): ByteArray = if (isHere) protect(bytes, false) ?: throw IllegalStateException("Windows не расшифровала ключи") else bytes

    /** Номер этой установки Windows */
    fun number(): String? = if (isHere) machine() else null
    /** Страна из параметров Windows: «AM», «RU» */
    fun country(): String? = if (isHere) region() else null

    /** Прокси из параметров Windows — для всех запросов программы */
    fun followProxy() { if (isHere) ProxySelector.setDefault(SystemProxy({ settings()?.let { SystemProxy.Settings(it[0], it[1], it[2]) } }, ::ask)) }

    /** Рамка окна — в цвет программы. `ready` — окно уже на экране: повторный запуск программы вынесет вперёд его */
    fun dress(window: Long, isNight: Boolean, back: Int, text: Int) { if (isHere && window != 0L) frame(window, isNight, back, text) }

    /** Карточка с песней: рядом с громкостью, на экране блокировки и для кнопок на клавиатуре и наушниках */
    fun openCard(window: Long): Boolean = isHere && window != 0L && card(window)
    fun showSong(title: String, artist: String, album: String, picture: ByteArray?) { if (isHere) song(title, artist, album, picture) }
    fun showState(state: State, canNext: Boolean, canPrevious: Boolean, place: Long, length: Long) { if (isHere) state(state.ordinal, canNext, canPrevious, place, length) }
    enum class State { Closed, Stopped, Paused, Playing, Changing }

    /** Кнопка с карточки или клавиатуры. Зовёт Windows из своего потока */
    @Volatile var onButton: (Button, Long) -> Unit = { _, _ -> }
    enum class Button { Play, Pause, Stop, Next, Previous, Forward, Back, Seek }

    @JvmStatic @Suppress("unused") private fun pressed(button: Int, place: Long) { Button.entries.getOrNull(button)?.let { onButton(it, place) } }

    @JvmStatic private external fun protect(bytes: ByteArray, isLock: Boolean): ByteArray?
    @JvmStatic private external fun machine(): String?
    @JvmStatic private external fun region(): String?
    @JvmStatic private external fun settings(): Array<String?>?
    @JvmStatic private external fun ask(script: String, site: String): String?
    @JvmStatic private external fun frame(window: Long, isNight: Boolean, back: Int, text: Int)
    @JvmStatic private external fun card(window: Long): Boolean
    @JvmStatic private external fun song(title: String, artist: String, album: String, picture: ByteArray?)
    @JvmStatic private external fun state(state: Int, canNext: Boolean, canPrevious: Boolean, place: Long, length: Long)
}
