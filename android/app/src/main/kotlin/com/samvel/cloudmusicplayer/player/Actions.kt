package com.samvel.cloudmusicplayer.player

import android.content.Context
import android.content.Intent
import android.os.SystemClock
import com.samvel.cloudmusicplayer.R
import com.samvel.cloudmusicplayer.core.Assistant
import com.samvel.cloudmusicplayer.core.Catalog
import com.samvel.cloudmusicplayer.core.Core
import com.samvel.cloudmusicplayer.core.Item
import com.samvel.cloudmusicplayer.core.Library
import com.samvel.cloudmusicplayer.core.Names
import com.samvel.cloudmusicplayer.core.Opinions
import com.samvel.cloudmusicplayer.core.Playlist
import com.samvel.cloudmusicplayer.core.Song
import com.samvel.cloudmusicplayer.core.artistKey
import com.samvel.cloudmusicplayer.core.songsCount
import com.samvel.cloudmusicplayer.phone.Messages
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch

/** Что можно сделать с песней — одинаково в плеере, строках, виджете и шторке. Каждое действие говорит, что получилось */
object Actions {
    private var lastDislike = 0L
    /** Песни с ♥ сами скачиваются */
    const val AUTO_DOWNLOAD = "autoDownloadFavorites"

    private fun short(text: String) = if (text.length > 28) text.take(27).trim() + "…" else text

    /** ♥ у песни, которая играет, или у той, что в строке */
    fun toggleFavorite(song: Song? = null) {
        val state = Playback.state.value
        if (song == null && state.isLive) { saveFromAir(state.air); return }
        val chosen = song ?: state.song
        if (chosen == null) { Messages.show("Сейчас ничего не играет, ♥ ставить нечему", R.drawable.ic_heart); return }
        val isFavorite = Library.toggleFavorite(chosen)
        if (isFavorite && Core.prefs.bool(AUTO_DOWNLOAD, true)) Downloads.add(listOf(chosen))
        val isRadio = Playback.favoriteChanged(chosen, isFavorite)
        when {
            isFavorite && isRadio -> Messages.show("В избранном — дальше будет больше похожего", R.drawable.ic_heart_fill)
            isFavorite -> Messages.show("Добавлено в избранное", R.drawable.ic_heart_fill)
            else -> Messages.show("Убрано из избранного", R.drawable.ic_heart, "Вернуть") { if (!Library.isFavorite(chosen)) toggleFavorite(chosen) }
        }
    }

    /** 👎: песня больше не включится сама, играет следующая. У отмеченной — снимает отметку */
    fun dislike(song: Song? = null) {
        val state = Playback.state.value
        if (song == null && state.isLive) return
        val chosen = song ?: state.song
        if (chosen == null) { Messages.show("Сейчас ничего не играет, 👎 ставить нечему", R.drawable.ic_thumb_down); return }
        // Второе касание двойного нажатия пришлось бы уже на следующую песню
        if (SystemClock.elapsedRealtime() - lastDislike < 800) return
        lastDislike = SystemClock.elapsedRealtime()
        if (Library.isDisliked(chosen)) {
            val isBack = Library.undoDislike(chosen)
            PlayerWidget.refresh()
            Messages.show(if (isBack) "Отметка снята, песня снова в избранном" else "Отметка «не нравится» снята", R.drawable.ic_thumb_down)
            return
        }
        val artist = chosen.artistKey
        val wasOut = artist.isNotEmpty() && Library.opinions().isOut(artist)
        val mark = Library.dislike(chosen)
        val isOut = !wasOut && artist.isNotEmpty() && Library.opinions().isOut(artist)
        val (undo, isRadio) = Playback.dislike(chosen)
        PlayerWidget.refresh()
        val text = if (isOut) "${short(Names.primary(chosen.artist))} больше не будет в радио и «Моей волне»"
        else "«${short(chosen.title)}» больше не включим" + (if (mark.wasFavorite) ", из избранного убрали" else "") + if (isRadio) ", похожего будет меньше" else ""
        Messages.show(text, R.drawable.ic_thumb_down_fill, "Вернуть") {
            Library.undoDislike(chosen)
            undo()
            PlayerWidget.refresh()
        }
    }

    fun playFavorites() {
        val songs = Library.favorites.value
        if (songs.isEmpty()) { Messages.show("В избранном пока пусто. Ставьте ♥ песням, которые нравятся", R.drawable.ic_heart); return }
        Playback.play(songs, context = "favorites", title = "Избранное", isShuffled = true)
    }

    /** Песня из эфира: находим её в каталоге и добавляем в избранное */
    fun saveFromAir(text: String?) {
        if (text == null) { Messages.show("Станция не сообщает, какая песня звучит", R.drawable.ic_live); return }
        Playback.scope.launch {
            val parts = text.split(" - ", limit = 2)
            val found = if (parts.size == 2) Catalog.find(parts[1], parts[0]) else Catalog.find(text, "")
            val song = (found as? Catalog.Outcome.Found)?.song
            when {
                song == null -> Messages.show(if (found is Catalog.Outcome.Silent) "Каталог не отвечает — попробуйте позже" else "Не нашли «$text»", R.drawable.ic_warning)
                Library.isFavorite(song) -> Messages.show("«${song.title}» уже в избранном", R.drawable.ic_heart_fill)
                else -> { Library.addFavorites(listOf(song)); Playback.favoriteChanged(song, true); Messages.show("«${song.title}» — в избранном", R.drawable.ic_heart_fill) }
            }
        }
    }

    fun follow(artist: Item) {
        val isFollowed = Library.toggleFollow(artist)
        Messages.show(if (isFollowed) "Вы подписаны на ${artist.title}" else "Отписались от ${artist.title}", if (isFollowed) R.drawable.ic_followed else R.drawable.ic_follow)
    }

    fun addToPlaylist(playlist: Playlist, songs: List<Song>) {
        val added = Library.addToPlaylist(playlist.id, songs)
        Messages.show(
            when {
                added == 0 -> if (songs.size == 1) "Уже есть в «${playlist.name}»" else "Все эти песни уже есть в «${playlist.name}»"
                songs.size == 1 -> "Добавлено в «${playlist.name}»"
                else -> "В «${playlist.name}» добавлено: ${songsCount(added)}"
            },
            R.drawable.ic_playlist_add,
        )
    }

    fun share(context: Context, song: Song) {
        val video = SongSource.playing[song.id] ?: song.videoId
        val link = video?.let { "\nhttps://youtu.be/$it" } ?: ""
        val intent = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, "${song.artist} — ${song.title}$link")
        context.startActivity(Intent.createChooser(intent, "Поделиться песней").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    /** Ассистент — один на приложение: пока открыт другой экран, он дальше ищет песни */
    val assistant: Assistant by lazy {
        val scope = CoroutineScope(Playback.scope.coroutineContext + Dispatchers.Main.immediate)
        Assistant(scope, object : Assistant.Phone {
            override val current: Song? get() = Playback.current?.takeUnless { Playback.state.value.isLive }
            override val downloaded: List<Song> get() = Downloads.done.value.map { it.song }
            override fun play(songs: List<Song>) = Playback.play(songs, title = "Подборка ассистента")
            override fun download(songs: List<Song>) = Downloads.add(songs)
            override fun toast(text: String) = Messages.show(text, R.drawable.ic_sparkles)
        }).apply { load() }
    }

    fun isOut(artist: String): Boolean = Library.opinions().let { opinions: Opinions -> opinions.isOut(Names.artistKey(artist)) }
}
