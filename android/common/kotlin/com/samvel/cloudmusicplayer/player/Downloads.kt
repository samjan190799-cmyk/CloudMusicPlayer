package com.samvel.cloudmusicplayer.player

import com.samvel.cloudmusicplayer.R
import com.samvel.cloudmusicplayer.core.Core
import com.samvel.cloudmusicplayer.core.Downloader
import com.samvel.cloudmusicplayer.core.Library
import com.samvel.cloudmusicplayer.core.Song
import com.samvel.cloudmusicplayer.core.SongSet
import com.samvel.cloudmusicplayer.core.SoundException
import com.samvel.cloudmusicplayer.core.SoundFinder
import com.samvel.cloudmusicplayer.core.StreamFinder
import com.samvel.cloudmusicplayer.core.key
import com.samvel.cloudmusicplayer.core.songsCount
import com.samvel.cloudmusicplayer.phone.Connection
import com.samvel.cloudmusicplayer.phone.Machine
import com.samvel.cloudmusicplayer.phone.Messages
import java.io.File
import java.io.IOException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable

@Serializable
data class Downloaded(val song: Song, val file: String, val bytes: Long, val videoId: String, val at: Long)

/** Песня в очереди на скачивание */
data class Loading(val song: Song, val progress: Float = 0f, val isRunning: Boolean = false, val problem: String? = null)

/** Скачанные песни и те, что скачиваются: по три сразу, а каждая — тремя кусками. Очередь переживает закрытие приложения */
object Downloads {
    val done = Library.Saved("Downloads.json", Downloaded.serializer())
    private val waiting = Library.Saved("DownloadQueue.json", Song.serializer())
    private val tasks = MutableStateFlow<List<Loading>>(emptyList())
    val loading: StateFlow<List<Loading>> = tasks.asStateFlow()

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO + Core.safety)
    private val folder: File get() = Machine.songs
    private val byKey = ConcurrentHashMap<String, Downloaded>()
    private val running = ConcurrentHashMap<String, Job>()
    private val finished = AtomicInteger()

    fun load() {
        done.load()
        waiting.load()
        rebuild()
        tasks.value = waiting.value.map { Loading(it) }
    }

    /** Приложение открыли, а в прошлый раз скачалось не всё, — продолжаем */
    fun resume() { if (tasks.value.any { it.problem == null }) start() }

    private fun rebuild() {
        byKey.clear()
        for (item in done.value) for (key in keys(item.song) + (Song.YT + item.videoId)) byKey[key] = item
    }

    private fun keys(song: Song) = listOfNotNull(song.id, song.videoId?.let { Song.YT + it }, SongSet.identity(song))

    fun find(song: Song): Downloaded? = keys(song).firstNotNullOfOrNull(byKey::get)
    fun file(song: Song): File? = find(song)?.let { File(folder, it.file) }?.takeIf { it.exists() }
    /** Играет и без интернета: скачана или недавно звучала целиком */
    fun isReady(song: Song): Boolean = file(song) != null || SoundFinder.known(song)?.let { SongCache.whole(it.videoId) } != null

    val bytes: Long get() = done.value.sumOf { it.bytes }

    // MARK: Очередь

    fun add(songs: List<Song>) {
        val known = tasks.value.filter { it.problem == null }.map { it.song.key }.toSet()
        val fresh = songs.distinctBy { it.key }.filter { find(it) == null && it.key !in known }
        if (fresh.isEmpty()) {
            Messages.show(if (songs.all { find(it) != null }) "Всё уже скачано" else "Уже скачиваем — смотрите Медиатека → Скачанное", R.drawable.ic_downloaded)
            return
        }
        val keys = fresh.map { it.key }.toSet()
        tasks.update { list -> list.filterNot { it.song.key in keys } + fresh.map { Loading(it) } }
        if (fresh.size == 1) Messages.show("Скачиваю «${fresh[0].title}»", R.drawable.ic_download)
        else Messages.show("Скачиваю: ${songsCount(fresh.size)} — смотрите Медиатека → Скачанное", R.drawable.ic_download)
        start()
    }

    fun retry() {
        tasks.update { list -> list.map { if (it.problem != null) Loading(it.song) else it } }
        start()
    }

    /** Убрать из очереди, даже если уже скачивается */
    fun cancel(song: Song? = null) {
        val gone = tasks.value.filter { song == null || it.song.key == song.key }
        tasks.update { list -> list - gone.toSet() }
        for (task in gone) running.remove(task.song.key)?.cancel()
        remember()
        next()
    }

    fun delete(songs: List<Song>) {
        val gone = songs.mapNotNull(::find).toSet()
        done.update { list -> list.filterNot { it in gone } }
        rebuild()
        // Песня могла как раз играть: файл уйдёт, а плеер дочитает его до конца
        for (item in gone) File(folder, item.file).delete()
    }

    private fun remember() { waiting.update { tasks.value.map { it.song } } }

    private fun start() {
        remember()
        Engine.startDownloads()
        next()
    }

    @Synchronized
    private fun next() {
        while (running.size < 3) {
            val task = tasks.value.firstOrNull { it.problem == null && !it.isRunning && !running.containsKey(it.song.key) } ?: break
            change(task.song) { it.copy(isRunning = true) }
            val job = scope.launch(start = CoroutineStart.LAZY) { work(task.song) }
            running[task.song.key] = job
            job.start()
        }
        if (running.isEmpty()) finish()
    }

    private fun change(song: Song, edit: (Loading) -> Loading) = tasks.update { list -> list.map { if (it.song.key == song.key) edit(it) else it } }

    private suspend fun work(song: Song) {
        try {
            val item = download(song)
            done.update { list -> listOf(item) + list.filterNot { it.file == item.file } }
            finished.incrementAndGet()
            rebuild()
            tasks.update { list -> list.filterNot { it.song.key == song.key } }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            val problem = (e as? SoundException)?.message ?: if (e is IOException) "Связь оборвалась" else e.message ?: "Не получилось"
            Core.log("Скачивание «${song.title}»: $problem")
            change(song) { Loading(song, problem = problem) }
            // YouTube просит подождать — остальные песни ответят так же, не мучаем его
            if ((e as? SoundException)?.isRefused == true) tasks.update { list -> list.map { if (it.isRunning) it else it.copy(problem = problem) } }
        } finally {
            // Песню могли убрать и тут же поставить снова — новую загрузку не трогаем
            currentCoroutineContext()[Job]?.let { running.remove(song.key, it) }
            remember()
            next()
        }
    }

    private suspend fun download(song: Song): Downloaded {
        var failures = 0
        while (true) {
            Connection.await()
            val sound = StreamFinder.sound(song).getOrElse { problem ->
                if ((problem as? SoundException)?.isOffline != true || ++failures > 5) throw problem
                delay(4_000)
                null
            } ?: continue
            val name = sound.videoId + if (sound.stream.isOpus) ".webm" else ".m4a"
            val target = File(folder, name)
            val draft = File(folder, "$name.part")
            try {
                // Песня недавно звучала целиком — второй раз из сети не берём
                val bytes = SongCache.copy(sound.videoId, sound.stream.isOpus, draft) ?: Downloader.download(sound.stream.url, draft) { progress -> change(song) { it.copy(progress = progress) } }
                target.delete()
                if (!draft.renameTo(target)) throw IOException("не хватает места")
                Loudness.remember(sound.videoId, sound.stream.loudness)
                return Downloaded(song, name, bytes, sound.videoId, Core.now())
            } catch (e: Downloader.Refused) {
                // Ссылка устарела — берём новую
                StreamFinder.forget(sound.videoId)
                if (++failures > 3) throw SoundException("YouTube не отдаёт эту песню", isOffline = false)
            } catch (e: IOException) {
                if (++failures > 5) throw e
                delay(failures * 2_000L)
            } finally {
                draft.delete()
            }
        }
    }

    private fun finish() {
        val failed = tasks.value.count { it.problem != null }
        val count = finished.getAndSet(0)
        if (count > 0 || failed > 0) Messages.show(
            if (failed == 0) "Скачано: ${songsCount(count)}" else "Скачано: ${songsCount(count)}, не вышло: $failed", if (failed == 0) R.drawable.ic_downloaded else R.drawable.ic_warning,
        )
    }

    /** Скачивать больше нечего: служба заканчивает сама */
    val isOver: Boolean get() = tasks.value.none { it.problem == null }

    val finishedCount: Int get() = finished.get()
}
