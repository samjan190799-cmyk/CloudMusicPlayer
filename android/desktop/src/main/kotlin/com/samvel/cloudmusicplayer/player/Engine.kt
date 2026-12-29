package com.samvel.cloudmusicplayer.player

import androidx.media3.common.MediaItem
import androidx.media3.common.Metadata
import androidx.media3.exoplayer.ExoPlayer
import com.samvel.cloudmusicplayer.core.LiveStation
import com.samvel.cloudmusicplayer.core.Song
import com.samvel.cloudmusicplayer.phone.CoverArt
import com.samvel.cloudmusicplayer.phone.Windows
import kotlin.math.roundToInt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Чем играет компьютер. Что и когда играть, решает `Playback` — он один для телефона и компьютера */
object Engine {
    /** Проверкам колонки не нужны */
    internal var output: () -> Output = { if (Windows.isHere) AnyOutput(WindowsOutput(), LineOutput()) else LineOutput() }

    /** «Проверке звука» нужен такой же плеер, но свой */
    fun build(): ExoPlayer = SoundPlayer(output())

    // Программу держит открытой её окно, а не служба, как на телефоне: запускать и останавливать нечего
    fun start() = Unit
    fun release() = Unit
    fun startDownloads() = Unit
    fun refresh() = MediaCard.refresh()
    fun refreshButtons() = Unit
    /** Кто сейчас управляет плеером: карточка Windows, клавиатура, наушники */
    val commander: String? get() = MediaCard.commander

    // Windows сама складывает звук всех программ: просить право на него не нужно
    @Suppress("UNUSED_PARAMETER")
    fun claim(player: ExoPlayer, isPolite: Boolean) = Unit
    const val isCalling = false
    /** Громкость в программе, в процентах */
    val loudness: Pair<Int, Int>? get() = (if (Volume.isMuted) 0 else (Volume.level * 100).roundToInt()) to 100

    // MARK: Песни для плеера

    @Suppress("UNUSED_PARAMETER")
    fun item(id: String, song: Song) = MediaItem(id, SongSource.address(id))

    fun item(id: String, station: LiveStation) = MediaItem(id, station.url, isLive = true, isHls = station.isHls || station.url.substringBefore('?').endsWith(".m3u8", ignoreCase = true))

    /** Что звучит в эфире, карточка Windows узнаёт сама — из `Playback.state` */
    @Suppress("UNUSED_PARAMETER")
    fun relabel(player: ExoPlayer, index: Int, station: LiveStation, title: String?, artist: String) = Unit

    /** Название песни в эфире станция присылает вместе со звуком */
    fun heard(metadata: Metadata): String? = metadata.title.ifBlank { null }
}

/** Карточка с песней в Windows: рядом с громкостью и на экране блокировки. Через неё же приходят кнопки с клавиатуры и наушников */
internal object MediaCard {
    private var isOpen = false
    private var shown: Triple<String, String, String?>? = null
    private var painter: Job? = null
    var commander: String? = null
        private set

    /** `window` — номер окна программы в Windows */
    fun open(window: Long) {
        isOpen = Windows.openCard(window)
        Windows.onButton = { button, place -> Playback.scope.launch(Dispatchers.Main) { press(button, place) } }
        refresh()
    }

    private fun press(button: Windows.Button, place: Long) {
        commander = "кнопка на клавиатуре или карточка Windows"
        try {
            when (button) {
                Windows.Button.Play -> if (!Playback.state.value.isPlaying) Playback.toggle()
                Windows.Button.Pause, Windows.Button.Stop -> Playback.pause()
                Windows.Button.Next -> Playback.next()
                Windows.Button.Previous -> Playback.previous()
                Windows.Button.Forward -> Playback.seek(Playback.position + 10_000)
                Windows.Button.Back -> Playback.seek(Playback.position - 10_000)
                Windows.Button.Seek -> Playback.seek(place)
            }
        } finally { commander = null }
    }

    fun refresh() {
        if (!isOpen) return
        val state = Playback.state.value
        val song = state.song
        if (song == null) { shown = null; Windows.showState(Windows.State.Closed, false, false, 0, 0); return }
        val air = state.air?.split(" - ", limit = 2)
        val title = air?.last() ?: song.title
        val artist = if (air == null) song.artist else if (air.size == 2) air[0] else song.title
        val label = Triple(title, artist, song.id)
        if (label != shown) {
            val isSame = shown?.third == song.id
            shown = label
            painter?.cancel()
            // Сначала подпись, обложка — как только придёт: прежняя картинка у новой песни путает
            if (!isSame) Windows.showSong(title, artist, song.album.orEmpty(), null)
            painter = Playback.scope.launch { val picture = withContext(Dispatchers.IO) { CoverArt.file(song) }; Windows.showSong(title, artist, song.album.orEmpty(), picture) }
        }
        Windows.showState(
            if (state.isLoading) Windows.State.Changing else if (state.isPlaying) Windows.State.Playing else Windows.State.Paused,
            canNext = true, canPrevious = true, if (state.isLive) 0 else Playback.position, if (state.isLive) 0 else Playback.duration,
        )
    }
}
