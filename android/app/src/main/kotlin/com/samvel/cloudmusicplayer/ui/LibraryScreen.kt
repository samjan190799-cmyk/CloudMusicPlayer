package com.samvel.cloudmusicplayer.ui

import android.text.format.Formatter
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import com.samvel.cloudmusicplayer.R
import com.samvel.cloudmusicplayer.app
import com.samvel.cloudmusicplayer.core.Core
import com.samvel.cloudmusicplayer.core.Item
import com.samvel.cloudmusicplayer.core.Library
import com.samvel.cloudmusicplayer.core.Names
import com.samvel.cloudmusicplayer.core.RUSSIAN
import com.samvel.cloudmusicplayer.core.Song
import com.samvel.cloudmusicplayer.core.songsCount
import com.samvel.cloudmusicplayer.player.Downloads
import java.text.Collator

object LibraryState {
    enum class Kind(val title: String) { Favorites("Избранное"), Downloaded("Скачанное"), Playlists("Плейлисты"), Artists("Исполнители"), Albums("Альбомы") }
    enum class Order(val title: String) { Fresh("Сначала новые"), Title("По названию"), Artist("По исполнителю") }

    var kind by mutableStateOf(Kind.Favorites)
    private var chosen by mutableStateOf(Order.entries.firstOrNull { it.name == Core.prefs.get("librarySort") } ?: Order.Fresh)
    var order: Order
        get() = chosen
        set(value) { chosen = value; Core.prefs.put("librarySort", value.name) }
    /** Поиск по своим песням */
    var filter by mutableStateOf("")

    fun arranged(songs: List<Song>): List<Song> {
        val words = filter.lowercase().split(' ').filter { it.isNotEmpty() }
        val chosen = if (words.isEmpty()) songs else songs.filter { song -> "${song.title} ${song.artist} ${song.album ?: ""}".lowercase().let { text -> words.all { it in text } } }
        val collator = Collator.getInstance(RUSSIAN).apply { strength = Collator.PRIMARY }
        return when (order) {
            Order.Fresh -> chosen
            Order.Title -> chosen.sortedWith { first, second -> collator.compare(first.title, second.title) }
            Order.Artist -> chosen.sortedWith { first, second -> collator.compare(first.artist, second.artist).let { if (it != 0) it else collator.compare(first.title, second.title) } }
        }
    }
}

@Composable
fun LibraryScreen() {
    val list = rememberLazyListState()
    val kind = LibraryState.kind
    LaunchedEffect(Nav.tops) { if (Nav.tops > 0) list.animateScrollToItem(0) }
    Column {
        TopBar("Медиатека", isLarge = true) {
            if (kind == LibraryState.Kind.Playlists) RoundButton(R.drawable.ic_add, "Новый плейлист") { newPlaylist(open = true) }
            else if (kind == LibraryState.Kind.Favorites || kind == LibraryState.Kind.Downloaded) RoundButton(R.drawable.ic_list, "Порядок песен") { openOrder() }
        }
        Chips(LibraryState.Kind.entries, kind, { it.title }, Modifier.padding(bottom = 6.dp)) { LibraryState.kind = it; LibraryState.filter = "" }
        val favorites = remember(Live.favorites, LibraryState.order, LibraryState.filter) { LibraryState.arranged(Live.favorites) }
        val downloaded = remember(Live.downloaded, LibraryState.order, LibraryState.filter) { LibraryState.arranged(Live.downloaded.map { it.song }) }
        LazyColumn(state = list, contentPadding = PaddingValues(bottom = LocalBottomSpace.current)) {
            top()
            when (kind) {
                LibraryState.Kind.Favorites -> favorites(favorites)
                LibraryState.Kind.Downloaded -> downloaded(downloaded)
                LibraryState.Kind.Playlists -> playlists()
                LibraryState.Kind.Artists -> artists()
                LibraryState.Kind.Albums -> if (Live.albums.isEmpty()) item { Empty(R.drawable.ic_album, "Альбомов пока нет", "Найдите альбом или плейлист в поиске и нажмите «В медиатеку» — он появится здесь.", "Найти музыку") { Nav.search("") } } else rows(Live.albums)
            }
        }
    }
}

private fun openOrder() {
    Nav.sheet = Sheet.Menu("Порядок песен", LibraryState.Order.entries.map { order -> Sheet.Row(order.title, if (order == LibraryState.order) R.drawable.ic_check else R.drawable.ic_list) { LibraryState.order = order } })
}

fun LazyListScope.favorites(songs: List<Song>) {
    if (Live.favorites.isEmpty()) { item { Empty(R.drawable.ic_heart, "В избранном пока пусто", "Ставьте ♥ песням, которые нравятся. По ним подстроятся «Моя волна» и радио.", "Найти музыку") { Nav.search("") } }; return }
    item(key = "buttons") { PlayButtons(songs, "favorites", "Избранное", Modifier.padding(top = 6.dp, bottom = 10.dp)) }
    item(key = "download") { DownloadBar(Live.favorites) }
    filter()
    if (songs.isEmpty()) item { Empty(R.drawable.ic_search, "Ничего не нашлось") }
    songs(songs, "favorites", "Избранное")
}

private fun LazyListScope.filter() = item(key = "filter") {
    Box(Modifier.padding(horizontal = EDGE, vertical = 10.dp)) { Field(LibraryState.filter, { LibraryState.filter = it }, "Поиск в медиатеке", icon = R.drawable.ic_search) }
}

fun LazyListScope.downloaded(songs: List<Song>) {
    val active = Live.downloading.filter { it.problem == null }
    val failed = Live.downloading.filter { it.problem != null }
    if (Live.downloading.isNotEmpty()) {
        item(key = "active") {
            Card(Modifier.padding(top = 6.dp, bottom = 10.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Label(if (active.isNotEmpty()) "Скачиваю, осталось: ${active.size}" else "Не вышло: ${failed.size}", Type.headline)
                        failed.firstOrNull()?.problem?.let { Label(it, Type.sub, colors.danger) }
                    }
                    if (failed.isNotEmpty()) Capsule("Повторить", R.drawable.ic_refresh, isMain = true) { Downloads.retry() }
                    RoundButton(R.drawable.ic_close, "Остановить всё", color = colors.second) { Downloads.cancel() }
                }
                for (task in active.filter { it.isRunning }) {
                    Spacer(Modifier.height(10.dp))
                    Label(task.song.title, Type.sub, colors.second, lines = 1)
                    Spacer(Modifier.height(5.dp))
                    Progress(task.progress)
                }
            }
        }
    }
    if (Live.downloaded.isEmpty()) {
        if (Live.downloading.isEmpty()) item { Empty(R.drawable.ic_download, "Скачанных песен нет", "Нажмите «Скачать» у песни, альбома или плейлиста — и они заиграют без интернета.") }
        return
    }
    item(key = "buttons") { PlayButtons(songs, "downloaded", "Скачанное", Modifier.padding(top = 6.dp)) }
    item(key = "size") { Label("${songsCount(Live.downloaded.size)} · ${size(Downloads.bytes)} на телефоне", Type.sub, colors.second, Modifier.padding(start = EDGE, end = EDGE, top = 12.dp)) }
    filter()
    songs(songs, "downloaded", "Скачанное")
}

fun size(bytes: Long): String = Formatter.formatShortFileSize(app, bytes)

private fun LazyListScope.playlists() {
    if (Live.playlists.isEmpty()) { item { Empty(R.drawable.ic_playlist_add, "Плейлистов пока нет", "Соберите свой или попросите ассистента: «Собери плейлист для дороги».", "Создать плейлист") { newPlaylist(open = true) } }; return }
    items(Live.playlists, key = { it.id }) { playlist ->
        Row(Modifier.fillMaxWidth().padding(horizontal = EDGE - 8.dp).press(RoundedCornerShape(20.dp), 0.98f) { Nav.open(Page.Mine(playlist.id)) }.padding(8.dp), verticalAlignment = Alignment.CenterVertically) {
            PlaylistCover(playlist.songs, playlist.id, playlist.name, Modifier.size(64.dp))
            Spacer(Modifier.width(14.dp))
            Column(Modifier.weight(1f)) { Label(playlist.name, Type.row, lines = 2); Label(songsCount(playlist.songs.size), Type.sub, colors.second) }
            Icon(R.drawable.ic_right, colors.third, 20.dp)
        }
    }
}

/** Подписки и те, у кого больше всего ♥ */
private fun LazyListScope.artists() {
    val names = Live.follows.map { Names.artistKey(it.title) }.toSet()
    val others = Live.favorites.groupBy { Names.artistKey(it.artist) }.filterKeys { it.isNotEmpty() && it !in names }.values.sortedByDescending { it.size }
    if (names.isEmpty() && others.isEmpty()) { item { Empty(R.drawable.ic_person, "Пока нет исполнителей", "Они появятся, когда в избранном будет музыка.") }; return }
    if (Live.follows.isNotEmpty()) { item { Section("Подписки", Modifier.padding(top = 0.dp)) }; rows(Live.follows) }
    if (others.isNotEmpty()) {
        item { Section("Из избранного") }
        items(others, key = { "own " + Names.artistKey(it[0].artist) }) { songs ->
            val name = Names.primary(songs[0].artist)
            val artistId = songs.firstNotNullOfOrNull { it.artistId } ?: ""
            ItemRow(Item(Item.Kind.Artist, artistId, name, songsCount(songs.size), songs.firstNotNullOfOrNull { it.cover }))
        }
    }
}

/** Обложка плейлиста: четыре песни из него или рисованная */
@Composable
fun PlaylistCover(songs: List<Song>, seed: String, name: String, modifier: Modifier = Modifier) {
    val covers = remember(songs) { songs.filter { it.cover != null }.distinctBy { it.cover }.take(4) }
    if (covers.size < 4) { Cover(covers.firstOrNull()?.cover, seed, name, modifier, pixels = 400); return }
    Column(modifier.clip(RoundedCornerShape(14.dp))) {
        for (row in covers.chunked(2)) Row(Modifier.weight(1f)) { for (song in row) Cover(song, Modifier.weight(1f).fillMaxSize(), RectangleShape) }
    }
}

@Composable
fun freeSpace(): String { val context = LocalContext.current; return Formatter.formatShortFileSize(context, context.filesDir.usableSpace) }
