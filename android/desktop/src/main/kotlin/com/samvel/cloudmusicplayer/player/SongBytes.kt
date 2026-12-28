package com.samvel.cloudmusicplayer.player

import com.samvel.cloudmusicplayer.core.Core
import com.samvel.cloudmusicplayer.core.Downloader
import com.samvel.cloudmusicplayer.core.Http
import com.samvel.cloudmusicplayer.core.SoundException
import com.samvel.cloudmusicplayer.core.Stream
import com.samvel.cloudmusicplayer.core.StreamFinder
import com.samvel.cloudmusicplayer.core.YouTubeLinks
import com.samvel.cloudmusicplayer.core.await
import java.io.File
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.channels.FileChannel
import java.nio.file.StandardOpenOption
import java.util.TreeMap
import java.util.concurrent.CopyOnWriteArrayList
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import okhttp3.Call
import okhttp3.Request

/** Песня как набор байтов: читать можно с любого места */
internal interface SongBytes {
    val size: Long
    /** Сколько прочитано. Чего ещё нет — ждём; `check` зовём перед ожиданием и во время него: он прерывает чтение исключением */
    fun read(position: Long, target: ByteArray, offset: Int, length: Int, check: () -> Unit): Int
    /** До какого места байты уже здесь, если считать от `position` */
    fun loaded(position: Long): Long
    /** Песня играет, а не ждёт очереди: можно загружать дальше начала */
    fun hurry() = Unit
    /** Кто ждёт байтов, пусть проверит, не пора ли прекратить */
    fun wake() = Unit
    fun close()
}

/** Скачанная песня или та, что уже звучала целиком */
internal class FileBytes(file: File) : SongBytes {
    // Файл, открытый так, Windows позволяет удалить: песня дочитается до конца
    private val channel = FileChannel.open(file.toPath(), StandardOpenOption.READ)
    override val size: Long = channel.size()
    override fun read(position: Long, target: ByteArray, offset: Int, length: Int, check: () -> Unit): Int { check(); return channel.read(ByteBuffer.wrap(target, offset, length), position) }
    override fun loaded(position: Long) = size
    override fun close() = channel.close()
}

/**
 * Песня, которая загружается с YouTube: куски по мере прихода ложатся на своё место в файле временной памяти, оттуда их читает плеер.
 * googlevideo отдаёт по 1 МБ: запрос файла целиком идёт со скоростью звука или получает отказ. Вперёд берём две минуты —
 * короткие обрывы связи не слышны, а пропущенная песня не скачивается целиком
 */
internal class Draft(val videoId: String, val key: String, private var stream: Stream, private val file: File, private val whole: File) {
    private inner class Reader : SongBytes {
        @Volatile var place = 0L
        @Volatile var isUrgent = false
        override val size get() = this@Draft.size
        override fun read(position: Long, target: ByteArray, offset: Int, length: Int, check: () -> Unit): Int = this@Draft.read(this, position, target, offset, length, check)
        override fun loaded(position: Long): Long = synchronized(ranges) { end(position) }
        override fun hurry() { isUrgent = true; demand.trySend(Unit) }
        override fun wake() = synchronized(ranges) { (ranges as Object).notifyAll() }
        override fun close() = left(this)
    }

    private val channel = FileChannel.open(file.toPath(), StandardOpenOption.CREATE, StandardOpenOption.TRUNCATE_EXISTING, StandardOpenOption.READ, StandardOpenOption.WRITE)
    /** Что уже загружено: начало → конец. Обычно это один кусок, после перемоток — несколько */
    private val ranges = TreeMap<Long, Long>()
    private val readers = CopyOnWriteArrayList<Reader>()
    private val demand = Channel<Unit>(Channel.CONFLATED)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO + Core.safety)
    private var loading: Job? = null
    @Volatile private var call: Call? = null
    /** Конец куска, который идёт сейчас */
    @Volatile private var chunkEnd = 0L
    private var problem: IOException? = null
    /** Сколько раз песню перематывали туда, где ещё пусто: кусок, начатый до этого, больше не нужен */
    @Volatile private var turn = 0
    /** Кто-то стоит и ждёт байтов прямо сейчас */
    @Volatile private var isAwaited = false
    @Volatile var size = stream.length ?: Long.MAX_VALUE
        private set
    @Volatile var isWhole = false
        private set
    /** Когда песню слушали в последний раз */
    @Volatile var used = Core.now()
        private set
    val isIdle get() = readers.isEmpty()
    private val ahead = (stream.bitrate.coerceIn(48_000, 320_000) / 8 * 120).toLong()

    fun open(): SongBytes {
        val reader = Reader()
        readers += reader
        synchronized(ranges) { problem = null }
        if (!isWhole && loading?.isActive != true) loading = scope.launch { load() }
        return reader
    }

    /** Размер назван не всегда: тогда его скажет первый кусок */
    fun awaitSize(check: () -> Unit) {
        synchronized(ranges) { while (size == Long.MAX_VALUE) { check(); problem?.let { throw IOException(it.message, it) }; (ranges as Object).wait(1_000) } }
    }

    private fun left(reader: Reader) {
        readers -= reader
        used = Core.now()
        if (readers.isEmpty()) { loading?.cancel(); call?.cancel() }
        SongCache.tidy()
    }

    /** Больше не нужна. Незаконченный файл уходит вместе с ней */
    fun forget() {
        scope.cancel()
        call?.cancel()
        runCatching { channel.close() }
        if (!isWhole) file.delete()
    }

    private fun end(position: Long): Long = ranges.floorEntry(position)?.value?.takeIf { it > position } ?: position

    private fun add(from: Long, to: Long) {
        var start = from
        var end = to
        ranges.floorEntry(from)?.takeIf { it.value >= from }?.let { start = it.key; end = maxOf(end, it.value) }
        while (true) { val next = ranges.higherEntry(start)?.takeIf { it.key <= end } ?: break; end = maxOf(end, next.value); ranges.remove(next.key) }
        ranges[start] = end
    }

    private fun read(reader: Reader, position: Long, target: ByteArray, offset: Int, length: Int, check: () -> Unit): Int {
        if (position >= size) return -1
        val jumped = position < reader.place || position > reader.place + 262_144
        reader.place = position
        if (jumped) hurryTo(position)
        demand.trySend(Unit)
        val count: Int
        synchronized(ranges) {
            while (true) {
                check()
                val ready = end(position) - position
                if (ready > 0) { count = minOf(ready, length.toLong()).toInt(); break }
                problem?.let { throw IOException(it.message, it) }
                isAwaited = true
                try { (ranges as Object).wait(1_000) } finally { isAwaited = false }
            }
        }
        return channel.read(ByteBuffer.wrap(target, offset, count), position)
    }

    /** Песню перемотали: если идущий кусок не о том месте, бросаем его */
    private fun hurryTo(position: Long) {
        val isComing = synchronized(ranges) { end(position) > position || (chunkEnd > position && ranges.any { it.value in (position - 262_144)..position }) }
        if (!isComing) { turn += 1; call?.cancel() }
    }

    /** Место, с которого загружать дальше. Сначала — для того, кто играет */
    private fun missing(): Long? = synchronized(ranges) {
        for (reader in readers.sortedByDescending { it.isUrgent }) {
            val end = end(reader.place)
            if (end < size && end - reader.place < (if (reader.isUrgent) ahead else ahead / 8)) return@synchronized end
        }
        null
    }

    private suspend fun load() {
        var failures = 0
        var isFresh = true
        while (true) {
            val number = turn
            val from = missing()
            if (from == null) { demand.receive(); continue }
            try {
                if (fetch(from, number)) failures = 0 else if (++failures > 3) throw IOException("YouTube присылает пустые куски")
                if (isLoaded()) { finish(); return }
            } catch (e: SoundFailure) {
                fail(e)
                return
            } catch (e: Refused) {
                // Ссылка устарела или компьютер сменил сеть — берём новую на ту же запись и продолжаем с того же места
                val fresh = if (isFresh) renew() else null
                isFresh = false
                if (fresh == null) { fail(IOException("HTTP ${e.status}", e)); return }
                stream = fresh
            } catch (e: IOException) {
                currentCoroutineContext().ensureActive()
                // Запрос бросили сами: песню перемотали
                if (turn != number) continue
                // Пока играет то, что уже загружено, пробуем снова и снова: связь ещё может вернуться
                if (++failures > 4 && isAwaited) { fail(e); return }
                Time.sleep(((failures - 1) * 1_000L).coerceAtMost(3_000))
            }
        }
    }

    private class Refused(val status: Int) : Exception("HTTP $status")

    private suspend fun renew(): Stream? {
        YouTubeLinks.reportRefusal(videoId)
        StreamFinder.forget(videoId)
        return StreamFinder.stream(videoId)?.takeIf { CacheSize.key(videoId, it) == key }
    }

    /** Один кусок. Пришло ли хоть что-то */
    private suspend fun fetch(from: Long, number: Int): Boolean {
        val gap = synchronized(ranges) { ranges.ceilingKey(from + 1) } ?: Long.MAX_VALUE
        val until = minOf(from + Downloader.CHUNK, size, gap)
        chunkEnd = until
        val request = Http.client.newCall(Request.Builder().url(stream.url).header("Range", "bytes=$from-${until - 1}").build())
        call = request
        var place = from
        request.await().use { response ->
            if (response.code in listOf(403, 404, 410)) throw Refused(response.code)
            if (response.code != 206 && !(response.code == 200 && from == 0L)) throw IOException("HTTP ${response.code}")
            val total = if (response.code == 200) response.body.contentLength() else response.header("Content-Range")?.substringAfterLast('/')?.trim()?.toLongOrNull()
            if (total != null && total > 0) synchronized(ranges) { size = total; (ranges as Object).notifyAll() }
            else if (size == Long.MAX_VALUE) throw IOException("YouTube не назвал размер песни")
            val source = response.body.byteStream()
            val buffer = ByteArray(16 * 1024)
            while (turn == number) {
                val count = source.read(buffer)
                if (count < 0) break
                val bytes = ByteBuffer.wrap(buffer, 0, count)
                try { while (bytes.hasRemaining()) channel.write(bytes, place + bytes.position()) } catch (e: IOException) { currentCoroutineContext().ensureActive(); throw full(e) }
                synchronized(ranges) { add(place, place + count); (ranges as Object).notifyAll() }
                place += count
            }
        }
        return place > from
    }

    private fun full(e: IOException): IOException {
        Core.log("Временная память: ${e.message}")
        return SoundFailure(SoundException("на диске не хватает места", isOffline = false))
    }

    private fun isLoaded() = synchronized(ranges) { ranges.size == 1 && ranges.firstEntry().let { it.key == 0L && it.value >= size } }

    private fun finish() {
        // Файл открыт, но переименовать его Windows позволяет: он открыт с правом на удаление
        isWhole = runCatching { java.nio.file.Files.move(file.toPath(), whole.toPath(), java.nio.file.StandardCopyOption.REPLACE_EXISTING) }.onFailure { Core.log("Временная память: ${it.message}") }.isSuccess
        if (isWhole) SongCache.ready(this)
        synchronized(ranges) { (ranges as Object).notifyAll() }
        changed?.invoke()
    }

    private fun fail(e: IOException) = synchronized(ranges) { problem = e; (ranges as Object).notifyAll() }

    companion object {
        /** Какая-то песня загрузилась до конца: плееру пора готовить следующую */
        @Volatile var changed: (() -> Unit)? = null
    }
}
