package com.samvel.cloudmusicplayer.ui

import android.util.LruCache
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.tween
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.Color
import com.samvel.cloudmusicplayer.core.Song
import com.samvel.cloudmusicplayer.phone.CoverArt
import com.samvel.cloudmusicplayer.phone.DrawnCover
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** Цвета плеера от обложки: приглушённые, чтобы белый текст всегда читался. Ночью — темнее */
class CoverPalette(source: Int, isNight: Boolean) {
    /** Верх фона плеера */
    val tint: Color
    /** Низ фона плеера */
    val deep: Color
    /** Кнопка «Играть» в мини-плеере */
    val accent: Color
    /** Светлая пастель: большая кнопка и включённые значки плеера */
    val contrast: Color

    init {
        val hsv = FloatArray(3).also { android.graphics.Color.colorToHSV(source, it) }
        val (hue, sat) = hsv
        fun color(saturation: Float, value: Float, tone: Float = hue) = Color(android.graphics.Color.HSVToColor(floatArrayOf(tone, saturation, value)))
        if (sat < 0.1f) {
            // Почти серая обложка — спокойный сиренево-серый
            val calm = 245f
            tint = color(0.1f, if (isNight) 0.38f else 0.62f, calm)
            deep = color(0.14f, if (isNight) 0.14f else 0.34f, calm)
            accent = if (isNight) color(0.16f, 0.7f, calm) else color(0.18f, 0.42f, calm)
            contrast = color(0.06f, 0.97f, calm)
        } else {
            tint = color((sat * 0.75f).coerceIn(0.26f, 0.48f), if (isNight) 0.42f else 0.7f)
            deep = color((sat * 0.8f).coerceIn(0.3f, 0.55f), if (isNight) 0.17f else 0.4f)
            accent = if (isNight) color(sat.coerceIn(0.4f, 0.6f), 0.7f) else color(sat.coerceIn(0.45f, 0.66f), 0.56f)
            contrast = color((sat * 0.4f).coerceIn(0.14f, 0.3f), 0.97f)
        }
    }

    companion object {
        private const val CALM = 0xFF8C8FB3.toInt()
        private val known = LruCache<String, Int>(400)

        private suspend fun find(cover: String?, seed: String, title: String): Int {
            val key = cover ?: seed
            known.get(key)?.let { return it }
            val picture = withContext(Dispatchers.IO) { CoverArt.load(cover, 200)?.let(CoverArt::mainColor) }
            // Картинка не пришла — цвет рисованной обложки, но запоминаем только настоящий
            return picture?.also { known.put(key, it) } ?: DrawnCover(seed, title).base
        }

        /** Пока новая обложка разбирается, остаются цвета прежней */
        @Composable
        fun of(song: Song?): CoverPalette = of(song?.cover, song?.id ?: "", song?.title ?: "")

        @Composable
        fun of(cover: String?, seed: String, title: String): CoverPalette {
            val isNight = colors.isNight
            var source by remember { mutableIntStateOf(known.get(cover ?: seed) ?: if (cover == null && seed.isNotEmpty()) DrawnCover(seed, title).base else CALM) }
            LaunchedEffect(cover, seed) { if (seed.isNotEmpty()) source = find(cover, seed, title) }
            return remember(source, isNight) { CoverPalette(source, isNight) }
        }
    }
}

@Composable
fun smooth(color: Color): Color = animateColorAsState(color, tween(500), label = "color").value
