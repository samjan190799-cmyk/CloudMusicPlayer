package com.samvel.cloudmusicplayer.phone

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.RadialGradient
import android.graphics.RectF
import android.graphics.Shader
import android.net.Uri
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import android.text.TextUtils
import androidx.core.content.res.ResourcesCompat
import androidx.core.graphics.createBitmap
import androidx.core.graphics.scale
import androidx.media3.common.util.BitmapLoader
import coil3.SingletonImageLoader
import coil3.request.ImageRequest
import coil3.request.SuccessResult
import coil3.request.allowHardware
import coil3.toBitmap
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import com.samvel.cloudmusicplayer.R
import com.samvel.cloudmusicplayer.app
import com.samvel.cloudmusicplayer.core.Core
import com.samvel.cloudmusicplayer.core.Covers
import com.samvel.cloudmusicplayer.core.Song
import java.util.Locale
import kotlin.math.max
import kotlin.math.min
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.guava.future

/** Обложка для песни без картинки: мягкие «солнца» на приглушённом фоне и название. У каждой песни — своя, всегда одна и та же */
class DrawnCover(seed: String, private val title: String) {
    private val hash = seed.codePoints().toArray().fold(5381UL) { hash, code -> hash * 33UL + code.toULong() }
    private val colors = palettes[(hash % palettes.size.toULong()).toInt()]
    val base: Int get() = colors[0]

    private fun part(shift: Int) = ((hash shr shift) % 100UL).toInt() / 100f

    /** `hasTitle` = false — в плеере во весь экран: название и так ниже */
    fun draw(canvas: Canvas, width: Float, height: Float, hasTitle: Boolean = true) {
        val side = min(width, height)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.DITHER_FLAG)
        paint.shader = LinearGradient(0f, 0f, 0f, height, colors[0], colors[1], Shader.TileMode.CLAMP)
        canvas.drawRect(0f, 0f, width, height, paint)
        fun sun(color: Int, alpha: Float, radius: Float, x: Float, y: Float) {
            paint.shader = RadialGradient(width * x, height * y, radius, fade(color, alpha), fade(color, 0f), Shader.TileMode.CLAMP)
            canvas.drawRect(0f, 0f, width, height, paint)
        }
        sun(colors[2], 0.85f, side * 0.55f, 0.2f + part(8) * 0.6f, 0.15f + part(16) * 0.35f)
        sun(colors[3], 0.6f, side * 0.5f, 0.15f + part(24) * 0.7f, 0.6f + part(32) * 0.3f)
        val text = TextPaint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.WHITE; alpha = 242; typeface = heavy }
        val name = title.substringAfter(" - ", title.substringAfter(" — ", title)).trim().ifEmpty { "Без названия" }
        if (side >= 96 * density && hasTitle) {
            text.textSize = side * 0.105f
            val inset = side * 0.09f
            val layout = StaticLayout.Builder.obtain(name, 0, name.length, text, (width - inset * 2).toInt()).setAlignment(Layout.Alignment.ALIGN_NORMAL)
                .setMaxLines(3).setEllipsize(TextUtils.TruncateAt.END).build()
            canvas.save()
            canvas.translate(inset, height - inset - layout.height)
            layout.draw(canvas)
            canvas.restore()
        } else if (hasTitle) {
            text.textSize = side * 0.42f
            text.textAlign = Paint.Align.CENTER
            val letter = name.firstOrNull { it.isLetterOrDigit() }?.toString()?.uppercase(Locale.ROOT) ?: "♪"
            canvas.drawText(letter, width / 2, height / 2 - (text.ascent() + text.descent()) / 2, text)
        }
    }

    fun bitmap(pixels: Int, hasTitle: Boolean = true): Bitmap = createBitmap(pixels, pixels).also { draw(Canvas(it), pixels.toFloat(), pixels.toFloat(), hasTitle) }

    private companion object {
        val density: Float by lazy { app.resources.displayMetrics.density }
        val heavy by lazy { ResourcesCompat.getFont(app, R.font.nunito_extrabold) }
        fun fade(color: Int, alpha: Float) = Color.argb((alpha * 255).toInt(), Color.red(color), Color.green(color), Color.blue(color))
        fun rgb(red: Double, green: Double, blue: Double) = Color.rgb((red * 255).toInt(), (green * 255).toInt(), (blue * 255).toInt())

        /** Верх, низ, «солнце», второе «солнце» — пастель, на которой читается белый текст */
        val palettes = listOf(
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

val Song.drawnCover: DrawnCover get() = DrawnCover(id, title)

/** Обложка картинкой: для шторки, экрана блокировки, виджета и цвета плеера */
object CoverArt : BitmapLoader {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO + Core.safety)

    fun address(song: Song): Uri = Uri.Builder().scheme("cover").authority("song").appendQueryParameter("seed", song.id).appendQueryParameter("title", song.title)
        .apply { song.cover?.let { appendQueryParameter("url", it) } }.build()

    override fun supportsMimeType(mimeType: String): Boolean = true
    override fun decodeBitmap(data: ByteArray): ListenableFuture<Bitmap> = Futures.immediateFuture(BitmapFactory.decodeByteArray(data, 0, data.size))
    override fun loadBitmap(uri: Uri): ListenableFuture<Bitmap> = scope.future {
        val cover = uri.getQueryParameter("url") ?: uri.toString().takeIf { it.startsWith("http") }
        load(cover, 600) ?: DrawnCover(uri.getQueryParameter("seed") ?: "", uri.getQueryParameter("title") ?: "").bitmap(400)
    }

    /** Адреса, по которым ищем картинку: у YouTube большие обложки есть не у всех */
    fun addresses(cover: String, pixels: Int): List<String> = if (Covers.isYouTube(cover)) Covers.youTubeChain(cover, pixels) else listOf(Covers.sized(cover, pixels) ?: cover)

    /** Квадратная картинка; null — адреса нет или он не ответил */
    suspend fun load(cover: String?, pixels: Int): Bitmap? {
        for (address in addresses(cover ?: return null, pixels)) {
            val request = ImageRequest.Builder(app).data(address).allowHardware(false).build()
            val image = (SingletonImageLoader.get(app).execute(request) as? SuccessResult)?.image ?: continue
            return square(image.toBitmap(), pixels)
        }
        return null
    }

    private fun square(source: Bitmap, pixels: Int): Bitmap {
        val side = min(source.width, source.height)
        val cut = if (source.width == source.height) source else Bitmap.createBitmap(source, (source.width - side) / 2, (source.height - side) / 2, side, side)
        return if (side <= pixels) cut else cut.scale(pixels, pixels)
    }

    /** Скруглённая — для виджета: старые телефоны сами углы картинке не скругляют */
    fun rounded(source: Bitmap, radius: Float): Bitmap {
        val result = createBitmap(source.width, source.height)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { shader = BitmapShader(source, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP) }
        val corner = source.width * radius
        Canvas(result).drawRoundRect(RectF(0f, 0f, source.width.toFloat(), source.height.toFloat()), corner, corner, paint)
        return result
    }

    /** Главный цвет обложки: насыщенные и светлые точки весят больше, у почти серой картинки — средний цвет */
    fun mainColor(bitmap: Bitmap): Int {
        val side = 24
        val small = createBitmap(side, side)
        Canvas(small).drawBitmap(bitmap, Matrix().apply { setScale(side / bitmap.width.toFloat(), side / bitmap.height.toFloat()) }, Paint(Paint.FILTER_BITMAP_FLAG))
        val pixels = IntArray(side * side).also { small.getPixels(it, 0, side, 0, 0, side, side) }
        val vivid = DoubleArray(3)
        val plain = DoubleArray(3)
        var total = 0.0
        for (pixel in pixels) {
            val parts = doubleArrayOf(Color.red(pixel) / 255.0, Color.green(pixel) / 255.0, Color.blue(pixel) / 255.0)
            val top = max(parts[0], max(parts[1], parts[2]))
            val low = min(parts[0], min(parts[1], parts[2]))
            val saturation = if (top > 0) (top - low) / top else 0.0
            val weight = saturation * saturation * top + 0.002
            for (index in 0..2) { vivid[index] += parts[index] * weight; plain[index] += parts[index] / pixels.size }
            total += weight
        }
        fun color(parts: DoubleArray, by: Double) = Color.rgb((parts[0] / by * 255).toInt(), (parts[1] / by * 255).toInt(), (parts[2] / by * 255).toInt())
        val color = color(vivid, total)
        val hsv = FloatArray(3).also { Color.colorToHSV(color, it) }
        return if (hsv[1] < 0.12f) color(plain, 1.0) else color
    }
}
