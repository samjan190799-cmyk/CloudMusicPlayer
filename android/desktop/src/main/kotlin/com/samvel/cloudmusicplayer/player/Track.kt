package com.samvel.cloudmusicplayer.player

import androidx.media3.common.MediaItem
import com.samvel.cloudmusicplayer.core.Core
import java.io.EOFException
import java.io.IOException
import java.io.InterruptedIOException
import kotlin.concurrent.thread
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.runBlocking

/** 20 мс готового звука. `time` — место в песне, мс; `title` — станция сообщила новую песню; `turn` — после какой по счёту перемотки */
internal class Piece(val data: ByteArray, val time: Long, val title: String?, val turn: Int)

/** Песню перемотали или закрыли: чтение и раскодирование прекращаем */
private class Wake : InterruptedIOException()

/**
 * Открытая песня или станция. Свой поток достаёт байты, раскодирует и складывает готовый звук; его по кусочку забирает `Speaker`.
 * Запас полон — поток ждёт. `Thread.interrupt()` здесь не зовём никогда: он закрывает файл, который читают
 */
internal class Track(val item: MediaItem, from: Long, /** Можно ли загружать дальше самого начала */ isUrgent: Boolean, /** Зовётся из любого потока */ private val changed: () -> Unit) {
    private val lock = Object()
    private val ready = ArrayDeque<Piece>()
    /** Сколько кусочков держать наготове. У эфира больше: он не ждёт, пока связь наладится */
    private val limit = (if (item.isLive) 30_000 else 5_000) / Sound.PIECE_MS
    /** Куда перемотать */
    private var target: Long? = from.takeIf { it > 0 && !item.isLive }
    private var title: String? = null
    private var isClosed = false
    /** Раскодирование идёт: перемотка может его прервать */
    private var isRunning = false
    /** Раскодирован хоть один кусочек */
    private var hasSound = false
    private val job = Job()
    @Volatile private var bytes: SongBytes? = null
    @Volatile private var air: Air? = null
    @Volatile private var isHurried = isUrgent

    /** Номер перемотки: кусочки со старого места узнаём по нему */
    @Volatile var turn = 0
        private set
    /** Длина песни, мс; null — неизвестна */
    @Volatile var duration: Long? = null
        private set
    /** Звук раскодирован до конца */
    @Volatile var isOver = false
        private set
    /** Дальше звука не будет: ошибка */
    @Volatile var error: Throwable? = null
        private set
    /** Сообщить, когда столько кусочков будет готово */
    @Volatile var wanted = START
    /** Песня вся на диске: пора готовить следующую */
    val isLoaded: Boolean get() = bytes?.let { it.loaded(0) >= it.size } ?: (isOver || error != null)
    /** Сколько звука готово, мс */
    val stock: Long get() = synchronized(lock) { ready.size.toLong() * Sound.PIECE_MS }
    /** Хватает ли звука, чтобы играть */
    val isReady: Boolean get() = synchronized(lock) { ready.size >= wanted || ready.size >= limit || isOver }
    /** До какого места песня загружена, мс: считаем по байтам, записи почти ровные */
    fun loaded(now: Long, length: Long): Long {
        val open = bytes ?: return now
        val from = open.size * now / length
        return open.loaded(from) * length / open.size
    }
    /** Из песни уже что-то прозвучало */
    @Volatile var isHeard = false
        private set
    val isEmpty: Boolean get() = synchronized(lock) { ready.isEmpty() }

    private val worker = thread(name = "Раскодирование", isDaemon = true) { work() }

    /** Следующий кусочек; null — пока нет. Зовёт `Speaker` */
    fun take(): Piece? = synchronized(lock) { ready.removeFirstOrNull()?.also { isHeard = true; lock.notifyAll() } }

    /** Песня из очереди заиграла: теперь её можно загружать дальше начала */
    fun hurry() { isHurried = true; bytes?.hurry() }

    fun seek(milliseconds: Long) {
        synchronized(lock) {
            turn += 1
            // Недалеко вперёд — нужное уже раскодировано
            val first = ready.firstOrNull()
            if (target == null && first != null && milliseconds >= first.time && milliseconds < ready.last().time) {
                while (ready.first().time + Sound.PIECE_MS <= milliseconds) ready.removeFirst()
                for (index in ready.indices) ready[index] = ready[index].run { Piece(data, time, title, this@Track.turn) }
            } else {
                target = milliseconds
                ready.clear()
                isOver = false
                error = null
            }
            lock.notifyAll()
        }
        bytes?.wake()
    }

    fun close() {
        synchronized(lock) { isClosed = true; ready.clear(); lock.notifyAll() }
        job.cancel()
        air?.close()
        bytes?.wake()
    }

    private fun check() { synchronized(lock) { if (isClosed || (isRunning && target != null)) throw Wake() } }

    private fun put(data: ByteArray, time: Long) {
        val size = synchronized(lock) {
            while (ready.size >= limit && !isClosed && target == null) lock.wait()
            if (isClosed || target != null) throw Wake()
            ready += Piece(data, time, title, turn)
            hasSound = true
            title = null
            ready.size
        }
        if (size == wanted || size == limit) changed()
    }

    private fun work() {
        var decoder: Decoder? = null
        try {
            var broken = 0
            while (true) {
                try {
                    decoder = decoder ?: open()
                    val place = synchronized(lock) { isRunning = true; target.also { target = null } }
                    if (place != null && decoder.canSeek) decoder.seek(place.coerceAtMost((decoder.duration ?: place) - 1).coerceAtLeast(0))
                    decoder.run()
                    finish(null)
                } catch (e: Throwable) {
                    when {
                        e.isWake() -> Unit
                        // В эфире бывают битые куски: начинаем разбирать с этого же места заново
                        item.isLive && e is IllegalStateException && generateSequence<Throwable>(e) { it.cause }.none { it is IOException } && ++broken < 20 -> {
                            Core.log("Эфир: сбился разбор звука — ${e.message}")
                            decoder?.close()
                            decoder = air?.let { Decoder.air(it.stream, it.type, ::put) }
                            continue
                        }
                        item.isLive && generateSequence(e) { it.cause }.any { it is EOFException } -> finish(null)
                        else -> finish(e)
                    }
                }
                synchronized(lock) {
                    isRunning = false
                    // Песня раскодирована вся, но её ещё могут перемотать назад
                    while (!isClosed && target == null) lock.wait()
                    if (isClosed) return
                }
            }
        } finally {
            runCatching { decoder?.close() }
            bytes?.close()
            air?.close()
        }
    }

    private fun open(): Decoder {
        if (item.isLive) {
            val opened = Air(item.address, item.isHls, titled = { synchronized(lock) { title = it } }, ::check).also { air = it; it.open() }
            return Decoder.air(opened.stream, opened.type, ::put)
        }
        val found = try { runBlocking(job) { SongSource.open(item.address, ::check) } } catch (e: CancellationException) { throw Wake().apply { initCause(e) } }
        bytes = found
        if (isHurried) found.hurry()
        return Decoder.song(found, ::check, ::put).also { duration = it.duration; changed() }
    }

    private fun finish(problem: Throwable?) {
        synchronized(lock) {
            if (isClosed || target != null) return
            // Станция закрыла связь, не дав ни кусочка звука, — это отказ, а не конец передачи
            val reason = problem ?: IOException("станция не отвечает").takeIf { item.isLive && !hasSound }
            if (reason == null) isOver = true else error = reason
        }
        changed()
    }

    private fun Throwable.isWake() = generateSequence(this) { it.cause }.any { it is Wake } || synchronized(lock) { isClosed }

    companion object {
        /** С таким запасом начинаем играть, а после заминки — с большим */
        const val START = 200 / Sound.PIECE_MS
        const val AFTER_PAUSE = 1_500 / Sound.PIECE_MS
    }
}
