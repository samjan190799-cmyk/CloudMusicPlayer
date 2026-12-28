package com.samvel.cloudmusicplayer.ui

import android.os.Build
import android.os.SystemClock
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.ModalBottomSheetProperties
import androidx.compose.material3.SheetValue
import androidx.compose.material3.rememberBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.DialogWindowProvider
import com.samvel.cloudmusicplayer.R
import com.samvel.cloudmusicplayer.core.Item
import com.samvel.cloudmusicplayer.core.Library
import com.samvel.cloudmusicplayer.core.Names
import com.samvel.cloudmusicplayer.core.Song
import com.samvel.cloudmusicplayer.core.SoundFinder
import com.samvel.cloudmusicplayer.core.StreamFinder
import com.samvel.cloudmusicplayer.core.songsCount
import com.samvel.cloudmusicplayer.phone.Messages
import com.samvel.cloudmusicplayer.player.Actions
import com.samvel.cloudmusicplayer.player.Downloads
import com.samvel.cloudmusicplayer.player.Entry
import com.samvel.cloudmusicplayer.player.Playback
import com.samvel.cloudmusicplayer.player.SleepTimer
import com.samvel.cloudmusicplayer.player.SongSource
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

@Composable
fun SheetHost() {
    val sheet = Nav.sheet ?: return
    // Из листа открыли другой лист: он появляется заново, а не остаётся спрятанным, как прошлый
    key(sheet) { SheetView(sheet) }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SheetView(sheet: Sheet) {
    // Длинные листы сначала открываются наполовину, короткие — сразу целиком
    val places = if (sheet is Sheet.OfSong || sheet is Sheet.Queue) setOf(SheetValue.Hidden, SheetValue.PartiallyExpanded, SheetValue.Expanded) else setOf(SheetValue.Hidden, SheetValue.Expanded)
    val state = rememberBottomSheetState(SheetValue.Hidden, places)
    val scope = rememberCoroutineScope()
    val close: (() -> Unit) -> Unit = { then -> scope.launch { state.hide(); if (Nav.sheet === sheet) Nav.sheet = null; then() } }
    ModalBottomSheet(
        { if (Nav.sheet === sheet) Nav.sheet = null }, sheetState = state, containerColor = colors.raised, contentColor = colors.text, shape = RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp),
        dragHandle = { Box(Modifier.padding(top = 10.dp, bottom = 6.dp).size(38.dp, 5.dp).background(colors.off, CircleShape)) },
        // Лист — отдельное окно: часы над ним остаются такими, какими были, а полоска внизу лежит уже на самом листе
        properties = ModalBottomSheetProperties(isAppearanceLightStatusBars = !colors.isNight && !Nav.isPlayerOpen, isAppearanceLightNavigationBars = !colors.isNight),
    ) {
        ButtonsBacking()
        when (sheet) {
            is Sheet.OfSong -> SongMenu(sheet.song, sheet.playlist, close)
            is Sheet.AddTo -> PlaylistPicker(sheet.songs, close)
            is Sheet.Name -> NameField(sheet, close)
            is Sheet.Ask -> Question(sheet, close)
            is Sheet.Menu -> Column(Modifier.navigationBarsPadding().padding(bottom = 10.dp)) {
                Label(sheet.title, Type.headline, modifier = Modifier.padding(horizontal = EDGE, vertical = 8.dp), lines = 2)
                for (row in sheet.rows) MenuRow(row.title, row.icon, color = if (row.isDanger) colors.danger else colors.text) { close(row.onClick) }
            }
            Sheet.Queue -> Queue()
            Sheet.Sleep -> Sleep(close)
            Sheet.Speed -> Speed()
        }
    }
}

/** Лист, открытый наполовину, уходит под кнопки «Назад» и «Домой»: без подложки они ложились бы прямо на строки. Там, где вместо кнопок жесты, система её не рисует */
@Composable
private fun ButtonsBacking() {
    val window = (LocalView.current.parent as? DialogWindowProvider)?.window ?: return
    val color = colors.raised.copy(alpha = 0.92f).toArgb()
    @Suppress("DEPRECATION")
    SideEffect { if (Build.VERSION.SDK_INT >= 29) window.isNavigationBarContrastEnforced = true else window.navigationBarColor = color }
}

// MARK: Песня

@Composable
private fun SongMenu(song: Song, playlist: String?, close: (() -> Unit) -> Unit) {
    val context = LocalContext.current
    val isFavorite = Library.isFavorite(song)
    val isDisliked = Library.isDisliked(song)
    val isDownloaded = Downloads.find(song) != null
    Column(Modifier.verticalScroll(rememberScrollState()).navigationBarsPadding().padding(bottom = 10.dp)) {
        Row(Modifier.padding(horizontal = EDGE, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            Cover(song, Modifier.size(56.dp))
            Spacer(Modifier.width(14.dp))
            Column(Modifier.weight(1f)) {
                Label(song.title, Type.headline, lines = 2)
                Label(listOfNotNull(song.artist, song.album).joinToString(" · "), Type.sub, colors.second, lines = 1)
            }
        }
        Line(Modifier.padding(vertical = 4.dp))
        MenuRow(if (isFavorite) "Убрать из избранного" else "В избранное", if (isFavorite) R.drawable.ic_heart_fill else R.drawable.ic_heart) { close { Actions.toggleFavorite(song) } }
        MenuRow(if (isDisliked) "Снять «не нравится»" else "Не нравится", if (isDisliked) R.drawable.ic_thumb_down_fill else R.drawable.ic_thumb_down, if (isDisliked) null else "Больше не включать сама") { close { Actions.dislike(song) } }
        MenuRow("Играть следующей", R.drawable.ic_play_next) { close { Playback.playNext(listOf(song)) } }
        MenuRow("В очередь", R.drawable.ic_queue) { close { Playback.addToQueue(listOf(song)) } }
        MenuRow("Добавить в плейлист", R.drawable.ic_playlist_add) { close { Nav.sheet = Sheet.AddTo(listOf(song)) } }
        if (playlist != null) MenuRow("Убрать из этого плейлиста", R.drawable.ic_close) { close { Library.removeFromPlaylist(playlist, song) } }
        if (isDownloaded) MenuRow("Удалить скачанное", R.drawable.ic_trash, color = colors.danger) { close { Downloads.delete(listOf(song)); Messages.show("Файл удалён, песня играет из интернета", R.drawable.ic_trash) } }
        else MenuRow("Скачать", R.drawable.ic_download) { close { Downloads.add(listOf(song)) } }
        MenuRow("Похожие песни", R.drawable.ic_similar) { close { Nav.open(Page.Similar(song)) } }
        if (song.artist.isNotEmpty()) MenuRow("Исполнитель", R.drawable.ic_person, Names.primary(song.artist)) { close { openArtist(song) } }
        if (song.albumId != null && song.album != null) MenuRow("Альбом", R.drawable.ic_album, song.album) { close { openAlbum(song) } }
        MenuRow("Поделиться", R.drawable.ic_share) { close { Actions.share(context, song) } }
        if (!song.isYouTube && !isDownloaded) MenuRow("Играет не та песня", R.drawable.ic_refresh, "Найти другую запись на YouTube") { close { findAnother(song) } }
    }
}

fun openArtist(song: Song) = Nav.open(Page.Artist(Item(Item.Kind.Artist, song.artistId ?: "", Names.primary(song.artist))))
fun openAlbum(song: Song) { Nav.open(Page.Album(Item(Item.Kind.Album, song.albumId ?: return, song.album ?: "", song.artist, song.cover, song.artist, song.artistId))) }

/** Звук ищется по названию, и иногда попадается не та запись: эту больше не берём, ищем следующую */
private fun findAnother(song: Song) {
    val old = SongSource.playing[song.id] ?: SoundFinder.known(song)?.videoId
    if (old == null) { Messages.show("Сначала включите эту песню", R.drawable.ic_info); return }
    SoundFinder.forget(song, old)
    StreamFinder.forget(old)
    val entry = Playback.state.value.entry?.takeIf { it.song.id == song.id }
    if (entry != null) Playback.reload()
    Messages.show("Ищу другую запись этой песни", R.drawable.ic_refresh)
}

// MARK: Плейлисты

@Composable
private fun PlaylistPicker(songs: List<Song>, close: (() -> Unit) -> Unit) = LazyColumn(Modifier.navigationBarsPadding()) {
    item { Label("Добавить в плейлист", Type.title, modifier = Modifier.padding(horizontal = EDGE, vertical = 8.dp)) }
    item {
        MenuRow("Новый плейлист", R.drawable.ic_add, color = colors.accent) {
            close { newPlaylist(songs) }
        }
    }
    items(Live.playlists, key = { it.id }) { playlist ->
        Row(Modifier.fillMaxWidth().press(RoundedCornerShape(0.dp), 1f) { close { Actions.addToPlaylist(playlist, songs) } }.padding(horizontal = EDGE, vertical = 7.dp), verticalAlignment = Alignment.CenterVertically) {
            PlaylistCover(playlist.songs, playlist.id, playlist.name, Modifier.size(48.dp))
            Spacer(Modifier.width(14.dp))
            Column {
                Label(playlist.name, Type.row, lines = 1)
                Label(songsCount(playlist.songs.size), Type.sub, colors.second)
            }
        }
    }
    item { Spacer(Modifier.height(16.dp)) }
}

fun newPlaylist(songs: List<Song> = emptyList(), open: Boolean = false) {
    Nav.sheet = Sheet.Name("Новый плейлист", "", "Создать") { name ->
        val playlist = Library.createPlaylist(name, songs)
        if (open) Nav.open(Page.Mine(playlist.id)) else Messages.show("Плейлист «${playlist.name}» создан", R.drawable.ic_playlist_add)
    }
}

@Composable
private fun NameField(sheet: Sheet.Name, close: (() -> Unit) -> Unit) {
    var text by remember { mutableStateOf(sheet.text) }
    val focus = remember { FocusRequester() }
    // Пробел в пароле — тоже его часть
    val done = { if (text.isNotBlank()) close { sheet.onDone(if (sheet.isSecret) text else text.trim()) } }
    LaunchedEffect(Unit) { delay(150); focus.requestFocus() }
    Column(Modifier.navigationBarsPadding().padding(horizontal = EDGE).padding(bottom = 18.dp), Arrangement.spacedBy(14.dp)) {
        Label(sheet.title, Type.title)
        if (sheet.isSecret) Field(text, { text = it }, sheet.hint, Modifier.focusRequester(focus), isSecret = true, canShow = true, capitals = KeyboardCapitalization.None, keys = KeyboardType.Password, onDone = done)
        else Field(text, { text = it }, sheet.hint, Modifier.focusRequester(focus), onDone = done)
        Capsule(sheet.button, isMain = true, modifier = Modifier.fillMaxWidth(), isEnabled = text.isNotBlank(), onClick = done)
    }
}

@Composable
private fun Question(sheet: Sheet.Ask, close: (() -> Unit) -> Unit) = Column(Modifier.navigationBarsPadding().padding(horizontal = EDGE).padding(bottom = 18.dp), Arrangement.spacedBy(10.dp)) {
    Label(sheet.title, Type.title)
    if (sheet.text.isNotEmpty()) Label(sheet.text, Type.body, colors.second)
    Spacer(Modifier.height(4.dp))
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Capsule("Отмена", modifier = Modifier.weight(1f)) { close {} }
        Capsule(sheet.button, isMain = true, modifier = Modifier.weight(1f)) { close(sheet.onYes) }
    }
}

// MARK: Таймер сна

@Composable
private fun Sleep(close: (() -> Unit) -> Unit) = Column(Modifier.verticalScroll(rememberScrollState()).navigationBarsPadding().padding(bottom = 10.dp)) {
    val left = SleepTimer.minutesLeft
    Label("Таймер сна", Type.title, modifier = Modifier.padding(horizontal = EDGE, vertical = 8.dp))
    if (left != null || SleepTimer.isAfterSong) {
        Label(if (left != null) "Музыка затихнет через $left мин" else "Музыка остановится после этой песни", Type.body, colors.second, Modifier.padding(horizontal = EDGE, vertical = 4.dp))
        MenuRow("Выключить таймер", R.drawable.ic_close, color = colors.danger) { close { SleepTimer.set(null) } }
    }
    for (minutes in listOf(5, 15, 30, 45, 60, 90)) MenuRow("$minutes минут", R.drawable.ic_moon) { close { SleepTimer.set(minutes); Messages.show("Музыка затихнет через $minutes минут", R.drawable.ic_moon) } }
    MenuRow("После этой песни", R.drawable.ic_note) { close { SleepTimer.setAfterSong(); Messages.show("Музыка остановится после этой песни", R.drawable.ic_moon) } }
}

@Composable
private fun Speed() = Column(Modifier.navigationBarsPadding().padding(bottom = 22.dp)) {
    Label("Скорость", Type.title, modifier = Modifier.padding(horizontal = EDGE, vertical = 8.dp))
    Chips(Playback.speeds, Live.playing.speed, ::speedTitle, onClick = Playback::changeSpeed)
}

fun speedTitle(speed: Float): String = "%s×".format(speed.toString().removeSuffix(".0").replace('.', ','))

// MARK: Очередь

@Composable
private fun Queue() {
    val state = Live.playing
    val list = rememberLazyListState()
    val upcoming = state.upcoming.take(200)
    val carrier = rememberCarrier(list) { from, to ->
        val now = Playback.state.value
        val start = now.queue.indexOfFirst { it.id == from }
        val end = now.queue.indexOfFirst { it.id == to }
        (start >= 0 && end > now.index).also { if (it) Playback.move(start, end) }
    }
    LazyColumn(state = list, modifier = Modifier.navigationBarsPadding()) {
        item(key = "now") {
            Row(Modifier.fillMaxWidth().padding(start = EDGE, end = 10.dp, bottom = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Label("Дальше", Type.title)
                    state.title?.let { Label(it, Type.sub, colors.second, lines = 1) }
                }
                if (state.isEndless) Label("Не кончается", Type.caption, colors.second, Modifier.padding(end = 10.dp))
                else if (!state.isLive) {
                    RoundButton(R.drawable.ic_shuffle, "Перемешать", color = if (state.isShuffled) colors.accent else colors.second) { Playback.toggleShuffle() }
                    RoundButton(R.drawable.ic_playlist_add, "Сохранить очередь плейлистом", color = colors.second) { newPlaylist(state.queue.map { it.song }) }
                }
            }
        }
        if (upcoming.isEmpty()) item(key = "empty") { Empty(R.drawable.ic_queue, "Дальше пусто", if (state.isEndless) "Новые песни уже подбираются" else "Зажмите песню в любом списке и нажмите «В очередь»") }
        itemsIndexed(upcoming, key = { _, entry -> entry.id }) { _, entry ->
            Box((if (carrier.key == entry.id) Modifier else Modifier.animateItem()).then(carrier.row(entry.id)).background(colors.raised)) {
                SongRow(entry.song, trailing = {
                    RoundButton(R.drawable.ic_close, "Убрать из очереди", color = colors.third, size = 40.dp, iconSize = 18.dp) { Playback.remove(entry) }
                    if (!state.isLive) Icon(R.drawable.ic_drag, colors.third, 24.dp, Modifier.padding(horizontal = 8.dp).then(carrier.handle(entry.id)), "Удерживайте, чтобы переставить")
                }) { Playback.jump(entry) }
            }
        }
        item(key = "end") { Spacer(Modifier.height(20.dp)) }
    }
}

/** Сколько осталось до конца таймера — для кнопки в плеере */
@Composable
fun sleepCaption(): String? {
    val until by SleepTimer.until.collectAsState()
    var now by remember { mutableLongStateOf(SystemClock.elapsedRealtime()) }
    LaunchedEffect(until) { while (until != null) { now = SystemClock.elapsedRealtime(); delay(5_000) } }
    val end = until ?: return null
    return if (end == SleepTimer.AFTER_SONG) "1 ♪" else "${((end - now).coerceAtLeast(0) / 60_000) + 1} м"
}
