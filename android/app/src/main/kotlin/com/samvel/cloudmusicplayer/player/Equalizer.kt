package com.samvel.cloudmusicplayer.player

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor.AudioFormat
import androidx.media3.common.audio.AudioProcessor.StreamMetadata
import androidx.media3.common.audio.AudioProcessor.UnhandledAudioFormatException
import androidx.media3.common.audio.BaseAudioProcessor
import com.samvel.cloudmusicplayer.core.Core
import java.nio.ByteBuffer
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt

/** Готовая настройка эквалайзера */
class EqualizerPreset(val id: String, val title: String, vararg gains: Double) {
    val gains = FloatArray(Equalizer.BANDS) { gains.getOrElse(it) { 0.0 }.toFloat() }
}

/** 10 полос от 32 Гц до 16 кГц. Меняет экран, слушает `SoundShaper` в потоке звука */
object Equalizer {
    const val BANDS = 10
    const val LIMIT = 12f
    const val CUSTOM = "custom"
    val frequencies = floatArrayOf(32f, 64f, 125f, 250f, 500f, 1000f, 2000f, 4000f, 8000f, 16000f)
    val labels = listOf("32", "64", "125", "250", "500", "1K", "2K", "4K", "8K", "16K")

    val presets = listOf(
        EqualizerPreset("flat", "Ровно"),
        EqualizerPreset("bass", "Больше басов", 6.0, 5.5, 4.5, 3.0, 1.0),
        EqualizerPreset("lessBass", "Меньше басов", -6.0, -5.0, -4.0, -2.5, -1.0),
        EqualizerPreset("treble", "Больше высоких", 0.0, 0.0, 0.0, 0.0, 0.0, 1.0, 2.5, 4.0, 5.0, 5.5),
        EqualizerPreset("lessTreble", "Меньше высоких", 0.0, 0.0, 0.0, 0.0, 0.0, -1.0, -2.5, -4.0, -5.0, -6.0),
        EqualizerPreset("vocal", "Голос", -2.0, -2.0, -1.0, 1.0, 3.0, 4.0, 3.5, 2.0, 0.5, -0.5),
        EqualizerPreset("pop", "Поп", -1.0, 0.0, 1.5, 2.5, 3.0, 2.0, 0.5, -0.5, -0.5, -1.0),
        EqualizerPreset("rock", "Рок", 4.5, 3.5, 2.5, 1.0, -0.5, -1.0, 0.5, 2.5, 3.5, 4.0),
        EqualizerPreset("hiphop", "Хип-хоп", 5.0, 4.5, 2.0, 2.5, -0.5, -1.0, 0.5, -0.5, 1.5, 2.5),
        EqualizerPreset("electronic", "Электроника", 4.5, 4.0, 1.5, 0.0, -1.5, 1.5, 0.5, 1.0, 4.0, 4.5),
        EqualizerPreset("rnb", "R&B", 2.5, 6.0, 5.0, 1.5, -2.0, -1.5, 2.0, 2.5, 3.0, 3.5),
        EqualizerPreset("jazz", "Джаз", 3.0, 2.0, 1.0, 2.0, -1.5, -1.5, 0.0, 1.0, 2.0, 3.0),
        EqualizerPreset("classical", "Классика", 4.0, 3.0, 2.5, 2.0, -1.0, -1.0, 0.0, 2.0, 3.0, 3.5),
        EqualizerPreset("acoustic", "Акустика", 4.0, 4.0, 3.0, 1.0, 1.5, 1.5, 3.0, 3.5, 3.0, 2.0),
        EqualizerPreset("speaker", "Динамик телефона", 0.0, 3.0, 4.5, 3.5, 1.5, 0.0, 0.0, 0.5, 0.0, -1.0),
    )

    var isEnabled by mutableStateOf(Core.prefs.bool("equalizerEnabled", false))
        private set
    var preset by mutableStateOf(Core.prefs.get("equalizerPreset") ?: "flat")
        private set
    private var custom = Core.prefs.get("equalizerCustomGains")?.split(",")?.map { it.toFloatOrNull() ?: 0f }.let { saved -> FloatArray(BANDS) { saved?.getOrNull(it) ?: 0f } }
    var gains by mutableStateOf(presets.firstOrNull { it.id == preset }?.gains ?: custom)
        private set

    val title: String get() = if (!isEnabled) "Выключен" else presets.firstOrNull { it.id == preset }?.title ?: "Своя настройка"

    fun toggle() { isEnabled = !isEnabled; save() }
    fun select(chosen: EqualizerPreset) { preset = chosen.id; gains = chosen.gains; isEnabled = true; save() }
    fun selectCustom() { preset = CUSTOM; gains = custom; isEnabled = true; save() }

    /** Полосу подвинули рукой — настройка становится своей */
    fun setGain(band: Int, value: Float) {
        gains = gains.copyOf().also { it[band] = (value.coerceIn(-LIMIT, LIMIT) * 2).roundToInt() / 2f }
        custom = gains
        preset = CUSTOM
        isEnabled = true
        save()
    }

    fun reset() { custom = FloatArray(BANDS); preset = CUSTOM; gains = custom; save() }

    private fun save() {
        Core.prefs.put("equalizerEnabled", isEnabled.toString())
        Core.prefs.put("equalizerPreset", preset)
        Core.prefs.put("equalizerCustomGains", custom.joinToString(","))
        publish()
    }

    /** Что сейчас слышно: снимок для потока звука */
    @Volatile var target: FloatArray = FloatArray(BANDS)
        private set

    fun publish() { target = if (isEnabled) gains.copyOf() else FloatArray(BANDS) }
    init { publish() }
}

/**
 * Обработка звука перед динамиком: эквалайзер, одинаковая громкость песен и уровень для «живой» полосы в плеере.
 * Всё меняется плавно, без щелчков. Работает для всего, что играет: песен, скачанного и эфира
 */
class SoundShaper : BaseAudioProcessor() {
    private var channels = 2
    private var rate = 44_100
    private val current = FloatArray(Equalizer.BANDS)
    /** b0, b1, b2, a1, a2 на полосу */
    private val filters = Array(Equalizer.BANDS) { FloatArray(5) }
    private var memory = Array(2) { FloatArray(Equalizer.BANDS * 2) }
    private var preamp = 1f
    private var gain = 1f

    override fun onConfigure(input: AudioFormat): AudioFormat {
        if (input.encoding != C.ENCODING_PCM_16BIT) throw UnhandledAudioFormatException(input)
        return input
    }

    override fun onFlush(metadata: StreamMetadata) {
        channels = max(1, inputAudioFormat.channelCount)
        if (rate != inputAudioFormat.sampleRate && inputAudioFormat.sampleRate > 0) { rate = inputAudioFormat.sampleRate; current.fill(0f) }
        memory = Array(channels) { FloatArray(Equalizer.BANDS * 2) }
        gain = volume
    }

    override fun queueInput(input: ByteBuffer) {
        val size = input.remaining()
        if (size == 0) return
        val output = replaceOutputBuffer(size)
        val frames = size / 2 / channels
        val goal = Equalizer.target
        val step = 36f * frames / rate
        var boost = 0f
        var isActive = false
        for (band in goal.indices) {
            val old = current[band]
            val delta = goal[band] - old
            if (delta != 0f) current[band] = if (abs(delta) <= step) goal[band] else old + if (delta > 0) step else -step
            if (abs(current[band]) > 0.01f) {
                if (delta != 0f || filters[band][0] == 0f) filters[band] = filter(band, current[band])
                isActive = true
                boost = max(boost, current[band])
            } else if (abs(old) > 0.01f) {
                filters[band].fill(0f)
                for (channel in memory) { channel[band * 2] = 0f; channel[band * 2 + 1] = 0f }
            }
        }
        // Усилили полосу — общая громкость чуть ниже, чтобы громкие места не хрипели
        val preampGoal = if (isActive) 10f.pow(-0.5f * boost / 20f) else 1f
        val from = preamp * gain
        val gainStep = 2f * frames / rate
        gain += (volume - gain).coerceIn(-gainStep, gainStep)
        preamp = preampGoal
        val to = preamp * gain
        var energy = 0.0
        val base = input.position()
        for (channel in 0 until channels) {
            val state = memory[channel]
            for (frame in 0 until frames) {
                val at = base + (frame * channels + channel) * 2
                var x = input.getShort(at).toFloat()
                if (isActive) for (band in filters.indices) {
                    val f = filters[band]
                    if (f[0] == 0f) continue
                    val y = f[0] * x + state[band * 2]
                    state[band * 2] = f[1] * x - f[3] * y + state[band * 2 + 1]
                    state[band * 2 + 1] = f[2] * x - f[4] * y
                    x = y
                }
                x *= from + (to - from) * frame / frames
                if (channel == 0) energy += x * x
                // Усиленные полосы могли выйти за край — мягкий предел вместо треска. Без эквалайзера звук не трогаем
                val limited = if (!isActive) x.coerceIn(-MAX, MAX) else if (abs(x) <= SOFT) x else (SOFT + (MAX - SOFT) * (1 - 1 / (1 + (abs(x) - SOFT) / (MAX - SOFT)))) * if (x < 0) -1 else 1
                output.putShort((frame * channels + channel) * 2, limited.toInt().toShort())
            }
            for (index in state.indices) if (!state[index].isFinite()) state[index] = 0f
        }
        val loudness = 20 * log10(sqrt(energy / max(1, frames)) / MAX + 1e-6)
        level = ((loudness + 42) / 36).coerceIn(0.0, 1.0).toFloat()
        input.position(input.limit())
        output.position(frames * channels * 2)
        output.flip()
    }

    private fun filter(band: Int, decibels: Float): FloatArray {
        val w = 2 * PI * min(Equalizer.frequencies[band].toDouble(), rate * 0.45) / rate
        val a = 10.0.pow(decibels / 40.0)
        val c = cos(w)
        val s = sin(w)
        val values = when (band) {
            0, Equalizer.BANDS - 1 -> {
                // Края — «полки»
                val root = 2 * sqrt(a) * s / 2 * sqrt(2.0)
                val sign = if (band == 0) 1 else -1
                doubleArrayOf(
                    a * ((a + 1) - sign * (a - 1) * c + root), sign * 2 * a * ((a - 1) - sign * (a + 1) * c), a * ((a + 1) - sign * (a - 1) * c - root),
                    (a + 1) + sign * (a - 1) * c + root, -sign * 2 * ((a - 1) + sign * (a + 1) * c), (a + 1) + sign * (a - 1) * c - root,
                )
            }
            else -> {
                val alpha = s / (2 * 1.1)
                doubleArrayOf(1 + alpha * a, -2 * c, 1 - alpha * a, 1 + alpha / a, -2 * c, 1 - alpha / a)
            }
        }
        return FloatArray(5) { index -> (values[if (index < 3) index else index + 1] / values[3]).toFloat() }
    }

    companion object {
        private const val MAX = 32767f
        private const val SOFT = 26_000f
        /** Громкость звучащей песни: тихие и громкие записи выравниваются */
        @Volatile var volume = 1f
        /** Насколько громко звучит сейчас: 0…1 */
        @Volatile var level = 0f
            private set
    }
}
