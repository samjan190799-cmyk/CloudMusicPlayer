package com.samvel.cloudmusicplayer.player

import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.Metadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.Player.Companion.MEDIA_ITEM_TRANSITION_REASON_AUTO
import androidx.media3.common.Player.Companion.MEDIA_ITEM_TRANSITION_REASON_PLAYLIST_CHANGED
import androidx.media3.common.Player.Companion.MEDIA_ITEM_TRANSITION_REASON_REPEAT
import androidx.media3.common.Player.Companion.MEDIA_ITEM_TRANSITION_REASON_SEEK
import androidx.media3.common.Player.Companion.PLAY_WHEN_READY_CHANGE_REASON_END_OF_MEDIA_ITEM
import androidx.media3.common.Player.Companion.PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST
import androidx.media3.common.Player.Companion.REPEAT_MODE_ALL
import androidx.media3.common.Player.Companion.REPEAT_MODE_OFF
import androidx.media3.common.Player.Companion.REPEAT_MODE_ONE
import androidx.media3.common.Player.Companion.STATE_BUFFERING
import androidx.media3.common.Player.Companion.STATE_ENDED
import androidx.media3.common.Player.Companion.STATE_IDLE
import androidx.media3.common.Player.Companion.STATE_READY
import androidx.media3.exoplayer.ExoPlayer
import com.samvel.cloudmusicplayer.core.Core
import java.net.SocketTimeoutException
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference
import javax.sound.sampled.LineUnavailableException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

/**
 * Плеер компьютера: список, текущая песня, следующая наготове. Звук достаёт и раскодирует `Track`, отдаёт колонкам `Speaker`.
 * Ведёт себя, как ExoPlayer на Android, — от него этого ждёт `Playback`: состояние меняется сразу в вызове, а новости о нём
 * приходят в конце того же вызова. Только об ошибке плеер говорит не раньше, чем вызов закончится. Все обращения — на главном потоке
 */
internal class SoundPlayer(output: Output) : ExoPlayer {
    /** Место в списке. Песню на нём могут переодеть, а место остаётся тем же */
    private class Slot(var item: MediaItem)

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main + Core.safety)
    private val slots = mutableListOf<Slot>()
    private var index = 0
    /** Где стоим, пока песня не зазвучала */
    private var place = 0L
    private var track: Track? = null
    private var next: Track? = null
    private var nextSlot: Slot? = null
    private val speaker = Speaker(output, ::reported)
    private var isReleased = false

    override var playbackState = STATE_IDLE
        private set
    override var playerError: PlaybackException? = null
        private set
    override var pauseAtEndOfMediaItems = false
        set(value) { field = value; change { arrange() } }
    override var preloadConfiguration = ExoPlayer.PreloadConfiguration.DEFAULT
        set(value) { field = value; change { arrange() } }
    override var volume = 1f
        set(value) { field = value; speaker.volume = value }
    override var repeatMode = REPEAT_MODE_OFF
        set(value) { field = value; change { arrange() } }
    override var playbackParameters = PlaybackParameters(1f)
        private set

    override fun setPlaybackSpeed(speed: Float) { playbackParameters = PlaybackParameters(speed); speaker.speed = speed; change { } }

    // MARK: Новости

    private val listeners = mutableListOf<Player.Listener>()
    private val news = ArrayDeque<(Player.Listener) -> Unit>()
    private var isTelling = false
    private var wasPlaying = false
    private val isLater = AtomicBoolean()

    override fun addListener(listener: Player.Listener) { listeners += listener }
    override fun removeListener(listener: Player.Listener) { listeners -= listener }
    private fun tell(event: (Player.Listener) -> Unit) { news += event }

    /** Каждая перемена — внутри: в конце слушатели узнают всё по порядку. Из новостей плеером можно управлять снова */
    private inline fun change(work: () -> Unit) {
        if (isReleased) return
        work()
        settle()
        if (isPlaying != wasPlaying) { wasPlaying = isPlaying; val now = wasPlaying; tell { it.onIsPlayingChanged(now) } }
        if (isTelling) return
        isTelling = true
        try { while (news.isNotEmpty()) { val event = news.removeFirst(); for (listener in listeners.toList()) event(listener) } } finally { isTelling = false }
        if (isLater.compareAndSet(false, true)) scope.launch { isLater.set(false); for (listener in listeners.toList()) listener.onEvents(this@SoundPlayer, Player.Events()) }
    }

    /** Из чужих потоков: одна проверка на все накопившиеся перемены */
    private val isWoken = AtomicBoolean()
    private fun wake() { if (isWoken.compareAndSet(false, true)) scope.launch { isWoken.set(false); change { arrange(isAnswer = true) } } }

    // MARK: Список

    override val mediaItemCount get() = slots.size
    override val currentMediaItemIndex get() = index
    override fun getMediaItemAt(index: Int) = slots[index].item
    override val nextMediaItemIndex get() = step(1)
    override val previousMediaItemIndex get() = step(-1)

    /** На повторе одной песни «вперёд» всё равно ведёт к следующей */
    private fun step(by: Int): Int = when {
        slots.isEmpty() -> -1
        index + by in slots.indices -> index + by
        repeatMode == REPEAT_MODE_ALL -> (index + by + slots.size) % slots.size
        else -> -1
    }

    override fun setMediaItems(items: List<MediaItem>, start: Int, milliseconds: Long) = change {
        slots.clear()
        slots += items.map(::Slot)
        index = start.coerceIn(0, (slots.size - 1).coerceAtLeast(0))
        place = milliseconds.coerceAtLeast(0)
        moved(MEDIA_ITEM_TRANSITION_REASON_PLAYLIST_CHANGED)
        if (playbackState != STATE_IDLE) if (slots.isEmpty()) finish() else begin()
    }

    override fun addMediaItems(index: Int, items: List<MediaItem>) = change {
        slots.addAll(index.coerceIn(0, slots.size), items.map(::Slot))
        if (index <= this.index && slots.size > items.size) this.index += items.size
        arrange()
    }

    override fun replaceMediaItems(from: Int, to: Int, items: List<MediaItem>) = change {
        val end = to.coerceAtMost(slots.size)
        val old = slots.subList(from, end).toList()
        // Та же песня с новой подписью — звук не прерываем
        val fresh = items.mapIndexed { at, item -> old.getOrNull(at)?.takeIf { it.item.address == item.address }?.also { it.item = item } ?: Slot(item) }
        swap(from, end, fresh)
    }

    override fun removeMediaItems(from: Int, to: Int) = change { swap(from, to.coerceAtMost(slots.size), emptyList()) }

    private fun swap(from: Int, to: Int, fresh: List<Slot>) {
        val current = slots.getOrNull(index)
        for (count in from until to) slots.removeAt(from)
        slots.addAll(from, fresh)
        val same = slots.indexOfFirst { it === current }
        if (same >= 0 || current == null) { index = same.coerceAtLeast(0); arrange(); return }
        // Убрали то, что играло, — дальше песня, вставшая на это место
        index = index.coerceIn(from, maxOf(from, slots.size - 1)).coerceAtMost((slots.size - 1).coerceAtLeast(0))
        place = 0
        moved(MEDIA_ITEM_TRANSITION_REASON_PLAYLIST_CHANGED)
        if (playbackState != STATE_IDLE) if (slots.isEmpty()) finish() else begin()
    }

    override fun moveMediaItem(from: Int, to: Int) = change {
        val current = slots.getOrNull(index)
        slots.add(to, slots.removeAt(from))
        index = slots.indexOfFirst { it === current }.coerceAtLeast(0)
        arrange()
    }

    private fun moved(reason: Int) { val item = slots.getOrNull(index)?.item; tell { it.onMediaItemTransition(item, reason) } }

    // MARK: Управление

    private var isWanted = false
    override var playWhenReady
        get() = isWanted
        set(value) { if (isWanted != value) change { want(value, PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST) } }

    private fun want(value: Boolean, reason: Int) { isWanted = value; tell { it.onPlayWhenReadyChanged(value, reason) } }

    override fun prepare() = change {
        if (playbackState != STATE_IDLE) return@change
        playerError = null
        if (slots.isEmpty()) become(STATE_ENDED) else begin()
    }

    override fun stop() = change {
        place = currentPosition
        close()
        become(STATE_IDLE)
    }

    override fun release() {
        if (isReleased) return
        isReleased = true
        close()
        speaker.close()
        listeners.clear()
        scope.cancel()
    }

    override fun seekTo(index: Int, milliseconds: Long) = change {
        if (index !in slots.indices) return@change
        val isSame = index == this.index
        this.index = index
        place = milliseconds.coerceAtLeast(0)
        if (!isSame) moved(MEDIA_ITEM_TRANSITION_REASON_SEEK)
        if (playbackState == STATE_IDLE) return@change
        val current = track
        if (isSame && current != null && !current.item.isLive && current.error == null) {
            current.wanted = Track.START
            current.seek(place)
            speaker.play(current)
            become(STATE_BUFFERING)
            arrange()
        } else begin()
    }

    // MARK: Звук

    override val isPlaying get() = playWhenReady && playbackState == STATE_READY
    override val currentPosition get() = track?.let(speaker::position) ?: place
    override val duration get() = track?.duration ?: C.TIME_UNSET
    override val bufferedPosition: Long get() {
        val now = currentPosition
        val open = track ?: return now
        val length = open.duration ?: return now + open.stock
        return open.loaded(now, length).coerceIn(now, length)
    }
    override val audioFormat get() = ExoPlayer.Format(Sound.RATE).takeIf { track?.isHeard == true }

    private fun become(state: Int) {
        if (playbackState == state) return
        playbackState = state
        tell { it.onPlaybackStateChanged(state) }
    }

    /** Открыть песню на своём месте. Если это следующая, она уже наготове */
    private fun begin() {
        val slot = slots[index]
        val ready = next?.takeIf { nextSlot === slot && place == 0L && it.error == null }
        if (ready == null) next?.close()
        next = null
        nextSlot = null
        track?.close()
        val opened = ready?.also { it.hurry() } ?: Track(slot.item, place, isUrgent = true, ::wake)
        track = opened
        speaker.play(opened)
        become(STATE_BUFFERING)
        arrange()
    }

    private fun close() {
        track?.close()
        next?.close()
        track = null
        next = null
        nextSlot = null
        speaker.play(null)
    }

    private fun finish() {
        close()
        become(STATE_ENDED)
    }

    /**
     * Привести всё в порядок после любой перемены: готов ли звук и та ли песня ждёт следующей. `isAnswer` — это весть от песни,
     * а не вызов снаружи. Песня, которая не открылась мгновенно, иначе встала бы посреди «включить новую очередь»,
     * и `Playback` тут же открыл бы её второй раз: одна неудача считалась бы за две. Весть о такой ошибке уже в пути
     */
    private fun arrange(isAnswer: Boolean = false) {
        val current = track ?: return
        if (playbackState == STATE_BUFFERING) {
            if (current.isReady) become(STATE_READY)
            // Не зазвучало ничего — это сразу ошибка. Скажи мы сначала «готово», `Playback` начал бы счёт неудач заново
            else current.error?.let { if (isAnswer) fail(it); return }
        }
        val wanted = follower()?.takeIf { current.isLoaded && !pauseAtEndOfMediaItems && preloadConfiguration.targetPreloadDurationUs > 0 }
        // На повторе одной песни следующая — она же, поэтому сравниваем и то, готово ли уже что-нибудь
        if (wanted !== nextSlot || (wanted == null) != (next == null)) {
            next?.close()
            nextSlot = wanted
            next = wanted?.let { Track(it.item, 0, isUrgent = false, ::wake) }
        }
        // Если следующая уже звучит, об этом вот-вот придёт новость, и всё устроится заново
        speaker.follow(current, next)
    }

    /** Что играет само после этой песни */
    private fun follower(): Slot? = if (repeatMode == REPEAT_MODE_ONE) slots.getOrNull(index) else step(1).takeIf { it >= 0 }?.let(slots::get)

    /** Играть или молчать — решается здесь, после каждой перемены */
    private fun settle() = speaker.turn(isPlaying)

    // MARK: Что говорит поток звука

    private val events = AtomicReference<List<Speaker.Event>>(emptyList())

    private fun reported(event: Speaker.Event) {
        if (events.getAndUpdate { it + event }.isEmpty()) scope.launch { for (one in events.getAndSet(emptyList())) change { heard(one) } }
    }

    private fun heard(event: Speaker.Event) {
        val current = track ?: return
        when (event) {
            is Speaker.Event.Moved -> if (event.from === current) {
                val slot = nextSlot
                if (event.to !== next || slot == null || slots.none { it === slot }) { advance(); return }
                val isRepeat = repeatMode == REPEAT_MODE_ONE
                current.close()
                track = event.to.also { it.hurry() }
                next = null
                nextSlot = null
                index = slots.indexOfFirst { it === slot }
                place = 0
                moved(if (isRepeat) MEDIA_ITEM_TRANSITION_REASON_REPEAT else MEDIA_ITEM_TRANSITION_REASON_AUTO)
                arrange(isAnswer = true)
            }
            is Speaker.Event.Starved -> if (event.track === current) {
                place = currentPosition
                current.wanted = Track.AFTER_PAUSE
                become(STATE_BUFFERING)
                arrange(isAnswer = true)
            }
            is Speaker.Event.Ended -> if (event.track === current) {
                // Эфир сам не кончается: `Playback` по этой причине подключается к станции заново
                if (pauseAtEndOfMediaItems) { if (isWanted) want(false, PLAY_WHEN_READY_CHANGE_REASON_END_OF_MEDIA_ITEM) } else advance()
            }
            is Speaker.Event.Failed -> if (event.track === current) fail(event.error)
            is Speaker.Event.Broken -> fail(event.error)
            is Speaker.Event.Titled -> if (event.track === current) tell { it.onMetadata(Metadata(event.title)) }
        }
    }

    /** Песня кончилась, а следующая ещё не заиграла сама */
    private fun advance() {
        val slot = follower()
        if (slot == null) {
            place = track?.duration ?: currentPosition
            finish()
            return
        }
        val isRepeat = repeatMode == REPEAT_MODE_ONE
        index = slots.indexOfFirst { it === slot }
        place = 0
        moved(if (isRepeat) MEDIA_ITEM_TRANSITION_REASON_REPEAT else MEDIA_ITEM_TRANSITION_REASON_AUTO)
        begin()
    }

    private fun fail(error: Throwable) {
        val causes = generateSequence(error) { it.cause }.toList()
        val code = when {
            causes.any { it is LineUnavailableException } || causes.any { it is IllegalArgumentException && it.stackTrace.any { line -> "javax.sound" in line.className } } -> PlaybackException.ERROR_CODE_AUDIO_TRACK_INIT_FAILED
            causes.any { it is SoundFailure } -> PlaybackException.ERROR_CODE_IO_UNSPECIFIED
            causes.any { it is AirRefused } -> PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS
            causes.any { it is SocketTimeoutException } -> PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT
            causes.any { it is java.io.IOException && it !is java.io.EOFException } -> PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED
            else -> PlaybackException.ERROR_CODE_DECODING_FAILED
        }
        place = currentPosition
        close()
        val problem = PlaybackException(error.message ?: error.javaClass.simpleName, error, code)
        playerError = problem
        playbackState = STATE_IDLE
        tell { it.onPlayerError(problem) }
        tell { it.onPlaybackStateChanged(STATE_IDLE) }
    }
}
