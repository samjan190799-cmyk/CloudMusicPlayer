package androidx.media3.common

/**
 * Плеер глазами `Playback`: те же имена и то же поведение, что у Media3 на Android, — поэтому очередь, радио, волна и таймер сна
 * для телефона и компьютера написаны один раз. Самой библиотеки Media3 здесь нет, она только для Android; играет `SoundPlayer`.
 * Объявлено лишь то, чем пользуется приложение
 */
interface Player {
    interface Listener {
        /** Приходит чуть позже остальных, одним вызовом на все перемены */
        fun onEvents(player: Player, events: Events) = Unit
        fun onMediaItemTransition(item: MediaItem?, reason: Int) = Unit
        fun onPlayerError(error: PlaybackException) = Unit
        fun onPlaybackStateChanged(state: Int) = Unit
        fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) = Unit
        fun onIsPlayingChanged(isPlaying: Boolean) = Unit
        fun onMetadata(metadata: Metadata) = Unit
    }

    class Events

    fun addListener(listener: Listener)
    fun removeListener(listener: Listener)

    val mediaItemCount: Int
    val currentMediaItemIndex: Int
    /** −1 — дальше ничего нет */
    val nextMediaItemIndex: Int
    val previousMediaItemIndex: Int
    fun hasNextMediaItem() = nextMediaItemIndex >= 0
    fun hasPreviousMediaItem() = previousMediaItemIndex >= 0
    fun getMediaItemAt(index: Int): MediaItem

    fun setMediaItems(items: List<MediaItem>, start: Int, milliseconds: Long)
    fun setMediaItem(item: MediaItem) = setMediaItems(listOf(item), 0, C.TIME_UNSET)
    fun addMediaItems(index: Int, items: List<MediaItem>)
    fun addMediaItems(items: List<MediaItem>) = addMediaItems(mediaItemCount, items)
    fun addMediaItem(index: Int, item: MediaItem) = addMediaItems(index, listOf(item))
    fun replaceMediaItems(from: Int, to: Int, items: List<MediaItem>)
    fun replaceMediaItem(index: Int, item: MediaItem) = replaceMediaItems(index, index + 1, listOf(item))
    fun removeMediaItems(from: Int, to: Int)
    fun removeMediaItem(index: Int) = removeMediaItems(index, index + 1)
    fun moveMediaItem(from: Int, to: Int)

    fun prepare()
    fun play() { playWhenReady = true }
    fun pause() { playWhenReady = false }
    fun stop()
    fun release()

    /** `C.TIME_UNSET` — с начала песни, а в эфире — с того места, где он сейчас */
    fun seekTo(index: Int, milliseconds: Long)
    fun seekTo(milliseconds: Long) = seekTo(currentMediaItemIndex, milliseconds)
    fun seekToDefaultPosition() = seekTo(currentMediaItemIndex, C.TIME_UNSET)
    fun seekToNextMediaItem() { if (hasNextMediaItem()) seekTo(nextMediaItemIndex, C.TIME_UNSET) }
    fun seekToPreviousMediaItem() { if (hasPreviousMediaItem()) seekTo(previousMediaItemIndex, C.TIME_UNSET) }

    var playWhenReady: Boolean
    val playbackState: Int
    val isPlaying: Boolean
    val playerError: PlaybackException?
    val currentPosition: Long
    val bufferedPosition: Long
    /** `C.TIME_UNSET` — неизвестна, как у эфира */
    val duration: Long
    var volume: Float
    var repeatMode: Int
    val playbackParameters: PlaybackParameters
    fun setPlaybackSpeed(speed: Float)

    companion object {
        const val STATE_IDLE = 1
        const val STATE_BUFFERING = 2
        const val STATE_READY = 3
        const val STATE_ENDED = 4

        const val REPEAT_MODE_OFF = 0
        const val REPEAT_MODE_ONE = 1
        const val REPEAT_MODE_ALL = 2

        const val MEDIA_ITEM_TRANSITION_REASON_REPEAT = 0
        const val MEDIA_ITEM_TRANSITION_REASON_AUTO = 1
        const val MEDIA_ITEM_TRANSITION_REASON_SEEK = 2
        const val MEDIA_ITEM_TRANSITION_REASON_PLAYLIST_CHANGED = 3

        const val PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST = 1
        const val PLAY_WHEN_READY_CHANGE_REASON_AUDIO_FOCUS_LOSS = 2
        const val PLAY_WHEN_READY_CHANGE_REASON_AUDIO_BECOMING_NOISY = 3
        const val PLAY_WHEN_READY_CHANGE_REASON_REMOTE = 4
        const val PLAY_WHEN_READY_CHANGE_REASON_END_OF_MEDIA_ITEM = 5
    }
}

object C {
    const val TIME_UNSET = Long.MIN_VALUE + 1
}

/** Песня или станция в списке плеера. По адресу `cloud://song/…` звук находит `SongSource`, остальные адреса — эфир */
data class MediaItem(val mediaId: String, val address: String, val isLive: Boolean = false, /** Эфир кусками по списку */ val isHls: Boolean = false)

/** Что станция сообщила вместе со звуком */
class Metadata(val title: String)

class PlaybackParameters(val speed: Float)

class PlaybackException(message: String?, cause: Throwable?, val errorCode: Int) : Exception(message, cause) {
    val errorCodeName: String get() = when (errorCode) {
        ERROR_CODE_IO_UNSPECIFIED -> "ERROR_CODE_IO_UNSPECIFIED"
        ERROR_CODE_IO_NETWORK_CONNECTION_FAILED -> "ERROR_CODE_IO_NETWORK_CONNECTION_FAILED"
        ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT -> "ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT"
        ERROR_CODE_IO_BAD_HTTP_STATUS -> "ERROR_CODE_IO_BAD_HTTP_STATUS"
        ERROR_CODE_DECODING_FAILED -> "ERROR_CODE_DECODING_FAILED"
        ERROR_CODE_AUDIO_TRACK_INIT_FAILED -> "ERROR_CODE_AUDIO_TRACK_INIT_FAILED"
        else -> "ERROR_CODE_$errorCode"
    }

    companion object {
        const val ERROR_CODE_IO_UNSPECIFIED = 2000
        const val ERROR_CODE_IO_NETWORK_CONNECTION_FAILED = 2001
        const val ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT = 2002
        const val ERROR_CODE_IO_BAD_HTTP_STATUS = 2004
        const val ERROR_CODE_DECODING_FAILED = 4003
        const val ERROR_CODE_AUDIO_TRACK_INIT_FAILED = 5001
    }
}
