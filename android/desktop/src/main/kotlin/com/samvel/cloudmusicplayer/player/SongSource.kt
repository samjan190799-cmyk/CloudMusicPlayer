package com.samvel.cloudmusicplayer.player

import com.samvel.cloudmusicplayer.core.Core
import com.samvel.cloudmusicplayer.core.Song
import com.samvel.cloudmusicplayer.core.SoundException
import com.samvel.cloudmusicplayer.core.SoundFinder
import com.samvel.cloudmusicplayer.core.Stream
import com.samvel.cloudmusicplayer.core.StreamFinder
import com.samvel.cloudmusicplayer.phone.Machine
import java.io.File
import java.io.IOException
import java.util.concurrent.ConcurrentHashMap

/** Песни, которые уже звучали: второй раз они включаются сразу и не тратят трафик. Место ограничено, старые уходят сами */
object SongCache {
    private val folder: File by lazy {
        File(Machine.cache, "songs").apply {
            mkdirs()
            for (file in listFiles().orEmpty()) if (file.name.endsWith(PART)) file.delete() else ready[file.name] = file
        }
    }
    /** Имя записи (`CacheSize.key`) → файл */
    private val ready = ConcurrentHashMap<String, File>()
    /** Номер ролика → имя записи: списки песен спрашивают об этом для каждой строки */
    private val videos: ConcurrentHashMap<String, String> by lazy { folder; ConcurrentHashMap(ready.keys.associateBy { it.substringBefore(' ') }) }
    private val drafts = HashMap<String, Draft>()

    val space: Long get() = files().sumOf { it.length() }
    private fun files(): List<File> { folder; return ready.values.toList() }

    /** Песня лежит целиком — играет и без интернета */
    fun whole(videoId: String): String? = videos[videoId]

    internal fun open(videoId: String, stream: Stream, check: () -> Unit): SongBytes {
        val key = CacheSize.key(videoId, stream)
        val draft: Draft
        val bytes = synchronized(drafts) {
            file(key)?.let { return FileBytes(it) }
            draft = drafts.getOrPut(key) { Draft(videoId, key, stream, File(folder, key + PART), File(folder, key)) }
            draft.open()
        }
        try { draft.awaitSize(check) } catch (e: Throwable) { bytes.close(); throw e }
        return bytes
    }

    /** Файл записи, если она здесь целиком. Заодно отмечаем, что её слушали */
    internal fun file(key: String): File? {
        folder
        val file = ready[key]?.takeIf { it.exists() } ?: run { lost(key); return null }
        file.setLastModified(Core.now())
        return file
    }

    private fun lost(key: String) { ready.remove(key); videos.remove(key.substringBefore(' '), key) }

    internal fun ready(draft: Draft) {
        val file = File(folder, draft.key)
        file.setLastModified(Core.now())
        ready[draft.key] = file
        videos[draft.videoId] = draft.key
        // Старые песни уходят, пока не станет впору
        val all = files().sortedByDescending { it.lastModified() }
        var left = CacheSize.megabytes.toLong() shl 20
        for (old in all) { left -= old.length(); if (left < 0 && old != file && old.delete()) lost(old.name) }
    }

    /** Песни, которые не дослушали: последние три остаются ради «назад», остальные не нужны */
    internal fun tidy() {
        val gone = synchronized(drafts) {
            drafts.values.filter { it.isWhole && it.isIdle }.forEach { drafts.remove(it.key); it.forget() }
            drafts.values.filter { it.isIdle }.sortedByDescending { it.used }.drop(3).onEach { drafts.remove(it.key) }
        }
        for (draft in gone) draft.forget()
    }

    fun clear() { for (file in files()) if (file.delete()) lost(file.name) }

    /** Песня, которая недавно звучала целиком, — в файл. Возвращает размер; null — её здесь нет или дорожка другая */
    fun copy(videoId: String, isOpus: Boolean, target: File): Long? {
        val key = whole(videoId)?.takeIf { (" opus " in it) == isOpus } ?: return null
        return runCatching { file(key)?.copyTo(target, overwrite = true)?.length() }.getOrNull()
    }

    private const val PART = ".part"
}

/** Откуда звук песни в плеере: скачанный файл → уже звучавшая → YouTube. Адреса — `cloud://song/<номер места в очереди>` */
object SongSource {
    private const val PREFIX = "cloud://song/"
    /** Песни очереди по номеру места */
    val songs = ConcurrentHashMap<String, Song>()
    /** Какой ролик звучит у песни (id песни → номер ролика) */
    val playing = ConcurrentHashMap<String, String>()

    fun address(entry: String): String = PREFIX + entry

    /** Ждёт ответа сети; `check` прерывает ожидание исключением */
    internal suspend fun open(address: String, check: () -> Unit): SongBytes {
        val song = songs[address.removePrefix(PREFIX)] ?: throw IOException("нет такой песни в очереди")
        Downloads.file(song)?.let { return FileBytes(it) }
        SoundFinder.known(song)?.let { pair ->
            SongCache.whole(pair.videoId)?.let(SongCache::file)?.let { file ->
                playing[song.id] = pair.videoId
                return FileBytes(file)
            }
        }
        val sound = StreamFinder.sound(song).getOrElse { throw SoundFailure(it as? SoundException ?: SoundException(it.message ?: "Не получилось открыть звук", isOffline = false)) }
        playing[song.id] = sound.videoId
        Loudness.remember(sound.videoId, sound.stream.loudness)
        return SongCache.open(sound.videoId, sound.stream, check)
    }
}
