package com.samvel.cloudmusicplayer.player

import android.content.Context
import android.net.Uri
import androidx.media3.common.C
import androidx.media3.database.StandaloneDatabaseProvider
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.FileDataSource
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.TransferListener
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.datasource.cache.ContentMetadata
import androidx.media3.datasource.cache.LeastRecentlyUsedCacheEvictor
import androidx.media3.datasource.cache.SimpleCache
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy
import androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy
import com.samvel.cloudmusicplayer.app
import com.samvel.cloudmusicplayer.core.Core
import com.samvel.cloudmusicplayer.core.Downloader
import com.samvel.cloudmusicplayer.core.Http
import com.samvel.cloudmusicplayer.core.Song
import com.samvel.cloudmusicplayer.core.SoundException
import com.samvel.cloudmusicplayer.core.SoundFinder
import com.samvel.cloudmusicplayer.core.Stream
import com.samvel.cloudmusicplayer.core.StreamFinder
import com.samvel.cloudmusicplayer.core.YouTubeLinks
import java.io.File
import java.io.IOException
import java.io.InterruptedIOException
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.runBlocking

/** Песни, которые уже звучали: второй раз они включаются сразу и не тратят трафик. Место ограничено, старые уходят сами */
object SongCache {
    const val SIZE = "songCacheMegabytes"
    val sizes = listOf(250, 500, 1000, 2000)
    val limit: Int get() = Core.prefs.int(SIZE) ?: 500

    val cache: SimpleCache by lazy { SimpleCache(File(app.cacheDir, "songs"), LeastRecentlyUsedCacheEvictor(limit.toLong() shl 20), StandaloneDatabaseProvider(app)) }

    /** У одного ролика бывают разные дорожки — куски разных файлов смешивать нельзя */
    fun key(videoId: String, stream: Stream) = "$videoId ${if (stream.isOpus) "opus" else "aac"} ${stream.length ?: 0}"

    /** Песня лежит целиком — играет и без интернета */
    fun whole(videoId: String): String? = cache.keys.firstOrNull { key ->
        if (!key.startsWith("$videoId ")) return@firstOrNull false
        val length = ContentMetadata.getContentLength(cache.getContentMetadata(key))
        length > 0 && cache.getCachedBytes(key, 0, length) == length
    }

    fun clear() { for (key in cache.keys.toList()) cache.removeResource(key) }
}

/** Звука у песни нет или до него не добраться: повторять тот же запрос бесполезно */
class SoundFailure(val problem: SoundException) : IOException(problem.message, problem)

/** Откуда звук песни в плеере: скачанный файл → уже звучавшая → YouTube. Адреса — `cloud://song/<номер места в очереди>` */
class SongSource(private val plain: DataSource, private val http: DataSource.Factory) : DataSource {
    private val listeners = mutableListOf<TransferListener>()
    private var inner: DataSource? = null
    /** Что играем: при продолжении с середины это должен быть тот же самый файл */
    private var key: String? = null

    override fun addTransferListener(listener: TransferListener) { listeners += listener }

    private fun start(source: DataSource, spec: DataSpec): Long {
        listeners.forEach(source::addTransferListener)
        inner = source
        return source.open(spec)
    }

    override fun open(spec: DataSpec): Long {
        if (spec.uri.scheme != SCHEME) return start(plain, spec)
        val song = songs[spec.uri.lastPathSegment] ?: throw IOException("нет такой песни в очереди")
        Downloads.file(song)?.let { return start(FileDataSource(), spec.withUri(Uri.fromFile(it))) }
        SoundFinder.known(song)?.let { pair ->
            val whole = key?.takeIf { it.startsWith(pair.videoId) && SongCache.whole(pair.videoId) == it } ?: SongCache.whole(pair.videoId).takeIf { key == null }
            if (whole != null) {
                key = whole
                playing[song.id] = pair.videoId
                return start(cached(null), spec.buildUpon().setKey(whole).build())
            }
        }
        val sound = waitFor { StreamFinder.sound(song) }.getOrElse { throw SoundFailure(it as? SoundException ?: SoundException(it.message ?: "Не получилось открыть звук", isOffline = false)) }
        val fresh = SongCache.key(sound.videoId, sound.stream)
        if (key != null && key != fresh) throw IOException("ссылка сменилась на другую запись")
        key = fresh
        playing[song.id] = sound.videoId
        Loudness.remember(sound.videoId, sound.stream.loudness)
        val source = cached { ChunkSource(http, sound.videoId) }
        return start(source, spec.buildUpon().setUri(sound.stream.url).setKey(fresh).build())
    }

    private fun cached(upstream: DataSource.Factory?) = CacheDataSource.Factory().setCache(SongCache.cache).setUpstreamDataSourceFactory(upstream)
        .setFlags(CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR).createDataSource()

    override fun read(buffer: ByteArray, offset: Int, length: Int): Int = inner?.read(buffer, offset, length) ?: C.RESULT_END_OF_INPUT
    override fun getUri(): Uri? = inner?.uri
    override fun getResponseHeaders(): Map<String, List<String>> = inner?.responseHeaders.orEmpty()
    override fun close() { inner?.close(); inner = null }

    companion object {
        const val SCHEME = "cloud"
        /** Песни очереди по номеру места */
        val songs = ConcurrentHashMap<String, Song>()
        /** Какой ролик звучит у песни (id песни → номер ролика) */
        val playing = ConcurrentHashMap<String, String>()

        fun address(entry: String): Uri = Uri.parse("$SCHEME://song/$entry")

        fun factory(context: Context): DataSource.Factory {
            val http = OkHttpDataSource.Factory(Http.client)
            val plain = DefaultDataSource.Factory(context, http)
            return DataSource.Factory { SongSource(plain.createDataSource(), http) }
        }

        /** Звука нет — плеер узнаёт сразу, а обрывы связи по-прежнему переживает сам */
        val policy = object : DefaultLoadErrorHandlingPolicy(4) {
            override fun getRetryDelayMsFor(info: LoadErrorHandlingPolicy.LoadErrorInfo): Long =
                if (generateSequence<Throwable>(info.exception) { it.cause }.any { it is SoundFailure }) C.TIME_UNSET else super.getRetryDelayMsFor(info)
        }
    }
}

/** Поток загрузки плеера ждёт ответа сети; песню переключили — плеер прерывает поток, и поиск останавливается */
private fun <T> waitFor(work: suspend () -> T): T = try {
    runBlocking { work() }
} catch (e: InterruptedException) {
    throw InterruptedIOException()
}

/** googlevideo отдаёт песню кусками по 1 МБ: запрос файла целиком идёт со скоростью звука или получает отказ */
private class ChunkSource(factory: DataSource.Factory, private val videoId: String) : DataSource {
    private val http = factory.createDataSource()
    private lateinit var spec: DataSpec
    private var url: Uri = Uri.EMPTY
    private var position = 0L
    private var end = 0L
    private var chunkEnd = 0L
    private var empty = 0
    private var isOpen = false

    override fun addTransferListener(listener: TransferListener) = http.addTransferListener(listener)

    override fun open(spec: DataSpec): Long {
        this.spec = spec
        url = spec.uri
        position = spec.position
        end = if (spec.length != C.LENGTH_UNSET.toLong()) position + spec.length else Long.MAX_VALUE
        openChunk()
        return end - position
    }

    private fun openChunk(isRetry: Boolean = false) {
        if (isOpen) { http.close(); isOpen = false }
        chunkEnd = minOf(position + Downloader.CHUNK, end)
        try {
            isOpen = true
            http.open(DataSpec.Builder().setUri(url).setPosition(position).setLength(chunkEnd - position).build())
        } catch (e: HttpDataSource.InvalidResponseCodeException) {
            http.close()
            isOpen = false
            if (e.responseCode !in listOf(403, 404, 410) || isRetry) throw e
            // Ссылка устарела или телефон сменил сеть — берём новую на ту же запись и продолжаем с того же места
            val fresh = waitFor {
                YouTubeLinks.reportRefusal(videoId)
                StreamFinder.forget(videoId)
                StreamFinder.stream(videoId)
            } ?: throw e
            if (SongCache.key(videoId, fresh) != spec.key) throw e
            url = Uri.parse(fresh.url)
            return openChunk(isRetry = true)
        }
        val total = http.responseHeaders.entries.firstOrNull { it.key.equals("Content-Range", ignoreCase = true) }?.value?.firstOrNull()?.substringAfterLast('/')?.trim()?.toLongOrNull()
        if (total != null) { end = minOf(end, total); chunkEnd = minOf(chunkEnd, end) }
        else if (end == Long.MAX_VALUE) throw IOException("YouTube не назвал размер песни")
    }

    override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
        if (length == 0) return 0
        if (position >= end) return C.RESULT_END_OF_INPUT
        if (position >= chunkEnd) openChunk()
        while (true) {
            val count = http.read(buffer, offset, minOf(length.toLong(), chunkEnd - position).toInt())
            if (count > 0) { position += count; empty = 0; return count }
            // Кусок пришёл короче обещанного — просим остаток. Пустых подряд — не больше трёх, иначе просили бы без конца
            if (++empty > 3) throw IOException("YouTube присылает пустые куски")
            openChunk()
        }
    }

    override fun getUri(): Uri? = if (isOpen) spec.uri else null
    override fun getResponseHeaders(): Map<String, List<String>> = http.responseHeaders
    override fun close() { if (isOpen) { http.close(); isOpen = false } }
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
