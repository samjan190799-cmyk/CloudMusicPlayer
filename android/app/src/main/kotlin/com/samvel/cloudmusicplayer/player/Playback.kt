package com.samvel.cloudmusicplayer.player

import android.content.Intent
import android.media.AudioManager
import android.net.Uri
import android.os.SystemClock
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.Metadata
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.Util
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DefaultAudioSink
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.extractor.metadata.icy.IcyInfo
import androidx.media3.extractor.metadata.id3.TextInformationFrame
import com.samvel.cloudmusicplayer.R
import com.samvel.cloudmusicplayer.app
import com.samvel.cloudmusicplayer.core.Catalog
import com.samvel.cloudmusicplayer.core.Core
import com.samvel.cloudmusicplayer.core.Covers
import com.samvel.cloudmusicplayer.core.Deck
import com.samvel.cloudmusicplayer.core.Endless
import com.samvel.cloudmusicplayer.core.Library
import com.samvel.cloudmusicplayer.core.LiveRadio
import com.samvel.cloudmusicplayer.core.LiveStation
import com.samvel.cloudmusicplayer.core.RadioMemoryStore
import com.samvel.cloudmusicplayer.core.RadioSession
import com.samvel.cloudmusicplayer.core.RadioStation
import com.samvel.cloudmusicplayer.core.RadioStations
import com.samvel.cloudmusicplayer.core.Song
import com.samvel.cloudmusicplayer.core.SongSet
import com.samvel.cloudmusicplayer.core.SoundFinder
import com.samvel.cloudmusicplayer.core.StreamFinder
import com.samvel.cloudmusicplayer.core.Wave
import com.samvel.cloudmusicplayer.core.WaveAI
import com.samvel.cloudmusicplayer.core.WaveStyle
import com.samvel.cloudmusicplayer.core.artistKey
import com.samvel.cloudmusicplayer.core.json
import com.samvel.cloudmusicplayer.core.withDeadline
import com.samvel.cloudmusicplayer.phone.Connection
import com.samvel.cloudmusicplayer.phone.CoverArt
import com.samvel.cloudmusicplayer.phone.Messages
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable

/** Песня на своём месте в очереди: одна и та же песня может стоять в ней дважды */
class Entry(val id: String, val song: Song, /** Поставил сам человек, а не радио */ val isByHand: Boolean)

enum class Repeat { Off, All, One }

/** Чего ждёт плеер, чтобы продолжить самому */
enum class Waiting { Network, Songs }

/** Всё, что показывают экраны, виджет и шторка */
data class Playing(
    val entry: Entry? = null,
    val queue: List<Entry> = emptyList(),
    val index: Int = 0,
    val isPlaying: Boolean = false,
    val isLoading: Boolean = false,
    val waiting: Waiting? = null,
    /** Чья очередь: «radio:g14», «wave», «album:…» */
    val context: String? = null,
    /** «Радио · Русский поп», «Альбом …» — подпись над песней */
    val title: String? = null,
    val isEndless: Boolean = false,
    val isShuffled: Boolean = false,
    val repeat: Repeat = Repeat.Off,
    val speed: Float = 1f,
    val station: LiveStation? = null,
    /** Что звучит в эфире станции */
    val air: String? = null,
    val problem: String? = null,
) {
    val song: Song? get() = entry?.song
    val isLive: Boolean get() = station != null
    val upcoming: List<Entry> get() = queue.drop(index + 1)
}

/** Плеер приложения: очередь, звук, радио и волна. Все обращения — на главном потоке */
object Playback : Deck {
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate + Core.safety)
    private val playing = MutableStateFlow(Playing())
    val state: StateFlow<Playing> = playing.asStateFlow()
    private val starting = MutableStateFlow<String?>(null)
    /** Станция или волна, которая сейчас подбирает первые песни */
    val loading: StateFlow<String?> = starting.asStateFlow()

    private var queue: List<Entry> = emptyList()
    private var endless: Endless? = null
    private var title: String? = null
    private var stations: List<LiveStation> = emptyList()
    private var air: String? = null
    private var waiting: Waiting? = null
    private var problem: String? = null
    /** Порядок до перемешивания (номера мест) */
    private var original: List<String>? = null
    /** Меняется с каждой новой очередью: запоздавшие ответы прежних запусков до неё не доходят */
    private var generation = 0
    private var numbers = 0L
    private var lastEntry: String? = null
    private var failures = 0
    /** Место в очереди, которое после обрыва уже открывали ещё раз */
    private var retried: String? = null
    /** Когда в последний раз просили играть */
    private var asked = 0L
    /** Право на звук система не дала — играем без него */
    private var isFree = false
    private var listened = 0
    private var waitJob: Job? = null
    private var nextJob: Job? = null

    override var context: String? = null
        private set
    val wave: Wave by lazy { Wave(this, scope) { WaveAI.advisor } }

    val player: ExoPlayer by lazy { build().apply { addListener(Listener) } }
    private val sound = AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MUSIC).build()

    /** Плеер со всеми нашими настройками. «Проверке звука» нужен такой же, но свой */
    fun build(): ExoPlayer {
        // Звук проходит через наш эквалайзер — для этого он нужен обычными 16-битными отсчётами
        val renderers = object : DefaultRenderersFactory(app) {
            override fun buildAudioSink(context: android.content.Context, enableFloatOutput: Boolean, enableAudioOutputPlaybackParams: Boolean): AudioSink =
                DefaultAudioSink.Builder(context).setAudioProcessors(arrayOf(SoundShaper())).build()
        }
        return ExoPlayer.Builder(app, renderers)
            .setMediaSourceFactory(DefaultMediaSourceFactory(SongSource.factory(app)).setLoadErrorHandlingPolicy(SongSource.policy))
            .setAudioAttributes(sound, true)
            .setHandleAudioBecomingNoisy(true)
            .setWakeMode(C.WAKE_MODE_NETWORK)
            // Две минуты впереди: короткие обрывы связи не слышны, а пропущенная песня не скачивается целиком
            .setLoadControl(DefaultLoadControl.Builder().setBufferDurationsMs(60_000, 120_000, 800, 2_000).build())
            .build()
    }

    // MARK: Очередь глазами радио и волны

    override val current: Song? get() = queue.getOrNull(index)?.song
    override val upcoming: List<Song> get() = queue.drop(index + 1).map { it.song }
    private val index: Int get() = if (queue.isEmpty()) 0 else player.currentMediaItemIndex.coerceIn(0, queue.lastIndex)

    override fun append(songs: List<Song>, context: String) {
        if (context != this.context || songs.isEmpty()) return
        val entries = songs.map { entry(it) }
        queue = queue + entries
        player.addMediaItems(entries.map(::item))
        // Ждали новых — значит, прошлая песня кончилась, пропущена или получила 👎: играем уже следующую
        if (waiting == Waiting.Songs) {
            stopWaiting()
            player.seekToNextMediaItem()
            resume()
        }
        changed()
    }

    /** Песни, которые в очередь поставил человек, остаются первыми */
    override fun replaceUpcoming(songs: List<Song>, context: String) {
        if (context != this.context) return
        setUpcoming(queue.drop(index + 1).filter { it.isByHand } + songs.map { entry(it) })
    }

    private fun setUpcoming(entries: List<Entry>) {
        val from = index + 1
        val size = queue.size
        queue = queue.take(from) + entries
        player.replaceMediaItems(from, size, entries.map(::item))
        changed()
    }

    private fun entry(song: Song, isByHand: Boolean = false) = Entry("${numbers++}", song, isByHand).also { SongSource.songs[it.id] = song }

    private fun item(entry: Entry): MediaItem = MediaItem.Builder().setMediaId(entry.id).setUri(SongSource.address(entry.id)).setMediaMetadata(metadata(entry.song)).build()

    private fun metadata(song: Song) = MediaMetadata.Builder().setTitle(song.title).setArtist(song.artist).setAlbumTitle(song.album)
        .setArtworkUri(CoverArt.address(song)).setMediaType(MediaMetadata.MEDIA_TYPE_MUSIC).setIsPlayable(true).setIsBrowsable(false).build()

    // MARK: Включить

    /** `context` — откуда список, `title` — подпись в плеере. Песни с 👎 пропускаем, кроме той, на которую нажали */
    fun play(songs: List<Song>, start: Int = 0, context: String? = null, title: String? = null, isShuffled: Boolean = false) {
        if (songs.isEmpty()) return
        val allowed = songs.indices.filter { (it == start && !isShuffled) || Library.isWelcome(songs[it]) }.ifEmpty { songs.indices.toList() }
        val entries = allowed.map { entry(songs[it]) }
        original = if (isShuffled) entries.map { it.id } else null
        val list = if (isShuffled) entries.shuffled() else entries
        begin(list, if (isShuffled) 0 else allowed.indexOf(start).coerceAtLeast(0), context, title, null)
    }

    private fun begin(entries: List<Entry>, start: Int, context: String?, title: String?, source: Endless?, stations: List<LiveStation> = emptyList(), items: List<MediaItem> = entries.map(::item)) {
        generation += 1
        starting.value = null
        (endless as? RadioSession)?.takeIf { it !== source }?.close()
        endless = source
        this.context = context
        this.title = title
        this.stations = stations
        air = null
        problem = null
        failures = 0
        lastEntry = null
        stopWaiting()
        val kept = entries.map { it.id }.toSet()
        SongSource.songs.keys.removeAll { it !in kept }
        queue = entries
        // Станции эфира листаются по кругу, у радио повтора нет, а у обычного списка — тот, что выбрали
        player.repeatMode = if (stations.isNotEmpty()) Player.REPEAT_MODE_ALL else if (source != null) Player.REPEAT_MODE_OFF else ownRepeat
        player.setPlaybackSpeed(if (stations.isNotEmpty()) 1f else ownSpeed)
        if (isFree) { isFree = false; player.setAudioAttributes(sound, true) }
        tune()
        player.setMediaItems(items, start, opening)
        resume()
        changed()
    }

    /** Песни и эфир плеер играет по-разному */
    private fun tune() {
        // Станция закрыла соединение — это обрыв, а не конец песни: на соседнюю не переходим
        player.pauseAtEndOfMediaItems = stations.isNotEmpty()
        // Начало следующей песни готово заранее. Эфир впрок не берут: через час он устареет, а единственная станция списка, приготовленная второй раз, не заиграла бы вовсе
        player.preloadConfiguration = if (stations.isEmpty()) ExoPlayer.PreloadConfiguration(15_000_000) else ExoPlayer.PreloadConfiguration.DEFAULT
    }

    /** Служба держит музыку, когда приложение свернули, и показывает кнопки в шторке */
    private fun resume() {
        runCatching { app.startService(Intent(app, PlaybackService::class.java)) }.onFailure { Core.log("Плеер: служба не запустилась — ${it.message}") }
        if (player.playbackState == Player.STATE_IDLE) {
            // Пока станция молчала, её эфир ушёл вперёд
            if (stations.isNotEmpty()) player.seekToDefaultPosition()
            player.prepare()
        }
        player.play()
    }

    fun startRadio(station: RadioStation) {
        if (context == station.context && queue.isNotEmpty()) { toggle(); return }
        if (starting.value == station.context) return
        val session = RadioSession(station, this, scope)
        launchEndless(station.context) {
            val songs = session.begin()
            if (songs.isEmpty()) Messages.show(
                if (session.hadSongs) "В «${station.title}» не нашлось подходящих песен — фильтр в Настройках → Фильтр песен"
                else if (!Connection.isOnline.value) "Нет интернета — радио включится, когда он появится" else "Радио «${station.title}» сейчас недоступно",
                R.drawable.ic_warning,
            )
            Triple(songs, "Радио · ${station.title}", session)
        }
    }

    /** Станция забывает, что на ней звучало, и снова может включить эти песни */
    fun forget(station: RadioStation) {
        (endless as? RadioSession)?.takeIf { it.context == station.context }?.forget()
        RadioMemoryStore.save(station.id, null)
    }

    fun startWave(style: WaveStyle? = null) {
        if (style != null && style != wave.style) wave.style = style
        else if (context == Wave.CONTEXT && queue.isNotEmpty()) { toggle(); return }
        if (starting.value == Wave.CONTEXT) return
        launchEndless(Wave.CONTEXT) {
            val songs = wave.begin()
            if (songs.isEmpty()) Messages.show("Не получилось собрать волну — проверьте интернет", R.drawable.ic_warning)
            else if (Library.favorites.value.isEmpty()) Messages.show("Начнём с популярного — ставьте ♥, и волна подстроится", R.drawable.ic_heart)
            Triple(songs, "Моя волна · ${wave.style.title}", wave)
        }
    }

    private fun launchEndless(context: String, begin: suspend () -> Triple<List<Song>, String, Endless>) {
        starting.value = context
        val number = generation
        scope.launch {
            val found = try { begin() } catch (e: CancellationException) { throw e } catch (e: Exception) { Core.log("${Core.UNEXPECTED} $context не подобралась — $e"); null }
            // Пока подбирались песни, включили что-то другое
            if (starting.value != context || generation != number) return@launch
            starting.value = null
            if (found == null) Messages.show("Не получилось включить, попробуйте ещё раз", R.drawable.ic_warning)
            if (found == null || found.first.isEmpty()) { PlaybackService.release(); return@launch }
            val (songs, title, source) = found
            original = null
            begin(songs.map { entry(it) }, 0, context, title, source)
        }
    }

    /** Эфир настоящей радиостанции. «Вперёд» и «назад» — соседние станции списка */
    fun playLive(station: LiveStation, others: List<LiveStation> = listOf(station)) {
        val list = others.takeIf { station in it } ?: listOf(station)
        val entries = list.map { entry(it.song) }
        original = null
        begin(entries, list.indexOf(station), "live", "Прямой эфир", null, list, entries.mapIndexed { index, entry -> item(entry, list[index]) })
        scope.launch(Dispatchers.IO) { LiveRadio.countClick(station) }
    }

    /** Вид потока указываем сами. Остальные виды (DASH, RTSP) плеер не знает: угадав такой по адресу, он закрыл бы приложение, а так станция просто «не отвечает» */
    private fun item(entry: Entry, station: LiveStation): MediaItem {
        val isHls = station.isHls || Util.inferContentType(Uri.parse(station.url)) == C.CONTENT_TYPE_HLS
        return MediaItem.Builder().setMediaId(entry.id).setUri(station.url).setMimeType(if (isHls) MimeTypes.APPLICATION_M3U8 else MimeTypes.AUDIO_MPEG).setMediaMetadata(metadata(entry.song)).build()
    }

    // MARK: Управление

    fun toggle() {
        if (waiting != null) { stopWaiting(); player.pause(); changed(); return }
        if (player.playWhenReady && player.playbackState != Player.STATE_ENDED && player.playbackState != Player.STATE_IDLE) { player.pause(); return }
        if (queue.isEmpty()) return
        problem = null
        failures = 0
        if (player.playbackState == Player.STATE_ENDED) {
            if (endless != null) { waitForSongs(); return }
            player.seekTo(if (player.hasNextMediaItem()) player.nextMediaItemIndex else 0, 0)
        }
        resume()
        changed()
    }

    fun pause() { stopWaiting(); player.pause(); changed() }

    fun next() {
        failures = 0
        stopWaiting()
        if (player.hasNextMediaItem()) { player.seekToNextMediaItem(); resume() }
        else if (endless != null) { player.pause(); waitForSongs() }
        else Messages.show("Это последняя песня в очереди", R.drawable.ic_queue)
        changed()
    }

    fun previous() {
        failures = 0
        stopWaiting()
        if ((player.currentPosition > 4_000 && stations.isEmpty()) || !player.hasPreviousMediaItem()) player.seekTo(0) else player.seekToPreviousMediaItem()
        resume()
        changed()
    }

    fun seek(milliseconds: Long) = player.seekTo(milliseconds.coerceAtLeast(0))

    fun jump(entry: Entry) {
        val place = queue.indexOfFirst { it.id == entry.id }
        if (place < 0) return
        failures = 0
        stopWaiting()
        player.seekTo(place, opening)
        resume()
        changed()
    }

    /** Песня — с начала, а эфир — с того места, где он сейчас: в начале его списка старые куски, они вот-вот исчезнут */
    private val opening get() = if (stations.isEmpty()) 0 else C.TIME_UNSET

    /** Открыть песню заново с начала: у неё теперь другая запись */
    fun reload() {
        val entry = queue.getOrNull(index)?.takeIf { stations.isEmpty() } ?: return
        val isOn = player.playWhenReady
        player.stop()
        player.replaceMediaItem(index, item(entry))
        player.seekTo(index, 0)
        if (isOn) resume()
        changed()
    }

    val position: Long get() = player.currentPosition.coerceAtLeast(0)
    val duration: Long get() = player.duration.takeIf { it != C.TIME_UNSET && it > 0 } ?: ((current?.seconds ?: 0) * 1000L)
    val buffered: Long get() = player.bufferedPosition

    // MARK: Очередь руками

    fun playNext(songs: List<Song>) = insert(songs, index + 1, if (songs.size == 1) "Сыграет следующей" else "Сыграют следующими: ${songs.size}")

    fun addToQueue(songs: List<Song>) {
        // В радио «в конец» значит после песен, которые уже поставили сами: конца у него нет
        val place = if (endless != null) index + 1 + queue.drop(index + 1).takeWhile { it.isByHand }.size else queue.size
        insert(songs, place, "Добавлено в очередь")
    }

    private fun insert(songs: List<Song>, place: Int, message: String) {
        if (queue.isEmpty() || stations.isNotEmpty()) { play(songs); return }
        val entries = songs.map { entry(it, isByHand = true) }
        queue = queue.toMutableList().apply { addAll(place.coerceAtMost(size), entries) }
        player.addMediaItems(place.coerceAtMost(player.mediaItemCount), entries.map(::item))
        Messages.show(message, R.drawable.ic_queue)
        changed()
    }

    fun remove(entry: Entry) {
        val place = queue.indexOfFirst { it.id == entry.id }
        if (place < 0 || place == index) return
        queue = queue.filterNot { it.id == entry.id }
        player.removeMediaItem(place)
        changed()
        endless?.work()
    }

    fun move(from: Int, to: Int) {
        if (from !in queue.indices || to !in queue.indices || from <= index || to <= index) return
        queue = queue.toMutableList().apply { add(to, removeAt(from)) }
        player.moveMediaItem(from, to)
        changed()
    }

    fun toggleShuffle() {
        if (endless != null || stations.isNotEmpty()) return
        val next = queue.drop(index + 1)
        val before = original
        if (before == null) {
            original = queue.map { it.id }
            setUpcoming(next.shuffled())
        } else {
            val places = before.withIndex().associate { it.value to it.index }
            original = null
            setUpcoming(next.sortedBy { places[it.id] ?: Int.MAX_VALUE })
        }
    }

    private var ownRepeat = Player.REPEAT_MODE_OFF

    val speeds = listOf(0.75f, 1f, 1.25f, 1.5f, 2f)
    private var ownSpeed = 1f

    /** Держится до перезапуска приложения. Прямой эфир всегда идёт как есть */
    fun changeSpeed(speed: Float) {
        if (stations.isNotEmpty()) return
        ownSpeed = speed
        player.setPlaybackSpeed(speed)
        changed()
    }

    fun changeRepeat() {
        if (endless != null || stations.isNotEmpty()) return
        ownRepeat = when (player.repeatMode) {
            Player.REPEAT_MODE_OFF -> Player.REPEAT_MODE_ALL
            Player.REPEAT_MODE_ALL -> Player.REPEAT_MODE_ONE
            else -> Player.REPEAT_MODE_OFF
        }
        player.repeatMode = ownRepeat
        changed()
    }

    // MARK: ♥ и 👎

    fun favoriteChanged(song: Song, isFavorite: Boolean): Boolean {
        val source = endless
        source?.favoriteChanged(song, SongSource.playing[song.id] ?: song.videoId, isFavorite)
        PlayerWidget.refresh()
        PlaybackService.refreshButtons()
        return source is RadioSession && isFavorite && queue.any { it.song.id == song.id }
    }

    fun tasteChanged() { endless?.tasteChanged() }

    /** 👎: песня уходит из очереди, играет следующая. Возвращает, как всё вернуть, и ушёл ли вместе с ней похожий */
    fun dislike(song: Song): Pair<() -> Unit, Boolean> {
        val source = endless?.takeIf { queue.any { entry -> SongSet.same(entry.song, song) } }
        val undo = source?.disliked(song, SongSource.playing[song.id] ?: song.videoId)
        val number = generation
        val place = queue.indexOfFirst { SongSet.same(it.song, song) }
        val wasCurrent = place >= 0 && place == index
        val at = if (wasCurrent) player.currentPosition else 0
        val wasOn = player.playWhenReady
        // Радио и волна убирают из очереди и остальные песни этого исполнителя
        val artist = song.artistKey
        val leaving = queue.drop(index + 1).filter { SongSet.same(it.song, song) || (source != null && !it.isByHand && artist.isNotEmpty() && it.song.artistKey == artist) }.map { it.id }.toSet()
        if (leaving.isNotEmpty()) setUpcoming(queue.drop(index + 1).filterNot { it.id in leaving })
        val old = queue.getOrNull(index)?.takeIf { wasCurrent }
        if (old != null) {
            if (player.hasNextMediaItem()) {
                player.seekToNextMediaItem()
                val gone = queue.indexOfFirst { it.id == old.id }
                if (gone >= 0) { queue = queue.filterNot { it.id == old.id }; player.removeMediaItem(gone) }
            } else if (source != null) { player.pause(); waitForSongs() } else player.pause()
        }
        endless?.work()
        changed()
        return Pair({
            undo?.invoke()
            if (old != null && generation == number) {
                // Песня возвращается на своё место и продолжается оттуда же
                val target = index
                SongSource.songs[old.id] = old.song
                if (queue.none { it.id == old.id }) {
                    queue = queue.toMutableList().apply { add(target, old) }
                    player.addMediaItem(target, item(old))
                }
                player.seekTo(target, at)
                stopWaiting()
                if (wasOn) resume()
                changed()
            }
        }, undo != null)
    }

    // MARK: Что происходит в плеере

    private object Listener : Player.Listener {
        override fun onEvents(player: Player, events: Player.Events) = changed()
        override fun onMediaItemTransition(item: MediaItem?, reason: Int) = entered(reason)
        override fun onPlayerError(error: PlaybackException) = failed(error)
        override fun onPlaybackStateChanged(state: Int) {
            if (state == Player.STATE_ENDED && SleepTimer.isAfterSong) SleepTimer.finish()
            else if (state == Player.STATE_ENDED && player.playWhenReady && endless != null) waitForSongs()
            if (state == Player.STATE_READY) {
                failures = 0
                problem = null
                SoundShaper.volume = Loudness.volume(current?.let { SongSource.playing[it.id] ?: it.videoId })
            }
            if (state == Player.STATE_IDLE) PlaybackService.commander?.let { Core.log("Стоп: $it") }
        }
        override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
            val who = when (reason) {
                Player.PLAY_WHEN_READY_CHANGE_REASON_AUDIO_FOCUS_LOSS -> "звук взяло другое приложение"
                Player.PLAY_WHEN_READY_CHANGE_REASON_AUDIO_BECOMING_NOISY -> "наушники отключились"
                else -> PlaybackService.commander
            }
            if (who != null) Core.log("${if (playWhenReady) "Играть" else "Пауза"}: $who")
            if (playWhenReady) asked = SystemClock.elapsedRealtime()
            else if (reason == Player.PLAY_WHEN_READY_CHANGE_REASON_AUDIO_FOCUS_LOSS && SystemClock.elapsedRealtime() - asked < 700) refused()
            if (reason == Player.PLAY_WHEN_READY_CHANGE_REASON_END_OF_MEDIA_ITEM && stations.isNotEmpty()) { player.stop(); reconnect() }
        }
        override fun onIsPlayingChanged(isPlaying: Boolean) {
            if (isPlaying) tick() else save()
        }
        /** Название песни в эфире станция присылает вместе со звуком: сплошной поток — одной строкой, эфир кусками — метками ID3 */
        override fun onMetadata(metadata: Metadata) {
            val marks = (0 until metadata.length()).map { metadata[it] }
            fun mark(id: String) = marks.filterIsInstance<TextInformationFrame>().firstOrNull { it.id == id }?.values?.firstOrNull()?.takeIf { it.isNotBlank() }
            (marks.firstNotNullOfOrNull { (it as? IcyInfo)?.title } ?: mark("TIT2")?.let { listOfNotNull(mark("TPE1"), it).joinToString(" - ") })?.let(::heard)
        }
    }

    private fun entered(reason: Int) {
        val entry = queue.getOrNull(index) ?: return
        // Песня доиграла — и началась следующая или, на повторе, она же
        if (lastEntry != null && reason in listOf(Player.MEDIA_ITEM_TRANSITION_REASON_AUTO, Player.MEDIA_ITEM_TRANSITION_REASON_REPEAT) && SleepTimer.isAfterSong) SleepTimer.finish()
        if (lastEntry == entry.id) return
        lastEntry = entry.id
        listened = 0
        air = null
        if (stations.isNotEmpty()) { changed(); return }
        endless?.songStarted(entry.song)
        endless?.work()
        // Радио играет часами: песни, отзвучавшие давно, из очереди уходят
        if (endless != null && index > 60) {
            val extra = index - 40
            for (old in queue.take(extra)) SongSource.songs.remove(old.id)
            queue = queue.drop(extra)
            player.removeMediaItems(0, extra)
        }
        prepareNext()
        dress(entry)
        changed()
    }

    /** Звук следующей песни ищется заранее: по «вперёд» она начинается сразу */
    private fun prepareNext() {
        nextJob?.cancel()
        nextJob = scope.launch {
            delay(3_000)
            val next = upcoming.take(3).filter { Downloads.file(it) == null }
            if (next.isEmpty()) return@launch
            SoundFinder.prepare(next)
            launch(Dispatchers.IO) {
                val pair = (SoundFinder.find(next[0], thorough = false) as? SoundFinder.Result.Found)?.pair ?: return@launch
                if (SongCache.whole(pair.videoId) == null) StreamFinder.stream(pair.videoId)
            }
        }
    }

    /** Ролику YouTube — обложка и подпись из каталога, если такая песня там есть */
    private fun dress(entry: Entry) {
        if (!entry.song.isYouTube || entry.song.album != null) return
        scope.launch {
            val caption = withDeadline(12_000) { Catalog.caption(entry.song) } ?: return@launch
            val place = queue.indexOfFirst { it.id == entry.id }
            if (place < 0) return@launch
            val dressed = Entry(entry.id, caption, entry.isByHand)
            SongSource.songs[entry.id] = caption
            queue = queue.toMutableList().apply { set(place, dressed) }
            player.replaceMediaItem(place, item(dressed))
            changed()
        }
    }

    /**
     * Нажали «играть», а система тут же отказала в праве на звук: так ведут себя некоторые магнитолы, и человек видит,
     * что песня просто не включается. Играем без этого права. Во время звонка отказ законный — молчим
     */
    private fun refused() {
        if (app.getSystemService(AudioManager::class.java).mode == AudioManager.MODE_NORMAL) { isFree = true; playAnyway(player) }
        else Messages.show("Сейчас идёт звонок — включите музыку после него", R.drawable.ic_info)
    }

    /** Право на звук спросим снова со следующей песней, которую включат руками */
    fun playAnyway(player: ExoPlayer) {
        Core.log("Система не дала права на звук — играем без него")
        player.setAudioAttributes(sound, false)
        player.play()
    }

    /** Звук получен, а сыграть его не вышло */
    fun explain(error: PlaybackException): String = when (error.errorCode) {
        in 4000..4999 -> "устройство не умеет играть этот звук"
        in 5000..5999 -> "не открылся звук устройства"
        else -> "не получилось включить"
    }

    private fun failed(error: PlaybackException) {
        val entry = queue.getOrNull(index) ?: return
        val song = entry.song
        // Поставили на паузу, пока песня грузилась, а связь оборвалась: ждём человека, сама музыка включиться не должна
        if (!player.playWhenReady) { changed(); return }
        if (stations.isNotEmpty()) { reconnect(); return }
        val sound = generateSequence<Throwable>(error) { it.cause }.filterIsInstance<SoundFailure>().firstOrNull()?.problem
        val isOffline = sound?.isOffline ?: (error.errorCode in 2000..2002)
        Core.log("Не включилась «${song.title}»: ${sound?.message ?: "${error.errorCodeName}: ${error.cause?.message ?: error.message}"}")
        // Обрыв посреди песни — не повод её пропускать: один раз продолжаем с того же места
        if (sound == null && !isOffline && retried != entry.id) { retried = entry.id; resume(); return }
        failures += 1
        val limit = if (endless != null) 6 else 3
        when {
            isOffline -> {
                // Без интернета играем то, что уже скачано или звучало; такого нет — ждём связь на этой же песне
                val ready = queue.drop(index + 1).firstOrNull { Downloads.isReady(it.song) }
                if (ready != null && failures < 3) { val count = failures; jump(ready); failures = count } else waitForNetwork()
            }
            endless != null && !player.hasNextMediaItem() && sound?.isRefused != true && failures < limit -> waitForSongs()
            sound?.isRefused == true || failures >= limit || !player.hasNextMediaItem() -> {
                problem = "«${song.title}»: ${sound?.message ?: explain(error)}"
                PlaybackService.release()
            }
            else -> {
                Messages.show("«${song.title}» не включилась: ${(sound?.message ?: explain(error)).replaceFirstChar { it.lowercase() }}", R.drawable.ic_warning)
                val number = generation
                val count = failures
                scope.launch {
                    delay(count * 700L)
                    if (generation != number || current?.id != song.id || waiting != null || !player.playWhenReady) return@launch
                    player.seekToNextMediaItem()
                    resume()
                }
            }
        }
        changed()
    }

    /** Эфир оборвался — подключаемся снова: музыка в фоне не должна замолкать из-за тоннеля или лифта */
    private fun reconnect() {
        failures += 1
        player.seekToDefaultPosition()
        if (!Connection.isOnline.value || failures <= 3) { waitForNetwork(); return }
        problem = "«${current?.title}» не отвечает — попробуйте другую станцию"
        PlaybackService.release()
        changed()
    }

    private fun waitForNetwork() {
        waiting = Waiting.Network
        waitJob?.cancel()
        waitJob = scope.launch {
            // Система не всегда замечает, что связь вернулась, поэтому пробуем и сами
            withDeadline(20_000) { delay(1_500); Connection.await(); delay(1_000) }
            waiting = null
            resume()
            changed()
        }
        changed()
    }

    /** Очередь радио кончилась раньше, чем пришли новые песни: музыка продолжится сама, как только они найдутся */
    private fun waitForSongs() {
        val source = endless ?: return
        waiting = Waiting.Songs
        source.work()
        waitJob?.cancel()
        waitJob = scope.launch {
            repeat(12) { delay(10_000); source.work() }
            waiting = null
            problem = "Новые песни не нашлись — проверьте интернет и нажмите ▶"
            changed()
        }
        changed()
    }

    private fun stopWaiting() {
        waitJob?.cancel()
        waitJob = null
        waiting = null
    }

    fun closeProblem() { problem = null; changed() }

    // MARK: Эфир

    private val site = Regex("""^(https?://)?[\w.-]+\.[a-zа-я]{2,}(/\S*)?$""")

    private fun heard(text: String) {
        val station = stations.getOrNull(index) ?: return
        val clean = text.trim().trim(' ', '-', '–', '—', '|')
        val lower = clean.lowercase()
        // «-», адрес сайта или имя самой станции — не песня
        val isSong = clean.length >= 3 && clean.any { it.isLetter() } && !site.matches(lower) && lower != station.name.lowercase()
        air = clean.takeIf { isSong }
        if (isSong) LiveRadio.note(clean, station.name)
        val parts = clean.split(" - ", limit = 2)
        val shown = metadata(station.song).buildUpon().apply {
            if (isSong) setTitle(parts.last()).setArtist(if (parts.size == 2) parts[0] else station.name).setAlbumTitle(station.name)
        }.build()
        player.replaceMediaItem(index, player.getMediaItemAt(index).buildUpon().setMediaMetadata(shown).build())
        changed()
    }

    // MARK: Каждую секунду

    private var ticking: Job? = null

    private fun tick() {
        if (ticking?.isActive == true) return
        ticking = scope.launch {
            while (player.isPlaying) {
                delay(1_000)
                listened += 1
                // Песню слушали, а не пролистнули — в историю
                if (listened == 12 && stations.isEmpty()) current?.let(Library::played)
                if (listened % 15 == 0) save()
                if (listened % 20 == 0) endless?.work()
                SleepTimer.check()
            }
        }
    }

    private fun changed() {
        val isWaiting = waiting != null
        val at = index
        val next = Playing(
            entry = queue.getOrNull(at), queue = queue, index = at,
            isPlaying = isWaiting || (player.playWhenReady && player.playbackState != Player.STATE_ENDED && player.playbackState != Player.STATE_IDLE),
            isLoading = isWaiting || (player.playWhenReady && player.playbackState == Player.STATE_BUFFERING),
            waiting = waiting, context = context, title = title, isEndless = endless != null, isShuffled = original != null,
            repeat = when (player.repeatMode) { Player.REPEAT_MODE_ALL -> Repeat.All; Player.REPEAT_MODE_ONE -> Repeat.One; else -> Repeat.Off },
            speed = player.playbackParameters.speed, station = stations.getOrNull(at), air = air, problem = problem,
        )
        val old = playing.value
        if (next == old) return
        playing.value = next
        if (next.song != old.song || next.isPlaying != old.isPlaying || next.air != old.air || next.isLoading != old.isLoading) PlayerWidget.refresh()
        if (next.song != old.song) PlaybackService.refreshButtons()
        if (next.queue !== old.queue || next.index != old.index) saveSoon()
    }

    // MARK: Между запусками

    @Serializable
    private class SavedQueue(
        val songs: List<Song>, val hand: List<Int> = emptyList(), val index: Int, val position: Long, val context: String? = null, val title: String? = null,
        val repeat: Int = 0, val station: LiveStation? = null,
    )

    private const val FILE = "Queue.json"
    private var saving: Job? = null

    private fun saveSoon() {
        if (saving?.isActive == true) return
        saving = scope.launch { delay(1_500); save() }
    }

    private fun save() {
        // Большой список целиком не нужен: сто песен позади и пятьсот впереди
        val from = (index - 100).coerceAtLeast(0)
        val kept = queue.drop(from).take(600)
        val saved = SavedQueue(
            if (stations.isEmpty()) kept.map { it.song } else emptyList(), kept.indices.filter { kept[it].isByHand }, index - from, position, context, title,
            ownRepeat, stations.getOrNull(index),
        )
        scope.launch(Dispatchers.IO) { Core.files.write(FILE, json.encodeToString(SavedQueue.serializer(), saved)) }
    }

    /** Приложение открыли заново: та же песня на том же месте, на паузе. Радио и волна продолжаются дальше сами */
    fun restore() {
        val saved = Core.files.read(FILE)?.let { runCatching { json.decodeFromString(SavedQueue.serializer(), it) }.getOrNull() } ?: return
        if (saved.station != null) {
            val entry = entry(saved.station.song)
            queue = listOf(entry)
            stations = listOf(saved.station)
            context = "live"
            title = "Прямой эфир"
            tune()
            player.setMediaItem(item(entry, saved.station))
        } else {
            if (saved.songs.isEmpty()) return
            val hand = saved.hand.toSet()
            queue = saved.songs.mapIndexed { index, song -> entry(song, index in hand) }
            context = saved.context
            title = saved.title
            ownRepeat = saved.repeat
            if (RadioStations.byContext(saved.context ?: "") == null && saved.context != Wave.CONTEXT) player.repeatMode = ownRepeat
            val start = saved.index.coerceIn(0, queue.lastIndex)
            tune()
            player.setMediaItems(queue.map(::item), start, saved.position)
            val station = saved.context?.let(RadioStations::byContext)
            endless = if (station != null) RadioSession(station, this, scope) else wave.takeIf { saved.context == Wave.CONTEXT }
            endless?.resume(upcoming)
        }
        lastEntry = queue.getOrNull(index)?.id
        changed()
    }
}

/** Таймер сна: через сколько-то минут или после этой песни. В конце музыка затихает */
object SleepTimer {
    private val end = MutableStateFlow<Long?>(null)
    /** Когда музыка остановится: `SystemClock.elapsedRealtime`; `AFTER_SONG` — после песни; null — таймера нет */
    val until: StateFlow<Long?> = end.asStateFlow()
    const val AFTER_SONG = -1L
    val isAfterSong: Boolean get() = end.value == AFTER_SONG
    val minutesLeft: Int? get() = end.value?.takeIf { it > 0 }?.let { ((it - SystemClock.elapsedRealtime()) / 60_000).toInt() + 1 }

    fun set(minutes: Int?) {
        end.value = minutes?.let { SystemClock.elapsedRealtime() + it * 60_000L }
        Playback.player.volume = 1f
    }

    fun setAfterSong() { end.value = AFTER_SONG }

    fun check() {
        val left = (end.value?.takeIf { it > 0 } ?: return) - SystemClock.elapsedRealtime()
        // Время вышло, пока музыка стояла на паузе: включили её снова уже после таймера
        if (left < -60_000) end.value = null
        else if (left <= 0) finish() else if (left < 12_000) Playback.player.volume = left / 12_000f
    }

    fun finish() {
        end.value = null
        Playback.pause()
        Playback.player.volume = 1f
    }
}
