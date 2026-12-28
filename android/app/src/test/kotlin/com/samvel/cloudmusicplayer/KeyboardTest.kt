package com.samvel.cloudmusicplayer

import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import com.samvel.cloudmusicplayer.ui.Finder
import com.samvel.cloudmusicplayer.ui.Nav
import com.samvel.cloudmusicplayer.ui.Tab
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

/** Поле поиска и клавиатура: «Найти» ищет и убирает клавиатуру, с экранной кнопки и с настоящего Enter */
class KeyboardTest : Shots() {
    private fun all(view: View): Sequence<View> = sequence { yield(view); if (view is ViewGroup) for (index in 0 until view.childCount) yieldAll(all(view.getChildAt(index))) }
    private fun field(info: EditorInfo = EditorInfo()): InputConnection? = all(view).firstNotNullOfOrNull { it.onCreateInputConnection(info) }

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
    }
}
