package com.samvel.cloudmusicplayer.ui

import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEvent
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.isAltPressed
import androidx.compose.ui.input.key.isCtrlPressed
import androidx.compose.ui.input.key.isMetaPressed
import androidx.compose.ui.input.key.isShiftPressed
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.PointerButton
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.PointerEventType
import androidx.compose.ui.input.pointer.pointerInput
import com.samvel.cloudmusicplayer.phone.Machine
import com.samvel.cloudmusicplayer.player.Playback
import com.samvel.cloudmusicplayer.player.Volume
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Клавиатура и мышь: что нажали и где указатель */
object Keys {
    /** Сколько полей держит курсор: одно или ни одного */
    internal var fields = 0
    /** Печатают: буквы, пробел и стрелки — это текст, а не команды плееру */
    val isTyping get() = fields > 0
    /** Убрать курсор из поля */
    var release: () -> Unit = {}

    /** Главный список страницы: его листают стрелки, и у него полоса прокрутки */
    var list by mutableStateOf<LazyListState?>(null)
    private var scroll: Job? = null

    /** Где указатель, в точках окна: рядом с ним открываются меню */
    var pointer = Offset.Zero
        private set

    /** Подпись к кнопке, над которой задержался указатель */
    var hint by mutableStateOf<Pair<String, Offset>?>(null)
        private set
    private var wait: Job? = null

    fun hover(text: String?) {
        wait?.cancel()
        hint = null
        if (text != null) wait = Playback.scope.launch { delay(550); hint = text to pointer }
    }

    /** Подпись, которая едет вместе с указателем: время под ним, громкость */
    fun say(text: String) { wait?.cancel(); hint = text to pointer }

    /** Боковые кнопки мыши — «назад», место указателя — для меню. Ставится на всё окно */
    @OptIn(ExperimentalComposeUiApi::class)
    fun Modifier.watched(): Modifier = pointerInput(Unit) {
        awaitPointerEventScope {
            while (true) {
                val event = awaitPointerEvent(PointerEventPass.Initial)
                event.changes.firstOrNull()?.let { pointer = it.position }
                if (event.type != PointerEventType.Press) continue
                hover(null)
                if (event.button == PointerButton.Back) { event.changes.forEach { it.consume() }; back() }
            }
        }
    }

    private fun back(): Boolean {
        if (Nav.sheet != null) Nav.sheet = null else if (Nav.canGoBack) Nav.back() else return false
        return true
    }

    /** Клавиша — раньше, чем её получит экран. Ответ — «занята», дальше она не пойдёт */
    fun press(event: KeyEvent): Boolean {
        if (event.type != KeyEventType.KeyDown || event.isMetaPressed) return false
        val key = event.key
        if (event.isAltPressed) return if (key == Key.DirectionLeft && !event.isCtrlPressed) back() else false
        if (event.isCtrlPressed) return !event.isShiftPressed && control(key)
        if (event.isShiftPressed) return false
        if (key == Key.Escape) return when {
            Nav.sheet != null -> { Nav.sheet = null; true }
            isTyping -> { release(); true }
            Nav.isPlayerOpen || Nav.pages.isNotEmpty() -> { Nav.back(); true }
            else -> false
        }
        if (isTyping || Nav.sheet != null) return false
        when (key) {
            Key.Spacebar -> Playback.toggle()
            Key.DirectionLeft -> move(-10_000)
            Key.DirectionRight -> move(10_000)
            Key.DirectionUp -> turn(-130f)
            Key.DirectionDown -> turn(130f)
            Key.PageUp -> page(-1)
            Key.PageDown -> page(1)
            Key.MoveHome -> show { it.scrollToItem(0) }
            Key.MoveEnd -> show { it.scrollToItem((it.layoutInfo.totalItemsCount - 1).coerceAtLeast(0)) }
            else -> return false
        }
        return true
    }

    private fun control(key: Key): Boolean {
        when (key) {
            Key.F, Key.L -> { Nav.sheet = null; Nav.search("") }
            // В поле эти же клавиши — про текст: вставить, прыгнуть через слово
            Key.V -> { val text = if (isTyping || Nav.sheet != null) "" else Machine.pasted().trim(); if (!Finder.isLink(text)) return false; Nav.search(text) }
            Key.DirectionLeft -> if (isTyping) return false else Playback.previous()
            Key.DirectionRight -> if (isTyping) return false else Playback.next()
            Key.DirectionUp -> if (isTyping) return false else Volume.change(0.05f)
            Key.DirectionDown -> if (isTyping) return false else Volume.change(-0.05f)
            else -> return false
        }
        return true
    }

    private fun move(by: Long) { if (!Playback.state.value.isLive) Playback.seek(Playback.position + by) }

    /** Нажали ещё раз или держат клавишу — список едет дальше, а не начинает каждый раз заново */
    private var left = 0f

    private fun turn(by: Float) {
        if (left * by < 0) left = 0f
        left += by * density
        if (scroll?.isActive == true) return
        scroll = Playback.scope.launch {
            while (left != 0f) {
                val list = list ?: break
                val step = left * 0.22f
                val rest = if (kotlin.math.abs(left) < 1f) left else step
                if (list.dispatchRawDelta(rest) == 0f) break
                left -= rest
                delay(8)
            }
            left = 0f
        }
    }

    /** Колесо над полями страницы. Один шаг — столько же, сколько над самим списком: 15 % его высоты */
    fun wheel(steps: Float) { val list = list ?: return; turn(steps * list.layoutInfo.viewportSize.height * 0.15f / density) }
    private fun page(by: Int) { val list = list ?: return; turn(by * list.layoutInfo.viewportSize.height * 0.85f / density) }
    private fun show(work: suspend (LazyListState) -> Unit) { val list = list ?: return; left = 0f; Playback.scope.launch { work(list) } }

    /** Точек экрана в одной условной */
    var density = 1f
}
