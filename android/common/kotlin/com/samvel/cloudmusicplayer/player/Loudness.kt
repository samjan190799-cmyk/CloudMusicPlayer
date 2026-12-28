package com.samvel.cloudmusicplayer.player

import com.samvel.cloudmusicplayer.core.Core
import com.samvel.cloudmusicplayer.core.SoundException
import com.samvel.cloudmusicplayer.core.Stream
import java.io.IOException
import java.util.concurrent.ConcurrentHashMap

/** Звука у песни нет или до него не добраться: повторять тот же запрос бесполезно */
class SoundFailure(val problem: SoundException) : IOException(problem.message, problem)

/** Сколько места отдано песням, которые уже звучали. Новый размер действует со следующего запуска */
object CacheSize {
    const val KEY = "songCacheMegabytes"
    val all = listOf(250, 500, 1000, 2000)
    val megabytes: Int get() = Core.prefs.int(KEY) ?: 500

    /** Имя записи во временной памяти. У одного ролика бывают разные дорожки — куски разных файлов смешивать нельзя */
    fun key(videoId: String, stream: Stream) = "$videoId ${if (stream.isOpus) "opus" else "aac"} ${stream.length ?: 0}"
}

/** Насколько запись громче обычного — YouTube говорит это вместе со ссылкой. Нужна одинаковая громкость песен */
object Loudness {
    private const val FILE = "Loudness.json"
    private val values: ConcurrentHashMap<String, Double> by lazy {
        val saved = Core.files.read(FILE)?.lines()?.mapNotNull { line -> line.split(' ').takeIf { it.size == 2 }?.let { (id, value) -> value.toDoubleOrNull()?.let { id to it } } }
        ConcurrentHashMap(saved.orEmpty().toMap())
    }

    fun remember(videoId: String, decibels: Double?) {
        if (decibels == null || values.put(videoId, decibels) == decibels) return
        Core.files.write(FILE, values.entries.take(3000).joinToString("\n") { "${it.key} ${it.value}" })
    }

    /** Громкие записи становятся тише. Тихие не усиливаем: вместе с ними выросли бы и шумы */
    fun volume(videoId: String?): Float {
        if (!Core.prefs.bool("loudnessNormalization", true)) return 1f
        val decibels = videoId?.let(values::get) ?: return 1f
        return Math.pow(10.0, -decibels.coerceIn(0.0, 12.0) / 20).toFloat()
    }
}
