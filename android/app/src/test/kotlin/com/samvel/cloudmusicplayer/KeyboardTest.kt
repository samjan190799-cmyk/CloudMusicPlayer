package com.samvel.cloudmusicplayer

import android.graphics.Bitmap
import android.graphics.Canvas
import android.os.SystemClock
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import androidx.compose.runtime.MutableState
import androidx.compose.ui.node.RootForTest
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import com.samvel.cloudmusicplayer.core.Item
import com.samvel.cloudmusicplayer.core.Library
import com.samvel.cloudmusicplayer.phone.Messages
import com.samvel.cloudmusicplayer.player.Playback
import com.samvel.cloudmusicplayer.ui.Finder
import com.samvel.cloudmusicplayer.ui.LibraryState
import com.samvel.cloudmusicplayer.ui.Nav
import com.samvel.cloudmusicplayer.ui.Page
import com.samvel.cloudmusicplayer.ui.Tab
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.robolectric.annotation.Config

private fun all(view: View): Sequence<View> = sequence { yield(view); if (view is ViewGroup) for (index in 0 until view.childCount) yieldAll(all(view.getChildAt(index))) }

/** Поле, которое ждёт текст: пока оно есть, система держит на экране клавиатуру */
private fun field(view: View, info: EditorInfo = EditorInfo()): InputConnection? = all(view).firstNotNullOfOrNull { it.onCreateInputConnection(info) }

/** Видимые части экрана с их надписями */
private fun nodes(view: View): Sequence<SemanticsNode> {
    fun inside(node: SemanticsNode): Sequence<SemanticsNode> = sequence { if (!node.boundsInWindow.isEmpty) yield(node); for (child in node.children) yieldAll(inside(child)) }
    return all(view).filterIsInstance<RootForTest>().flatMap { inside(it.semanticsOwner.unmergedRootSemanticsNode) }
}

private val SemanticsNode.words get() = config.getOrNull(SemanticsProperties.Text).orEmpty().map { it.text }

/** Поле поиска и клавиатура: «Найти» ищет и убирает клавиатуру, с экранной кнопки и с настоящего Enter */
abstract class Keyboard : Shots() {
    private val canvas by lazy { Canvas(Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)) }
    private fun field(info: EditorInfo = EditorInfo()) = field(view, info)
    private fun tap(text: String) {
        view.draw(canvas); live(200)
        val place = nodes(view).first { text in it.words }.boundsInWindow.center
        touch(MotionEvent.ACTION_DOWN, place.x, place.y); live(50); touch(MotionEvent.ACTION_UP, place.x, place.y)
    }

    @Test
    fun search() {
        Nav.search("")
        live(1_500)
        val info = EditorInfo()
        val field = field(info)
        assertNotNull("Нажали на поиск — поле ждёт текст", field)
        assertEquals("На клавиатуре — кнопка «Найти»", EditorInfo.IME_ACTION_SEARCH, info.imeOptions and EditorInfo.IME_MASK_ACTION)
        field!!.setComposingText("Зивер", 1); live(200)
        field.commitText("Zivert", 1); live(300)
        field.performEditorAction(EditorInfo.IME_ACTION_SEARCH); live(600)
        assertEquals("Zivert", Finder.query)
        assertNull("После «Найти» клавиатура ушла", field())

        Nav.select(Tab.Home); live(500)
        Nav.search(""); live(1_500)
        field()!!.commitText(" life", 1); live(300)
        for (action in listOf(KeyEvent.ACTION_DOWN, KeyEvent.ACTION_UP)) view.dispatchKeyEvent(KeyEvent(action, KeyEvent.KEYCODE_ENTER))
        live(600)
        assertEquals("Вернулись к поиску — дописываем в конец", "Zivert life", Finder.query)
        assertNull("После Enter клавиатура тоже ушла", field())
        swipe(0.8f, 0.5f); live(500)
        assertNull("Потянули список — клавиатура не вернулась", field())
        Nav.select(Tab.Assistant); live(1_000)
        assertNull("Открыли ассистента — клавиатура сама не открылась", field())

        Nav.select(Tab.Library); live(1_000)
        tap("Поиск в медиатеке"); live(500)
        val filter = EditorInfo().let { field(it)!! to it }
        assertEquals("В медиатеке на клавиатуре — «Готово»", EditorInfo.IME_ACTION_DONE, filter.second.imeOptions and EditorInfo.IME_MASK_ACTION)
        filter.first.commitText(songs[0].title.take(4), 1); live(300)
        filter.first.performEditorAction(EditorInfo.IME_ACTION_DONE); live(500)
        assertEquals(songs[0].title.take(4), LibraryState.filter)
        assertNull("«Готово» убирает клавиатуру", field())
    }
}

class KeyboardTest : Keyboard()

/** До Android 9 поле, отпустившее курсор, тут же получало его обратно от системы — клавиатура открывалась сама */
@Config(sdk = [26])
class OldKeyboardTest : Keyboard()

/** Кнопка «Назад», подсказки внизу экрана, повторы в списках и списки, которые наполняются по частям */
class BackTest : Shots() {
    private val canvas by lazy { Canvas(Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)) }
    /** Списки раскладывают строки, только когда экран рисуют: без этого повторы и места строк остались бы непроверенными */
    private fun look(ms: Long) = repeat(2) { live(ms / 2); view.draw(canvas) }
    private fun press() { activity.onBackPressedDispatcher.onBackPressed(); look(500) }

    /** Приложение в проверке одно на весь класс, поэтому и проверка одна */
    @Test
    fun habits() {
        val began = System.currentTimeMillis()
        for ((name, part) in listOf("назад" to ::back, "подсказки" to ::messages, "вкладки" to ::tabs, "повторы" to ::repeats, "по частям" to ::parts)) { part(); println("$name: ${System.currentTimeMillis() - began} мс") }
    }

    private fun back() {
        Nav.select(Tab.Settings); Nav.open(Page.Equalizer); look(500); Nav.open(Page.Shortcuts); look(500)
        press()
        assertEquals("«Назад» закрывает одну страницу", listOf<Page>(Page.Equalizer), Nav.pages.toList())
        press()
        assertEquals("Потом — вторую", emptyList<Page>(), Nav.pages.toList())
        assertEquals(Tab.Settings, Nav.tab)
        Playback.play(ready, 0); Nav.isPlayerOpen = true; Nav.isLyricsOpen = true; look(800)
        press()
        assertTrue("Из текста песни — в плеер", Nav.isPlayerOpen && !Nav.isLyricsOpen)
        press()
        assertTrue("Из плеера — туда, где были", !Nav.isPlayerOpen && Nav.tab == Tab.Settings)
        press()
        assertEquals("С другой вкладки — на главную", Tab.Home, Nav.tab)
        assertFalse("С главной «Назад» закрывает приложение: ловить его больше нечему", activity.onBackPressedDispatcher.hasEnabledCallbacks())
    }

    /** Сколько подсказка пробыла на экране */
    private fun lifetime(message: () -> Unit): Long {
        message()
        val shown = Messages.current.value
        val began = SystemClock.uptimeMillis()
        while (shown != null && Messages.current.value === shown && SystemClock.uptimeMillis() - began < 30_000) live(50)
        return SystemClock.uptimeMillis() - began
    }

    private fun messages() {
        val usual = lifetime { Messages.show("Добавлено в избранное") }
        assertTrue("Подсказка исчезает сама: $usual мс", usual in 2_500..5_000 && Messages.current.value == null)
        Messages.show("Первая"); live(1_000)
        val withButton = lifetime { Messages.show("Вторая", button = "Вернуть") }
        assertTrue("У новой подсказки отсчёт свой, а с кнопкой она дольше: $withButton мс", withButton in 5_900..8_000 && Messages.current.value == null)
    }

    /** Ещё одно нажатие на открытую вкладку — наверх. После этого вкладки, как и раньше, открываются там, где их оставили, и без клавиатуры */
    private fun tabs() {
        // Иначе в мини-плеере успеет смениться песня, а с ней и текст на экране
        Playback.pause()
        LibraryState.kind = LibraryState.Kind.Favorites
        Nav.select(Tab.Library); look(1_000)
        val top = texts()
        swipe(0.8f, 0.3f); look(1_500)
        val middle = texts()
        assertNotEquals("Список сдвинулся", top, middle)
        Nav.select(Tab.Home); look(1_000); Nav.select(Tab.Library); look(1_500)
        assertEquals("Вернулись на вкладку — список там же", middle, texts())
        Nav.select(Tab.Library); look(1_500)
        assertEquals("Нажали ещё раз — наверх", top, texts())
        swipe(0.8f, 0.3f); look(1_500)
        Nav.select(Tab.Home); look(1_000); Nav.select(Tab.Library); look(1_500)
        assertEquals("И после этого вкладка помнит место", middle, texts())
        Nav.select(Tab.Search); look(1_500)
        assertNull("Открыли поиск вкладкой — клавиатуры нет", field(view))
        Nav.select(Tab.Search); look(1_500)
        assertNotNull("Нажали на поиск ещё раз — можно печатать", field(view))
    }

    /** Повторов в медиатеке быть не должно, но если они попадут туда из каталога или старой версии, экран обязан открыться */
    private fun repeats() {
        Library.dislike(songs[20])
        Library.history.update { it + it }
        Library.dislikes.update { it + it }
        Library.playlists.update { list -> list.map { it.copy(songs = it.songs + it.songs) } }
        Library.follows.update { List(2) { Item(Item.Kind.Artist, "1", "Zivert") } }
        val playlist = Library.playlists.value.first().id
        Nav.select(Tab.Home); look(1_500)
        for (page in listOf(Page.Mine(playlist), Page.Disliked, Page.History, Page.Favorites)) { Nav.open(page); look(500); Nav.back() }
        Nav.select(Tab.Library)
        for (kind in LibraryState.Kind.entries) { LibraryState.kind = kind; look(400) }
    }

    /** Всё, что написано на экране и видно */
    private fun texts(): String = nodes(view).flatMap { it.words }.joinToString("; ")

    /** Песни нашлись раньше исполнителя: его карточка встаёт выше них, и её должно быть видно */
    private fun parts() {
        @Suppress("UNCHECKED_CAST")
        fun put(name: String, value: Any) { (Finder::class.java.getDeclaredField("$name\$delegate").apply { isAccessible = true }.get(null) as MutableState<Any>).value = value }
        Nav.select(Tab.Search)
        put("query", "Zivert"); look(500)
        put("found", Finder.Found(songs = songs.take(8), albums = List(8) { Item(Item.Kind.Album, "$it", "Альбом $it") })); look(800)
        assertTrue("Песни видны: ${texts()}", songs[0].title in texts())
        put("found", Finder.found.copy(artists = listOf(Item(Item.Kind.Artist, "1", "Zivert", "слушателей: 12")))); look(800)
        assertTrue("Карточка исполнителя на виду, хотя пришла второй: ${texts()}", "слушателей: 12" in texts())
    }
}
