package com.samvel.cloudmusicplayer

import com.samvel.cloudmusicplayer.phone.ThisDevice
import org.junit.Assert.assertEquals
import org.junit.Test

/** Во сколько раз крупнее рисуется приложение. Размеры экранов — в dp, как их называет система */
class ZoomTest {
    private fun check(width: Int, height: Int, isCar: Boolean, zoom: Float) = assertEquals("$width × $height", zoom, ThisDevice.zoom(width.toFloat(), height.toFloat(), isCar), 0.001f)

    @Test
    fun phonesAndTabletsStayTheSame() {
        for ((width, height) in listOf(360 to 640, 411 to 891, 891 to 411, 673 to 841, 800 to 1280, 1280 to 800, 1366 to 1024)) check(width, height, false, 1f)
    }

    @Test
    fun smallCarStaysTheSame() {
        for ((width, height) in listOf(800 to 480, 1024 to 600, 1100 to 500)) check(width, height, true, 1f)
    }

    /** Большой экран узнаём и по размеру: магнитола может показывать батарею, которой у неё нет */
    @Test
    fun bigScreenIsZoomed() {
        for (isCar in listOf(true, false)) {
            check(1920, 1080, isCar, 1.745f)
            check(1080, 1920, isCar, 1.745f)
            check(1920, 1200, isCar, 1.745f)
            check(1920, 720, isCar, 1.44f)
            check(2560, 1440, isCar, 2.327f)
        }
        check(1280, 720, true, 1.164f)
    }
}
