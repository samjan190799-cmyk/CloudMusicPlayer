package com.samvel.cloudmusicplayer.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.runtime.Composable
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.samvel.cloudmusicplayer.R
import com.samvel.cloudmusicplayer.core.Library
import com.samvel.cloudmusicplayer.core.Song
import com.samvel.cloudmusicplayer.core.SongSet
import com.samvel.cloudmusicplayer.core.clock
import com.samvel.cloudmusicplayer.core.key
import com.samvel.cloudmusicplayer.player.Actions
import com.samvel.cloudmusicplayer.player.Downloads
import com.samvel.cloudmusicplayer.player.Playback

/** Песня в списке: играет, скачана, с ♥ или с 👎 — видно сразу */
@Composable
fun SongRow(song: Song, number: Int? = null, subtitle: String? = null, playlist: String? = null, trailing: (@Composable RowScope.() -> Unit)? = null, onClick: () -> Unit) {
    val isCurrent by remember(song) { derivedStateOf { Live.playing.song?.let { SongSet.same(it, song) } == true } }
    val isPlaying by remember { derivedStateOf { Live.playing.isPlaying } }
    val isFavorite = remember(song, Live.favorites) { Library.isFavorite(song) }
    val isDisliked = remember(song, Live.dislikes) { Library.isDisliked(song) }
    val isDownloaded = remember(song, Live.downloaded) { Downloads.find(song) != null }
    val download by remember(song) { derivedStateOf { Live.downloading.firstOrNull { it.song.key == song.key } } }
    val menu = { Nav.sheet = Sheet.OfSong(song, playlist) }
    Row(
        Modifier.fillMaxWidth().padding(horizontal = EDGE - 8.dp).press(RoundedCornerShape(20.dp), 0.98f, onLong = menu, onClick = onClick)
            .background(if (isCurrent) colors.fill else Color.Transparent).padding(start = 8.dp, top = 6.dp, bottom = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (number != null) Label("$number", Type.sub, colors.third, Modifier.width(26.dp).padding(end = 6.dp), 1, TextAlign.Center)
        Box(Modifier.size(54.dp)) {
            Cover(song, Modifier.fillMaxSize())
            if (isCurrent) Box(Modifier.fillMaxSize().clip(RoundedCornerShape(14.dp)).background(Color(0x73000000)), Alignment.Center) { Bars(isPlaying) }
        }
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f), Arrangement.spacedBy(2.dp)) {
            Label(song.title, Type.row, if (isDisliked) colors.third else colors.text, lines = 1)
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                if (isDownloaded) Icon(R.drawable.ic_downloaded, colors.good, 14.dp, about = "Скачана")
                if (song.isExplicit == true) Icon(R.drawable.ic_explicit, colors.third, 14.dp)
                Label(subtitle ?: listOfNotNull(song.artist.ifEmpty { null }, song.seconds.takeIf { it > 0 }?.let(::clock)).joinToString(" · "), Type.sub, colors.second, lines = 1)
            }
        }
        val task = download
        if (task != null) DownloadRing(task.progress, task.isRunning, task.problem != null)
        if (trailing != null) trailing()
        else {
            if (isDisliked) Icon(R.drawable.ic_thumb_down_fill, colors.third, 18.dp, Modifier.padding(horizontal = 2.dp), "Не нравится")
            else RoundButton(if (isFavorite) R.drawable.ic_heart_fill else R.drawable.ic_heart, if (isFavorite) "Убрать из избранного" else "В избранное", color = if (isFavorite) colors.accent else colors.third, size = 40.dp, iconSize = 21.dp) {
                Actions.toggleFavorite(song)
            }
            RoundButton(R.drawable.ic_more, "Ещё", color = colors.third, size = 40.dp, onClick = menu)
        }
    }
}

@Composable
private fun DownloadRing(progress: Float, isRunning: Boolean, isFailed: Boolean) = Box(Modifier.size(30.dp).semantics { contentDescription = if (isFailed) "Не скачалась" else "Скачивается" }, Alignment.Center) {
    when {
        isFailed -> Icon(R.drawable.ic_warning, colors.danger, 18.dp)
        isRunning && progress > 0 -> CircularProgressIndicator({ progress }, Modifier.size(20.dp), colors.accent, 2.5.dp, colors.fill)
        isRunning -> Spinner(size = 20.dp)
        else -> Icon(R.drawable.ic_download, colors.third, 18.dp)
    }
}

/** Список песен одной очередью: нажали на песню — дальше играют следующие */
fun LazyListScope.songs(songs: List<Song>, context: String, title: String, isNumbered: Boolean = false, playlist: String? = null, prefix: String = context) =
    itemsIndexed(songs, key = { index, song -> "$prefix $index ${song.id}" }, contentType = { _, _ -> "song" }) { index, song ->
        SongRow(song, if (isNumbered) index + 1 else null, playlist = playlist) { play(songs, index, context, title) }
    }

/** Нажали на ту, что уже играет, — пауза или дальше, а не сначала */
fun play(songs: List<Song>, index: Int, context: String, title: String) {
    val state = Playback.state.value
    val song = songs[index]
    if (state.context == context && state.song?.id == song.id) { if (state.isPlaying) Nav.isPlayerOpen = true else Playback.toggle() }
    else Playback.play(songs, index, context, title)
}

/** «Слушать» и «Перемешать» над списком */
@Composable
fun PlayButtons(songs: List<Song>, context: String, title: String, modifier: Modifier = Modifier) = Row(modifier.fillMaxWidth().padding(horizontal = EDGE), Arrangement.spacedBy(10.dp)) {
    val isMine = Live.playing.context == context
    Capsule(if (isMine && Live.playing.isPlaying) "Пауза" else if (isMine) "Дальше" else "Слушать", if (isMine && Live.playing.isPlaying) R.drawable.ic_pause else R.drawable.ic_play, true, Modifier.weight(1f), songs.isNotEmpty()) {
        if (isMine) Playback.toggle() else Playback.play(songs, 0, context, title)
    }
    Capsule("Перемешать", R.drawable.ic_shuffle, modifier = Modifier.weight(1f), isEnabled = songs.size > 1) { Playback.play(songs, 0, context, title, isShuffled = true) }
}

/** Скачать список: сколько уже есть, сколько осталось и что происходит сейчас */
@Composable
fun DownloadBar(songs: List<Song>, modifier: Modifier = Modifier) {
    if (songs.isEmpty()) return
    val ready = remember(songs, Live.downloaded) { songs.count { Downloads.find(it) != null } }
    val keys = remember(songs) { songs.map { it.key }.toSet() }
    val tasks = Live.downloading.filter { it.song.key in keys }
    val active = tasks.filter { it.problem == null }
    val failed = tasks.size - active.size
    val left = songs.size - ready
    Row(modifier.fillMaxWidth().padding(horizontal = EDGE).clip(RoundedCornerShape(18.dp)).background(colors.card).padding(start = 14.dp, end = 8.dp, top = 8.dp, bottom = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(if (left == 0) R.drawable.ic_downloaded else R.drawable.ic_download, if (left == 0) colors.good else colors.second, 22.dp)
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f), Arrangement.spacedBy(5.dp)) {
            Label(
                when {
                    left == 0 -> "Всё скачано — играет без интернета"
                    active.isNotEmpty() -> "Скачиваю: $ready из ${songs.size}"
                    failed > 0 -> "Скачано $ready из ${songs.size}, не вышло: $failed"
                    ready > 0 -> "Скачано $ready из ${songs.size}"
                    else -> "Скачать, чтобы слушать без интернета"
                },
                Type.sub, colors.text,
            )
            if (active.isNotEmpty()) Progress((ready + active.sumOf { it.progress.toDouble() }.toFloat()) / songs.size)
        }
        if (active.isNotEmpty()) RoundButton(R.drawable.ic_close, "Остановить скачивание", size = 40.dp, color = colors.second) { active.forEach { Downloads.cancel(it.song) } }
        else if (left > 0) Label(if (failed > 0) "Повторить" else if (ready > 0) "Докачать" else "Скачать", Type.button, colors.accent, Modifier.press(CircleShape) { Downloads.add(songs) }.padding(horizontal = 12.dp, vertical = 10.dp))
        else Spacer(Modifier.height(40.dp))
    }
}

@Composable
fun Progress(value: Float, color: Color = colors.accent, modifier: Modifier = Modifier) = Box(modifier.fillMaxWidth().height(4.dp).clip(CircleShape).background(colors.fill)) {
    Box(Modifier.fillMaxWidth(value.coerceIn(0.01f, 1f)).height(4.dp).background(color, CircleShape))
}
