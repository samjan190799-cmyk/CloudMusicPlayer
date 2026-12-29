package com.samvel.cloudmusicplayer

import java.awt.Rectangle
import org.junit.Assert.assertEquals
import org.junit.Test

/** Где открыть окно: там же, где его оставили, и так, чтобы оно помещалось целиком. Экраны — без панели задач */
class WindowPlaceTest {
    private val usual = Rectangle(0, 0, 1920, 1040)
    /** Тот же экран, когда в Windows выбран масштаб 150 % */
    private val large = Rectangle(0, 0, 1280, 680)
    private val left = Rectangle(-1600, 0, 1600, 860)

    private fun place(saved: List<Int>, vararg screens: Rectangle) = Program.place(saved.map { it.toFloat() }, screens.toList())

    @Test
    fun place() {
        assertEquals("Первый запуск", null, place(emptyList(), usual))
        assertEquals("Как было", Rectangle(60, 40, 1240, 800), place(listOf(60, 40, 1240, 800), usual))
        assertEquals("Масштаб стал крупнее", Rectangle(50, 0, 1240, 690), place(listOf(60, 40, 1240, 800), large))
        assertEquals("Окно шире экрана", Rectangle(-10, 0, 1300, 690), place(listOf(100, 100, 1800, 1000), large))
        assertEquals("Приклеено к левой половине: рамка заходит за край", Rectangle(-7, 0, 974, 1047), place(listOf(-7, 0, 974, 1047), usual))
        assertEquals("Уехало за нижний край", Rectangle(200, 250, 1240, 800), place(listOf(200, 900, 1240, 800), usual))
        assertEquals("На втором экране", Rectangle(-1500, 50, 1240, 800), place(listOf(-1500, 50, 1240, 800), usual, left))
        assertEquals("Второй экран отключили", null, place(listOf(-1500, 50, 1240, 800), usual))
        assertEquals("Совсем маленький экран: меньше, чем нужно программе, окно не бывает", Rectangle(-10, 0, 620, 520), place(listOf(0, 0, 620, 520), Rectangle(0, 0, 600, 400)))
    }
}
