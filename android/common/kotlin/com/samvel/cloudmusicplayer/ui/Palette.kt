package com.samvel.cloudmusicplayer.ui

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
import java.util.Collections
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
        val (hue, sat) = hueAndSaturation(source)
        fun color(saturation: Float, value: Float, tone: Float = hue) = Color.hsv(tone, saturation, value)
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
        private val known = Collections.synchronizedMap(object : LinkedHashMap<String, Int>(64, 0.75f, true) { override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, Int>?) = size > 400 })

        private suspend fun find(cover: String?, seed: String, title: String): Int {
            val key = cover ?: seed
            known[key]?.let { return it }
            val picture = if (cover == null) null else withContext(Dispatchers.IO) { CoverArt.pixels(cover, SIDE)?.let(::mainColor) }
            // Картинка не пришла — цвет рисованной обложки, но запоминаем только настоящий
            return picture?.also { known[key] = it } ?: DrawnCover(seed, title).base
        }

        /** Пока новая обложка разбирается, остаются цвета прежней */
        @Composable
        fun of(song: Song?): CoverPalette = of(song?.cover, song?.id ?: "", song?.title ?: "")

        @Composable
        fun of(cover: String?, seed: String, title: String): CoverPalette {
            val isNight = colors.isNight
            var source by remember { mutableIntStateOf(known[cover ?: seed] ?: if (cover == null && seed.isNotEmpty()) DrawnCover(seed, title).base else CALM) }
            LaunchedEffect(cover, seed) { if (seed.isNotEmpty()) source = find(cover, seed, title) }
            return remember(source, isNight) { CoverPalette(source, isNight) }
        }
    }
}

private const val SIDE = 24

/** Главный цвет обложки: насыщенные и светлые точки весят больше, у почти серой картинки — средний цвет */
fun mainColor(pixels: IntArray): Int {
    val vivid = DoubleArray(3)
    val plain = DoubleArray(3)
    var total = 0.0
    for (pixel in pixels) {
        val parts = doubleArrayOf((pixel shr 16 and 255) / 255.0, (pixel shr 8 and 255) / 255.0, (pixel and 255) / 255.0)
        val top = parts.max()
        val saturation = if (top > 0) (top - parts.min()) / top else 0.0
        val weight = saturation * saturation * top + 0.002
        for (index in 0..2) { vivid[index] += parts[index] * weight; plain[index] += parts[index] / pixels.size }
        total += weight
    }
    fun color(parts: DoubleArray, by: Double) = parts.fold(255) { color, part -> (color shl 8) or (part / by * 255).toInt().coerceIn(0, 255) }
    val color = color(vivid, total)
    return if (hueAndSaturation(color).second < 0.12f) color(plain, 1.0) else color
}

/** Тон 0…360 и насыщенность 0…1 */
private fun hueAndSaturation(color: Int): Pair<Float, Float> {
    val red = color shr 16 and 255
    val green = color shr 8 and 255
    val blue = color and 255
    val top = maxOf(red, green, blue)
    val spread = (top - minOf(red, green, blue)).toFloat()
    if (spread == 0f) return 0f to 0f
    val hue = when (top) { red -> (green - blue) / spread; green -> 2 + (blue - red) / spread; else -> 4 + (red - green) / spread } * 60
    return (if (hue < 0) hue + 360 else hue) to spread / top
}

@Composable
fun smooth(color: Color): Color = animateColorAsState(color, tween(500), label = "color").value
