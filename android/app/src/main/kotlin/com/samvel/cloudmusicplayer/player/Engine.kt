package com.samvel.cloudmusicplayer.player

import android.content.Context
import android.content.Intent
import android.media.AudioManager
import android.net.Uri
import androidx.core.content.ContextCompat
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.Metadata
import androidx.media3.common.MimeTypes
import androidx.media3.common.audio.AudioProcessor.AudioFormat
import androidx.media3.common.audio.AudioProcessor.StreamMetadata
import androidx.media3.common.audio.AudioProcessor.UnhandledAudioFormatException
import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.common.util.Util
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DefaultAudioSink
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.extractor.metadata.icy.IcyInfo
import androidx.media3.extractor.metadata.id3.TextInformationFrame
import com.samvel.cloudmusicplayer.app
import com.samvel.cloudmusicplayer.core.Core
import com.samvel.cloudmusicplayer.core.LiveStation
import com.samvel.cloudmusicplayer.core.Song
import com.samvel.cloudmusicplayer.phone.CoverArt
import java.nio.ByteBuffer

/** Чем играет телефон: ExoPlayer, служба, право на звук, шторка и виджет. Что и когда играть, решает `Playback` — он один для телефона и компьютера */
object Engine {
    private val sound = AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MUSIC).build()

    /** Плеер со всеми нашими настройками. «Проверке звука» нужен такой же, но свой */
    fun build(): ExoPlayer {
        // Звук проходит через наш эквалайзер — для этого он нужен обычными 16-битными отсчётами
        val renderers = object : DefaultRenderersFactory(app) {
            override fun buildAudioSink(context: Context, enableFloatOutput: Boolean, enableAudioOutputPlaybackParams: Boolean): AudioSink =
                DefaultAudioSink.Builder(context).setAudioProcessors(arrayOf(ShaperProcessor())).build()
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

    // MARK: Служба, шторка и виджет

    /** Служба держит музыку, когда приложение свернули, и показывает кнопки в шторке */
    fun start() { runCatching { app.startService(Intent(app, PlaybackService::class.java)) }.onFailure { Core.log("Плеер: служба не запустилась — ${it.message}") } }
    fun release() = PlaybackService.release()
    fun refresh() = PlayerWidget.refresh()
    fun refreshButtons() = PlaybackService.refreshButtons()
    /** Кто сейчас управляет плеером: система, наушники, часы */
    val commander: String? get() = PlaybackService.commander

    /** Пока песни скачиваются, система не останавливает приложение */
    fun startDownloads() { runCatching { ContextCompat.startForegroundService(app, Intent(app, DownloadService::class.java)) }.onFailure { Core.log("Скачивание: служба не запустилась — ${it.message}") } }

    // MARK: Право на звук

    /** Играть вместе с другими приложениями или по очереди с ними. `isPolite` = false — играем, даже если система права на звук не дала */
    fun claim(player: ExoPlayer, isPolite: Boolean) = player.setAudioAttributes(sound, isPolite)
    val isCalling: Boolean get() = app.getSystemService(AudioManager::class.java).mode != AudioManager.MODE_NORMAL
    /** Громкость музыки и самая большая */
    val loudness: Pair<Int, Int>? get() = app.getSystemService(AudioManager::class.java).run { getStreamVolume(AudioManager.STREAM_MUSIC) to getStreamMaxVolume(AudioManager.STREAM_MUSIC) }

    // MARK: Песни для плеера

    fun item(id: String, song: Song): MediaItem = MediaItem.Builder().setMediaId(id).setUri(SongSource.address(id)).setMediaMetadata(metadata(song)).build()

    /** Вид потока указываем сами. Остальные виды (DASH, RTSP) плеер не знает: угадав такой по адресу, он закрыл бы приложение, а так станция просто «не отвечает» */
    fun item(id: String, station: LiveStation): MediaItem {
        val isHls = station.isHls || Util.inferContentType(Uri.parse(station.url)) == C.CONTENT_TYPE_HLS
        return MediaItem.Builder().setMediaId(id).setUri(station.url).setMimeType(if (isHls) MimeTypes.APPLICATION_M3U8 else MimeTypes.AUDIO_MPEG).setMediaMetadata(metadata(station.song)).build()
    }

    /** Подпись в шторке и на экране блокировки: что звучит в эфире. `title` = null — просто станция */
    fun relabel(player: ExoPlayer, index: Int, station: LiveStation, title: String?, artist: String) {
        val shown = metadata(station.song).buildUpon().apply { if (title != null) setTitle(title).setArtist(artist).setAlbumTitle(station.name) }.build()
        player.replaceMediaItem(index, player.getMediaItemAt(index).buildUpon().setMediaMetadata(shown).build())
    }

    private fun metadata(song: Song) = MediaMetadata.Builder().setTitle(song.title).setArtist(song.artist).setAlbumTitle(song.album)
        .setArtworkUri(CoverArt.address(song)).setMediaType(MediaMetadata.MEDIA_TYPE_MUSIC).setIsPlayable(true).setIsBrowsable(false).build()

    /** Название песни в эфире станция присылает вместе со звуком: сплошной поток — одной строкой, эфир кусками — метками ID3 */
    fun heard(metadata: Metadata): String? {
        val marks = (0 until metadata.length()).map { metadata[it] }
        fun mark(id: String) = marks.filterIsInstance<TextInformationFrame>().firstOrNull { it.id == id }?.values?.firstOrNull()?.takeIf { it.isNotBlank() }
        return marks.firstNotNullOfOrNull { (it as? IcyInfo)?.title } ?: mark("TIT2")?.let { listOfNotNull(mark("TPE1"), it).joinToString(" - ") }
    }
}

/** Наша обработка звука внутри ExoPlayer */
private class ShaperProcessor : BaseAudioProcessor() {
    private val shaper = SoundShaper()

    override fun onConfigure(input: AudioFormat): AudioFormat {
        if (input.encoding != C.ENCODING_PCM_16BIT) throw UnhandledAudioFormatException(input)
        return input
    }

    override fun onFlush(metadata: StreamMetadata) = shaper.start(inputAudioFormat.sampleRate, inputAudioFormat.channelCount)

    override fun queueInput(input: ByteBuffer) {
        if (input.hasRemaining()) shaper.work(input, replaceOutputBuffer(input.remaining()))
    }
}
