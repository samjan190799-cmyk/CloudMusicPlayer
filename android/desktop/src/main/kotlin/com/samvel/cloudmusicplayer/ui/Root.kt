package com.samvel.cloudmusicplayer.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.tween
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.Image
import androidx.compose.foundation.ScrollbarStyle
import androidx.compose.foundation.VerticalScrollbar
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollbarAdapter
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.PointerEventType
import androidx.compose.ui.input.pointer.onPointerEvent
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.samvel.cloudmusicplayer.R
import com.samvel.cloudmusicplayer.core.Playlist
import com.samvel.cloudmusicplayer.core.songsCount
import com.samvel.cloudmusicplayer.phone.DrawnCover

/** Окно программы: слева — разделы и плейлисты, посередине — страница, внизу — плеер */
@OptIn(ExperimentalComposeUiApi::class)
@Composable
fun Root() = CloudTheme {
    val density = LocalDensity.current.density
    val focus = LocalFocusManager.current
    SideEffect { Keys.density = density; DrawnCover.density = density; Keys.release = { focus.clearFocus() } }
    var notes by remember { mutableIntStateOf(0) }
    // Плеер закрывает окно целиком: то, что под ним, не должны находить помощники вроде «Экранного диктора»
    val under = if (Nav.isPlayerOpen) Modifier.clearAndSetSemantics {} else Modifier
    BoxWithConstraints(with(Keys) { Modifier.fillMaxSize().background(colors.background).watched() }) {
        val isWide = maxWidth >= 860.dp
        Column(under) {
            Row(Modifier.weight(1f)) {
                Side(isWide)
                Box(Modifier.width(1.dp).fillMaxHeight().background(colors.line))
                Box(
                    // Колесо листает страницу и над её полями — справа и слева от списка
                    Modifier.weight(1f).fillMaxHeight().onPointerEvent(PointerEventType.Scroll) { event ->
                        event.changes.firstOrNull()?.takeIf { !it.isConsumed }?.let { Keys.wheel(it.scrollDelta.y) }
                    },
                ) {
                    // Список и поле ввода кончаются над сообщениями, а не под ними
                    CompositionLocalProvider(LocalBottomSpace provides 28.dp + (notes / density).dp) { Places() }
                    Keys.list?.let { VerticalScrollbar(rememberScrollbarAdapter(it), Modifier.align(Alignment.CenterEnd).fillMaxHeight().padding(vertical = 4.dp, horizontal = 3.dp), style = line()) }
                    Column(Modifier.align(Alignment.BottomCenter).padding(horizontal = 16.dp, vertical = 12.dp).widthIn(max = 560.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                        if (!Nav.isPlayerOpen) Toast()
                        Column(Modifier.onSizeChanged { notes = it.height }, Arrangement.spacedBy(8.dp)) { Offline(); Problem() }
                    }
                }
            }
            PlayerBar()
        }
        AnimatedVisibility(Nav.isPlayerOpen && Live.playing.song != null, enter = slideInVertically(tween(320)) { it }, exit = slideOutVertically(tween(280)) { it }) { PlayerScreen() }
        if (Nav.isPlayerOpen) Column(Modifier.align(Alignment.TopCenter).padding(top = 70.dp), horizontalAlignment = Alignment.CenterHorizontally) { Toast(); Box(Modifier.widthIn(max = 560.dp).padding(horizontal = 16.dp)) { Problem() } }
        SheetHost()
        Hint()
    }
}

@Composable
private fun line() = ScrollbarStyle(48.dp, 8.dp, CircleShape, 200, colors.off.copy(alpha = 0.45f), colors.off)

/** Подпись под указателем: что делает кнопка без слов */
@Composable
private fun Hint() {
    val (text, place) = Keys.hint ?: return
    val shape = RoundedCornerShape(8.dp)
    Box(
        Modifier.layout { measurable, limits ->
            val card = measurable.measure(limits.copy(minWidth = 0, minHeight = 0))
            layout(limits.maxWidth, limits.maxHeight) {
                val below = place.y.toInt() + 22.dp.roundToPx()
                val y = if (below + card.height > limits.maxHeight) place.y.toInt() - card.height - 10.dp.roundToPx() else below
                card.place((place.x.toInt() - card.width / 2).coerceIn(0, maxOf(0, limits.maxWidth - card.width)), y)
            }
        }.background(if (colors.isNight) Color(0xFF34343C) else Color(0xFF1E1E24), shape).padding(horizontal = 10.dp, vertical = 6.dp),
    ) { Label(text, Type.caption, Color.White, lines = 1) }
}

// MARK: Слева

/** В узком окне от разделов остаются значки */
@Composable
private fun Side(isWide: Boolean) = Column(Modifier.width(if (isWide) 236.dp else 72.dp).fillMaxHeight().background(colors.card).padding(horizontal = 12.dp)) {
    Row(Modifier.height(64.dp).padding(horizontal = 8.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
        Image(picture(if (colors.isNight) R.drawable.logo_night else R.drawable.logo), null, Modifier.size(30.dp))
        if (isWide) Label("CloudPlayer", Type.headline, lines = 1)
    }
    // Открыто избранное, скачанное, станции или плейлист отсюда же — выделены они, а не «Медиатека»
    val opened = Nav.pages.firstOrNull().takeIf { Nav.tab == Tab.Library && (it is Page.Mine || it == Page.Favorites || it == Page.Downloaded || it == Page.Stations) }
    for (tab in Tab.entries) SideRow(tab.title, tab.icon, Nav.tab == tab && opened == null, isWide) { Nav.select(tab) }
    Box(Modifier.padding(horizontal = 8.dp, vertical = 10.dp).fillMaxWidth().height(1.dp).background(colors.line))
    SideRow("Избранное", R.drawable.ic_heart_fill, opened == Page.Favorites, isWide, Live.favorites.size.takeIf { it > 0 }?.toString()) { Nav.jump(Page.Favorites) }
    val loading = Live.downloading.count { it.problem == null }
    SideRow("Скачанное", R.drawable.ic_downloaded, opened == Page.Downloaded, isWide, if (loading > 0) "↓ $loading" else Live.downloaded.size.takeIf { it > 0 }?.toString()) { Nav.jump(Page.Downloaded) }
    if (Live.stations.isNotEmpty() || opened == Page.Stations) SideRow("Мои станции", R.drawable.ic_live, opened == Page.Stations, isWide, Live.stations.size.takeIf { it > 0 }?.toString()) { Nav.jump(Page.Stations) }
    if (isWide) Row(Modifier.padding(start = 12.dp, top = 14.dp, bottom = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        Label("Плейлисты", Type.chip, colors.second, Modifier.weight(1f), 1)
        RoundButton(R.drawable.ic_add, "Новый плейлист", color = colors.second, size = 34.dp, iconSize = 20.dp) { newPlaylist(open = true) }
    }
    val list = rememberLazyListState()
    Box(Modifier.weight(1f)) {
        LazyColumn(Modifier.fillMaxSize(), list, PaddingValues(bottom = 12.dp, top = if (isWide) 0.dp else 10.dp)) { items(Live.playlists, key = { it.id }) { PlaylistRow(it, opened == Page.Mine(it.id), isWide) } }
        if (isWide) VerticalScrollbar(rememberScrollbarAdapter(list), Modifier.align(Alignment.CenterEnd).fillMaxHeight(), style = line().copy(thickness = 5.dp))
    }
}

@Composable
private fun SideRow(title: String, icon: Int, isSelected: Boolean, isWide: Boolean, note: String? = null, onClick: () -> Unit) {
    val shape = RoundedCornerShape(12.dp)
    Row(
        Modifier.padding(vertical = 1.dp).fillMaxWidth().height(42.dp).press(shape, 0.98f, onClick = onClick).background(if (isSelected) colors.fill else Color.Transparent)
            .hint(title.takeIf { !isWide }).semantics { role = Role.Tab; selected = isSelected; contentDescription = title }.padding(horizontal = if (isWide) 12.dp else 0.dp),
        if (isWide) Arrangement.Start else Arrangement.Center, Alignment.CenterVertically,
    ) {
        Icon(icon, if (isSelected) colors.accent else colors.second, 22.dp)
        if (!isWide) return@Row
        Label(title, Type.button, if (isSelected) colors.text else colors.second, Modifier.weight(1f).padding(start = 13.dp), 1)
        if (note != null) Label(note, Type.caption, colors.third, lines = 1)
    }
}

@Composable
private fun PlaylistRow(playlist: Playlist, isSelected: Boolean, isWide: Boolean) = Row(
    Modifier.fillMaxWidth().press(RoundedCornerShape(12.dp), 0.98f, onLong = { Nav.sheet = playlistMenu(playlist) }) { Nav.jump(Page.Mine(playlist.id)) }.background(if (isSelected) colors.fill else Color.Transparent)
        .hint(playlist.name.takeIf { !isWide }).padding(horizontal = if (isWide) 8.dp else 0.dp, vertical = 5.dp),
    if (isWide) Arrangement.Start else Arrangement.Center, Alignment.CenterVertically,
) {
    PlaylistCover(playlist.songs, playlist.id, playlist.name, Modifier.size(36.dp))
    if (!isWide) return@Row
    val isPlaying = Live.playing.context == "playlist:${playlist.id}"
    Column(Modifier.weight(1f).padding(start = 10.dp)) {
        Label(playlist.name, Type.chip, if (isPlaying) colors.accent else colors.text, lines = 1)
        Label(songsCount(playlist.songs.size), Type.caption, colors.third, lines = 1)
    }
}
