package com.samvel.cloudmusicplayer.phone

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.LinearGradientShader
import androidx.compose.ui.graphics.Paint
import androidx.compose.ui.graphics.RadialGradientShader
import androidx.compose.ui.graphics.Shader
import androidx.compose.ui.graphics.asComposeCanvas
import coil3.PlatformContext
import coil3.SingletonImageLoader
import coil3.request.ImageRequest
import coil3.request.SuccessResult
import coil3.toBitmap
import com.samvel.cloudmusicplayer.core.Covers
import com.samvel.cloudmusicplayer.core.Song
import java.util.Locale
import kotlin.math.min
import org.jetbrains.skia.Bitmap
import org.jetbrains.skia.Canvas
import org.jetbrains.skia.ColorAlphaType
import org.jetbrains.skia.ColorType
import org.jetbrains.skia.Data
import org.jetbrains.skia.EncodedImageFormat
import org.jetbrains.skia.FontMgr
import org.jetbrains.skia.Image
import org.jetbrains.skia.ImageInfo
import org.jetbrains.skia.SamplingMode
import org.jetbrains.skia.Surface
import org.jetbrains.skia.paragraph.Alignment
import org.jetbrains.skia.paragraph.FontCollection
import org.jetbrains.skia.paragraph.Paragraph
import org.jetbrains.skia.paragraph.ParagraphBuilder
import org.jetbrains.skia.paragraph.ParagraphStyle
import org.jetbrains.skia.paragraph.TextStyle
import org.jetbrains.skia.paragraph.TypefaceFontProvider

/** Обложка для песни без картинки: мягкие «солнца» на приглушённом фоне и название. У каждой песни — своя, такая же, как на Android */
class DrawnCover(seed: String, private val title: String) {
    private val hash = seed.codePoints().toArray().fold(5381UL) { hash, code -> hash * 33UL + code.toULong() }
    private val colors = palettes[(hash % palettes.size.toULong()).toInt()]
    val base: Int get() = colors[0]

    private fun part(shift: Int) = ((hash shr shift) % 100UL).toInt() / 100f

    /** `hasTitle` = false — в плеере во весь экран: название и так ниже. `isRound` — кружок исполнителя: название он обрезал бы, поэтому буква */
    fun draw(canvas: Canvas, width: Float, height: Float, hasTitle: Boolean = true, isRound: Boolean = false) {
        val side = min(width, height)
        val target = canvas.asComposeCanvas()
        fun fill(shader: Shader) = target.drawRect(Rect(0f, 0f, width, height), Paint().apply { this.shader = shader })
        fun sun(color: Int, alpha: Float, radius: Float, x: Float, y: Float) = fill(RadialGradientShader(Offset(width * x, height * y), radius, listOf(Color(color).copy(alpha = alpha), Color(color).copy(alpha = 0f))))
        fill(LinearGradientShader(Offset.Zero, Offset(0f, height), listOf(Color(colors[0]), Color(colors[1]))))
        sun(colors[2], 0.85f, side * 0.55f, 0.2f + part(8) * 0.6f, 0.15f + part(16) * 0.35f)
        sun(colors[3], 0.6f, side * 0.5f, 0.15f + part(24) * 0.7f, 0.6f + part(32) * 0.3f)
        if (!hasTitle) return
        val name = title.substringAfter(" - ", title.substringAfter(" — ", title)).trim().ifEmpty { "Без названия" }
        if (side >= 96 * density && !isRound) {
            val inset = side * 0.09f
            write(name, side * 0.105f, width - inset * 2, 3, Alignment.LEFT).run { paint(canvas, inset, height - inset - this.height) }
        } else {
            val letter = name.firstOrNull { it.isLetterOrDigit() }?.toString()?.uppercase(Locale.ROOT) ?: "♪"
            write(letter, side * 0.42f, width, 1, Alignment.CENTER).run { paint(canvas, 0f, (height - this.height) / 2) }
        }
    }

    private fun write(text: String, size: Float, width: Float, lines: Int, side: Alignment): Paragraph {
        val style = ParagraphStyle().apply {
            alignment = side
            maxLinesCount = lines
            ellipsis = "…"
            textStyle = TextStyle().setColor(0xF2FFFFFF.toInt()).setFontSize(size).setFontFamilies(arrayOf("Nunito"))
        }
        return ParagraphBuilder(style, fonts).addText(text).build().layout(width)
    }

    companion object {
        /** Сколько точек экрана в одной условной: зависит от масштаба в параметрах Windows */
        @Volatile var density = 1f

        private val fonts by lazy {
            val heavy = DrawnCover::class.java.getResourceAsStream("/nunito_extrabold.ttf")!!.use { it.readBytes() }
            FontCollection().setAssetFontManager(TypefaceFontProvider().apply { registerTypeface(FontMgr.default.makeFromData(Data.makeFromBytes(heavy)), "Nunito") }).setDefaultFontManager(FontMgr.default)
        }

        private fun rgb(red: Double, green: Double, blue: Double) = (0xFF shl 24) or ((red * 255).toInt() shl 16) or ((green * 255).toInt() shl 8) or (blue * 255).toInt()

        /** Верх, низ, «солнце», второе «солнце» — пастель, на которой читается белый текст */
        private val palettes = listOf(
            intArrayOf(rgb(0.62, 0.58, 0.86), rgb(0.42, 0.38, 0.70), rgb(0.98, 0.78, 0.86), rgb(0.70, 0.84, 0.98)), // сирень
            intArrayOf(rgb(0.46, 0.74, 0.80), rgb(0.26, 0.50, 0.62), rgb(0.86, 0.97, 0.90), rgb(0.62, 0.74, 0.98)), // море
            intArrayOf(rgb(0.52, 0.80, 0.70), rgb(0.28, 0.56, 0.50), rgb(0.97, 0.95, 0.74), rgb(0.70, 0.92, 0.84)), // мята
            intArrayOf(rgb(0.96, 0.70, 0.60), rgb(0.80, 0.46, 0.46), rgb(1.00, 0.90, 0.70), rgb(0.98, 0.66, 0.74)), // персик
            intArrayOf(rgb(0.92, 0.64, 0.76), rgb(0.68, 0.40, 0.60), rgb(1.00, 0.86, 0.86), rgb(0.78, 0.70, 0.98)), // пудра
            intArrayOf(rgb(0.88, 0.76, 0.58), rgb(0.66, 0.52, 0.40), rgb(1.00, 0.94, 0.76), rgb(0.96, 0.74, 0.62)), // песок
            intArrayOf(rgb(0.58, 0.72, 0.94), rgb(0.34, 0.48, 0.80), rgb(0.90, 0.94, 1.00), rgb(0.96, 0.78, 0.88)), // небо
            intArrayOf(rgb(0.70, 0.78, 0.56), rgb(0.46, 0.56, 0.36), rgb(0.98, 0.94, 0.70), rgb(0.66, 0.86, 0.70)), // олива
        )
    }
}

/** Обложка картинкой: для карточки Windows и цвета плеера */
object CoverArt {
    /** Адреса, по которым ищем картинку: у YouTube большие обложки есть не у всех */
    fun addresses(cover: String, pixels: Int): List<String> = if (Covers.isYouTube(cover)) Covers.youTubeChain(cover, pixels) else listOf(Covers.sized(cover, pixels) ?: cover)

    /** Квадратная картинка не больше `pixels`; null — адреса нет или он не ответил */
    private suspend fun load(cover: String, pixels: Int): Image? {
        for (address in addresses(cover, pixels)) {
            val request = ImageRequest.Builder(PlatformContext.INSTANCE).data(address).build()
            val image = (SingletonImageLoader.get(PlatformContext.INSTANCE).execute(request) as? SuccessResult)?.image ?: continue
            return Image.makeFromBitmap(image.toBitmap())
        }
        return null
    }

    private fun square(source: Image, side: Int): Surface = Surface.makeRasterN32Premul(side, side).apply {
        val edge = min(source.width, source.height).toFloat()
        val cut = org.jetbrains.skia.Rect.makeXYWH((source.width - edge) / 2, (source.height - edge) / 2, edge, edge)
        // Сильно уменьшенная картинка без промежуточных размеров получилась бы из случайных точек
        canvas.drawImageRect(source, cut, org.jetbrains.skia.Rect.makeWH(side.toFloat(), side.toFloat()), SamplingMode.MITCHELL.takeIf { edge < side * 2 } ?: org.jetbrains.skia.FilterMipmap(org.jetbrains.skia.FilterMode.LINEAR, org.jetbrains.skia.MipmapMode.LINEAR), null, true)
    }

    /** Файл картинки для карточки Windows. Настоящей обложки нет — рисованная */
    suspend fun file(song: Song, side: Int = 300): ByteArray? {
        val surface = song.cover?.let { load(it, side) }?.let { square(it, side) }
            ?: Surface.makeRasterN32Premul(side, side).apply { DrawnCover(song.id, song.title).draw(canvas, side.toFloat(), side.toFloat(), hasTitle = false) }
        return surface.makeImageSnapshot().encodeToData(EncodedImageFormat.PNG)?.bytes
    }

    /** Обложка, ужатая до нескольких точек: по ним подбирается цвет плеера */
    suspend fun pixels(cover: String, side: Int): IntArray? {
        val small = square(load(cover, 200) ?: return null, side).makeImageSnapshot()
        val info = ImageInfo(side, side, ColorType.BGRA_8888, ColorAlphaType.UNPREMUL)
        val bitmap = Bitmap().apply { allocPixels(info) }
        if (!small.readPixels(bitmap)) return null
        val bytes = bitmap.readPixels(info, side * 4) ?: return null
        val colors = java.nio.ByteBuffer.wrap(bytes).order(java.nio.ByteOrder.LITTLE_ENDIAN).asIntBuffer()
        return IntArray(side * side) { colors.get(it) }
    }
}
