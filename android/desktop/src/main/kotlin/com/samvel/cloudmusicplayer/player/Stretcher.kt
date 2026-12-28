package com.samvel.cloudmusicplayer.player

import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.roundToInt
import kotlin.math.sqrt

/**
 * Скорость без изменения высоты голоса: звук режется на куски по 40 мс, они сдвигаются ближе или дальше друг от друга
 * и плавно сводятся там, где волны совпадают лучше всего (WSOLA). На обычной скорости звук проходит как есть
 */
internal class Stretcher {
    /** Отсчёты обоих каналов вперемежку */
    private var input = ShortArray(Sound.RATE)
    private var count = 0
    /** Хвост прошлого куска: с ним сводится начало следующего */
    private val tail = ShortArray(OVERLAP * 2)
    private var hasTail = false
    /** Лишнее от округления шага */
    private var rest = 0f
    private var output = ShortArray(Sound.RATE)
    private var size = 0

    fun reset() { count = 0; hasTail = false; rest = 0f }

    /** Готовый звук и сколько в нём байт */
    fun work(data: ByteArray, speed: Float): Pair<ByteArray, Int> {
        if (speed == 1f) {
            if (count == 0 && !hasTail) return data to data.size
            val (left, length) = finish()
            return left.copyOf(length) + data to length + data.size
        }
        val fresh = ByteBuffer.wrap(data).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
        if (count + fresh.remaining() > input.size) input = input.copyOf((count + fresh.remaining()) * 2)
        val length = fresh.remaining()
        fresh.get(input, count, length)
        count += length
        size = 0
        val step = speed * (SEQUENCE - OVERLAP)
        while (count / 2 >= maxOf(step.toInt() + 1 + OVERLAP, SEQUENCE) + SEEK) {
            val offset = if (hasTail) best() else 0
            if (hasTail) cross(offset) else emit(input, offset * 2, OVERLAP * 2)
            emit(input, (offset + OVERLAP) * 2, (SEQUENCE - 2 * OVERLAP) * 2)
            System.arraycopy(input, (offset + SEQUENCE - OVERLAP) * 2, tail, 0, tail.size)
            hasTail = true
            val skip = step + rest
            rest = skip - skip.toInt()
            drop(skip.toInt())
        }
        return bytes()
    }

    /** Всё, что осталось внутри, — без изменений */
    fun finish(): Pair<ByteArray, Int> {
        size = 0
        if (hasTail) {
            val offset = if (count / 2 >= OVERLAP + SEEK) best() else 0
            if (count / 2 >= OVERLAP) { cross(offset); emit(input, (offset + OVERLAP) * 2, count - (offset + OVERLAP) * 2) } else emit(tail, 0, tail.size)
        } else emit(input, 0, count)
        reset()
        return bytes()
    }

    private fun drop(frames: Int) { val gone = minOf(frames * 2, count); System.arraycopy(input, gone, input, 0, count - gone); count -= gone }

    private fun emit(source: ShortArray, from: Int, length: Int) {
        if (length <= 0) return
        if (size + length > output.size) output = output.copyOf((size + length) * 2)
        System.arraycopy(source, from, output, size, length)
        size += length
    }

    private fun cross(offset: Int) {
        if (size + tail.size > output.size) output = output.copyOf((size + tail.size) * 2)
        for (frame in 0 until OVERLAP) for (channel in 0..1) {
            val at = frame * 2 + channel
            output[size + at] = ((tail[at] * (OVERLAP - frame) + input[offset * 2 + at] * frame) / OVERLAP).toShort()
        }
        size += tail.size
    }

    /** Где начало следующего куска больше всего похоже на хвост прошлого. Сначала ищем грубо, потом рядом с лучшим — точно */
    private fun best(): Int {
        var best = 0
        var record = Float.NEGATIVE_INFINITY
        fun look(offset: Int, step: Int) {
            var match = 0f
            var energy = 1f
            var at = 0
            while (at < OVERLAP * 2) { val value = input[offset * 2 + at].toFloat(); match += value * tail[at]; energy += value * value; at += step }
            val score = match / sqrt(energy)
            if (score > record) { record = score; best = offset }
        }
        for (offset in 0 until SEEK step 4) look(offset, 4)
        val rough = best
        record = Float.NEGATIVE_INFINITY
        for (offset in (rough - 4).coerceAtLeast(0)..(rough + 4).coerceAtMost(SEEK - 1)) look(offset, 1)
        return best
    }

    private fun bytes(): Pair<ByteArray, Int> {
        val buffer = ByteBuffer.allocate(size * 2).order(ByteOrder.LITTLE_ENDIAN)
        buffer.asShortBuffer().put(output, 0, size)
        return buffer.array() to size * 2
    }

    private companion object {
        val SEQUENCE = (Sound.RATE * 0.040).roundToInt()
        val SEEK = (Sound.RATE * 0.015).roundToInt()
        val OVERLAP = (Sound.RATE * 0.008).roundToInt()
    }
}
