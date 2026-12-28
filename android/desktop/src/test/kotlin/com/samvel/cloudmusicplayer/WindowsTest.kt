package com.samvel.cloudmusicplayer

import com.samvel.cloudmusicplayer.core.AIProvider
import com.samvel.cloudmusicplayer.phone.ComputerPrefs
import com.samvel.cloudmusicplayer.phone.ThisDevice
import com.samvel.cloudmusicplayer.phone.Windows
import java.io.File
import java.nio.file.Files
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test

/** Мост к Windows — настоящая `helper.dll`. На Linux проверять нечего; карточку с песней и окно проверяет `windows/check/check.ps1` */
class WindowsTest {
    @Test
    fun windows() {
        assumeTrue(System.getProperty("cloudplayer.helper") != null)
        assertTrue("helper.dll не загрузилась", Windows.isHere)
        val text = "ключ Սամվել ♥".toByteArray()
        val locked = Windows.lock(text)
        assertFalse("Зашифровано не по-настоящему", "ключ" in String(locked))
        assertArrayEquals(text, Windows.unlock(locked))
        assertTrue("Чужое не читается, и об этом сказано", runCatching { Windows.unlock(text) }.isFailure)
        assertTrue("Номер Windows", Windows.number().orEmpty().length >= 32)
        assertTrue("Страна: ${Windows.country()}", Windows.country().orEmpty().matches(Regex("[A-Z]{2}")))

        val folder = Files.createTempDirectory("ключи Ս").toFile()
        val key = AIProvider.Gemini.keyName
        ComputerPrefs(folder).run { put(key, "секрет"); put("appearanceMode", "dark"); flush() }
        assertFalse("Ключ лежит открыто", folder.walk().filter(File::isFile).any { "секрет" in it.readText() })
        assertEquals("секрет", ComputerPrefs(folder).get(key))
        println("OK    Windows: страна ${Windows.country()}, устройство «${ThisDevice.describe().name}», ключи зашифрованы")
    }
}
