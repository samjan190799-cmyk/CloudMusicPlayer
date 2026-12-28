package com.samvel.cloudmusicplayer.player

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.samvel.cloudmusicplayer.core.Core

/** Громкость внутри программы — ползунок в плеере. Громкость самой Windows не трогаем */
object Volume {
    /** Положение ползунка: 0…1 */
    var level by mutableStateOf(Core.prefs.get(KEY)?.toFloatOrNull()?.coerceIn(0f, 1f) ?: 1f)
        private set
    var isMuted by mutableStateOf(false)
        private set
    /** Во сколько раз тише. Ухо слышит громкость не по прямой: с квадратом половина ползунка — это примерно вдвое тише на слух */
    @Volatile var gain = 1f
        private set

    init { publish() }

    /** Пока ползунок ведут, на диск не пишем: `isFinal` — отпустили */
    fun set(value: Float, isFinal: Boolean = true) {
        level = value.coerceIn(0f, 1f)
        isMuted = false
        publish()
        if (isFinal) Core.prefs.put(KEY, level.toString())
    }

    fun change(by: Float) = set(level + by)
    fun toggle() { if (level == 0f) set(0.5f) else { isMuted = !isMuted; publish() } }

    private fun publish() { gain = if (isMuted) 0f else level * level }
    private const val KEY = "volume"
}
