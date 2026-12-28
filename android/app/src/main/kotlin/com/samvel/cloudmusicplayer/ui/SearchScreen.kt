package com.samvel.cloudmusicplayer.ui

import android.content.ClipDescription
import android.content.ClipboardManager
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import com.samvel.cloudmusicplayer.R
import com.samvel.cloudmusicplayer.core.Catalog
import com.samvel.cloudmusicplayer.core.Core
import com.samvel.cloudmusicplayer.core.Item
import com.samvel.cloudmusicplayer.core.Names
import com.samvel.cloudmusicplayer.core.MusicLink
import com.samvel.cloudmusicplayer.core.PastedLink
import com.samvel.cloudmusicplayer.core.Song
import com.samvel.cloudmusicplayer.core.SoundFinder
import com.samvel.cloudmusicplayer.core.Video
import com.samvel.cloudmusicplayer.core.YouTube
import com.samvel.cloudmusicplayer.core.clock
import com.samvel.cloudmusicplayer.core.withDeadline
import com.samvel.cloudmusicplayer.player.Actions
import com.samvel.cloudmusicplayer.player.Downloads
import com.samvel.cloudmusicplayer.player.Playback
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Поиск: слова или ссылка из YouTube, Shazam и Apple Music. Результаты приходят по мере готовности и переживают уход на другую вкладку */
object Finder {
    enum class Kind(val title: String) { All("Всё"), Songs("Песни"), Artists("Исполнители"), Albums("Альбомы"), Playlists("Плейлисты"), Videos("Видео"), Channels("Каналы") }

    /** null — ещё ищем */
    data class Found(
        val songs: List<Song>? = null, val artists: List<Item>? = null, val albums: List<Item>? = null, val playlists: List<Item>? = null,
        val videos: List<Video>? = null, val more: String? = null, val channels: List<Item>? = null, val failed: Set<Kind> = emptySet(),
    )

    sealed interface Link {
        data object Loading : Link
        class Problem(val text: String, val canRetry: Boolean) : Link
        class OfSong(val song: Song, val playlist: String?) : Link
    }

    var text by mutableStateOf("")
        private set
    var kind by mutableStateOf(Kind.All)
        private set
    /** Для каких слов результаты */
    var query by mutableStateOf("")
        private set
    var found by mutableStateOf(Found())
        private set
    var link by mutableStateOf<Link?>(null)
        private set
    var recent by mutableStateOf(Core.prefs.get("recentSearches")?.lines()?.filter { it.isNotEmpty() }?.distinct().orEmpty())
        private set
    private var job: Job? = null

    fun type(value: String) {
        text = value
        job?.cancel()
        if (isLink(value)) { open(value); return }
        link = null
        if (value.isBlank()) { query = ""; found = Found(); return }
        job = Playback.scope.launch { delay(650); search(value.trim()) }
    }

    /** «Найти» на клавиатуре, недавний запрос — сразу */
    fun submit(value: String = text) {
        text = value
        val clean = value.trim()
        if (clean.isEmpty() || link != null) return
        recent = (listOf(clean) + recent.filterNot { it.equals(clean, ignoreCase = true) }).take(12)
        Core.prefs.put("recentSearches", recent.joinToString("\n"))
        if (clean == query && found.failed.isEmpty()) return
        job?.cancel()
        job = Playback.scope.launch { search(clean) }
    }

    fun forget(value: String? = null) { recent = if (value == null) emptyList() else recent - value; Core.prefs.put("recentSearches", recent.joinToString("\n")) }

    fun select(value: Kind) {
        kind = value
        if (query.isEmpty()) return
        if (value == Kind.Channels && found.channels == null) Playback.scope.launch { channels(query) }
    }

    private suspend fun search(value: String) = coroutineScope {
        query = value
        found = Found()
        launch { keep(value, Kind.Songs, Catalog.songs(value)) { copy(songs = it.distinctBy { song -> "${song.title} ${song.artist}".lowercase() }) } }
        launch { keep(value, Kind.Artists, Catalog.artists(value)) { copy(artists = it) } }
        launch { keep(value, Kind.Albums, Catalog.albums(value)) { copy(albums = it) } }
        launch { keep(value, Kind.Videos, YouTube.searchVideos(value)) { copy(videos = it.videos, more = it.next) } }
        launch { keep(value, Kind.Playlists, YouTube.searchPlaylists(value)) { copy(playlists = it) } }
        if (kind == Kind.Channels) launch { channels(value) }
        Unit
    }

    private suspend fun channels(value: String) = keep(value, Kind.Channels, YouTube.searchChannels(value)?.items) { copy(channels = it) }

    private fun <T> keep(value: String, kind: Kind, answer: T?, change: Found.(T) -> Found) {
        if (value != query) return
        found = if (answer != null) found.change(answer).copy(failed = found.failed - kind) else found.copy(failed = found.failed + kind)
    }

    fun more() {
        val next = found.more ?: return
        val value = query
        found = found.copy(more = null)
        Playback.scope.launch { YouTube.searchVideos(value, next)?.let { answer -> if (value == query) found = found.copy(videos = (found.videos.orEmpty() + answer.videos).distinctBy { it.id }, more = answer.next) } }
    }

    // MARK: Ссылка

    fun isLink(value: String): Boolean = PastedLink.mentionsYouTube(value) || MusicLink.isIn(value)

    /** По ссылке есть что открыть: песня, альбом, плейлист, исполнитель */
    fun opens(value: String): Boolean = PastedLink.find(value) != null || MusicLink.find(value).let { it != null && it !is MusicLink.Target.Words && it !is MusicLink.Target.Unknown }

    private var pasted = ""

    fun retryLink() = open(pasted)

    private fun open(value: String) {
        job?.cancel()
        pasted = value
        val video = PastedLink.find(value)
        val music = MusicLink.find(value)
        if (music is MusicLink.Target.Words) { link = null; submit(music.text); return }
        text = PastedLink.caption(value) ?: MusicLink.caption(value) ?: value
        query = ""
        found = Found()
        if (video == null && music == null) { link = Link.Problem(NOTHING, false); return }
        link = Link.Loading
        job = Playback.scope.launch {
            withDeadline(25_000) { if (video != null) follow(video) else follow(music!!); Unit } ?: run { link = Link.Problem(if (video != null) SILENCE else NO_CATALOG, true) }
        }
    }

    private suspend fun follow(target: MusicLink.Target) {
        when (target) {
            is MusicLink.Target.Song -> Catalog.song(target.id)?.let { song -> link = Link.OfSong(song, null); SoundFinder.prepare(listOf(song)) } ?: run { link = Link.Problem(NO_CATALOG, true) }
            is MusicLink.Target.Album -> show(Page.Album(Item(Item.Kind.Album, target.id, "Альбом", "По ссылке")))
            is MusicLink.Target.Artist -> Catalog.artist(target.id)?.let { show(Page.Artist(it)) } ?: run { link = Link.Problem(NO_CATALOG, true) }
            is MusicLink.Target.Unknown -> link = Link.Problem("Ссылку из ${target.app} открывает только само приложение. Напишите название песни словами", false)
            is MusicLink.Target.Words -> submit(target.text)
        }
    }

    private suspend fun follow(pasted: PastedLink) {
        when (pasted) {
            is PastedLink.Watch -> when (val video = YouTube.video(pasted.id)) {
                is YouTube.Linked.Found -> {
                    val song = video.video.song()
                    link = Link.OfSong(song, pasted.playlist)
                    SoundFinder.prepare(listOf(song))
                    // Обложка и альбом — из каталога, если такая песня там есть
                    withDeadline(10_000) { Catalog.caption(song) }?.let { link = Link.OfSong(it, pasted.playlist) }
                }
                YouTube.Linked.Live -> link = Link.Problem("Это прямой эфир. Включить можно будет его запись, когда она появится на YouTube", false)
                YouTube.Linked.Missing -> link = Link.Problem("Это видео недоступно: его удалили или закрыли", false)
                null -> link = Link.Problem(SILENCE, true)
            }
            is PastedLink.Playlist -> show(Page.YouTubeList(Item(Item.Kind.Playlist, pasted.id, "Плейлист", "По ссылке из YouTube")))
            is PastedLink.Channel -> show(Page.Channel(Item(Item.Kind.Channel, pasted.id, "Канал", "По ссылке из YouTube")))
            is PastedLink.Album -> link = Link.Problem("Эту ссылку открывает только браузер. В YouTube Music нажмите у альбома «Поделиться» и скопируйте ту ссылку", false)
            PastedLink.Personal -> link = Link.Problem("«Понравившиеся», «Смотреть позже» и историю YouTube показывает только вам. Скопируйте ссылку на само видео", false)
            is PastedLink.Page -> {
                val (target, isAnswered) = YouTube.resolve(pasted.url)
                if (target != null) follow(target) else link = Link.Problem(if (isAnswered) NOTHING else SILENCE, !isAnswered)
            }
        }
    }

    private fun show(page: Page) { link = null; text = ""; Nav.open(page) }

    private const val SILENCE = "YouTube не ответил. Проверьте интернет"
    private const val NO_CATALOG = "Каталог не ответил или такой песни в нём нет. Попробуйте ещё раз или напишите название словами"
    private const val NOTHING = "По этой ссылке открывать нечего. Подойдут видео, Shorts, плейлисты и каналы"
}

@Composable
fun SearchScreen() {
    val list = rememberLazyListState()
    val focus = remember { FocusRequester() }
    val keyboard = LocalFocusManager.current
    LaunchedEffect(Nav.tops) { if (Nav.tops > 0) { list.animateScrollToItem(0); focus.requestFocus() } }
    LaunchedEffect(Nav.searchFor) {
        val asked = Nav.searchFor ?: return@LaunchedEffect
        Nav.searchFor = null
        if (asked.isEmpty()) focus.requestFocus() else if (Finder.isLink(asked)) Finder.type(asked) else Finder.submit(asked)
    }
    LaunchedEffect(list.isScrollInProgress) { if (list.isScrollInProgress) keyboard.clearFocus() }
    LaunchedEffect(Finder.kind, Finder.query) { list.scrollToItem(0) }
    Column {
        Column(Modifier.statusBarsPadding().padding(start = EDGE, end = EDGE, top = 10.dp, bottom = 8.dp)) {
            Field(Finder.text, Finder::type, "Песня, исполнитель или ссылка YouTube", Modifier.focusRequester(focus), R.drawable.ic_search, ImeAction.Search, capitals = KeyboardCapitalization.None) { Finder.submit(); keyboard.clearFocus() }
        }
        if (Finder.query.isNotEmpty()) Chips(Finder.Kind.entries, Finder.kind, { it.title }, Modifier.padding(bottom = 6.dp), onClick = Finder::select)
        LazyColumn(state = list, contentPadding = PaddingValues(bottom = LocalBottomSpace.current)) {
            top()
            val link = Finder.link
            when {
                link != null -> item(key = "link") { LinkCard(link) }
                Finder.query.isEmpty() -> start()
                else -> results(Finder.found, Finder.kind, Finder.query)
            }
        }
    }
}

// MARK: Пока ничего не ищут

private fun LazyListScope.start() {
    item(key = "paste") { PasteButton() }
    if (Finder.recent.isNotEmpty()) {
        item(key = "recent") { Section("Недавние запросы", action = "Стереть") { Finder.forget() } }
        items(Finder.recent, key = { "recent $it" }) { text ->
            MenuRow(text, R.drawable.ic_history, color = colors.text, trailing = { RoundButton(R.drawable.ic_close, "Убрать", color = colors.third, size = 36.dp, iconSize = 16.dp) { Finder.forget(text) } }) { Finder.submit(text) }
        }
    }
    if (Charts.songs.isNotEmpty()) {
        item(key = "chart") { LaunchedEffect(Unit) { Charts.load() }; Section("Топ недели", action = "Все") { Nav.open(Page.Chart) } }
        songs(Charts.songs.take(20), "chart", "Топ недели", isNumbered = true)
    } else item(key = "chart load") { LaunchedEffect(Unit) { Charts.load() } }
}

/** В буфере обмена лежит ссылка — открыть её одной кнопкой. Сам текст читаем только по нажатию */
@Composable
private fun PasteButton() {
    val context = LocalContext.current
    val clipboard = remember { context.getSystemService(ClipboardManager::class.java) }
    Row(Modifier.padding(horizontal = EDGE, vertical = 8.dp).fillMaxWidth().press(RoundedCornerShape(20.dp), 0.98f) {
        val text = clipboard.primaryClip?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.coerceToText(context)?.toString() ?: ""
        if (Finder.isLink(text)) Finder.type(text)
        else com.samvel.cloudmusicplayer.phone.Messages.show(if (clipboard.primaryClipDescription?.hasMimeType(ClipDescription.MIMETYPE_TEXT_PLAIN) == true) "В буфере нет ссылки" else "Сначала скопируйте ссылку в YouTube или Shazam", R.drawable.ic_link)
    }.then(Modifier.padding(vertical = 8.dp)), verticalAlignment = Alignment.CenterVertically) {
        Icon(R.drawable.ic_link, colors.accent, 22.dp, Modifier.padding(start = 4.dp))
        Spacer(Modifier.width(14.dp))
        Column(Modifier.weight(1f)) {
            Label("Вставить ссылку из YouTube или Shazam", Type.row)
            Label("Или нажмите там «Поделиться» и выберите CloudPlayer", Type.sub, colors.second)
        }
    }
}

@Composable
private fun LinkCard(link: Finder.Link) = when (link) {
    Finder.Link.Loading -> Waiting(text = "Открываю ссылку…")
    is Finder.Link.Problem -> Empty(R.drawable.ic_link, "Не открылось", link.text, if (link.canRetry) "Повторить" else null) { Finder.retryLink() }
    is Finder.Link.OfSong -> {
        val song = link.song
        val isFavorite = remember(song, Live.favorites) { com.samvel.cloudmusicplayer.core.Library.isFavorite(song) }
        val isMine = Live.playing.song?.id == song.id
        Card(Modifier.padding(top = 12.dp)) {
            Cover(song, Modifier.fillMaxWidth().aspectRatio(1.5f), RoundedCornerShape(18.dp), 1000)
            Spacer(Modifier.height(14.dp))
            Label(song.title, Type.title)
            Label(song.artist + if (song.seconds > 0) " · " + clock(song.seconds) else "", Type.body, colors.second)
            Spacer(Modifier.height(14.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                Capsule(if (isMine && Live.playing.isPlaying) "Пауза" else "Слушать", if (isMine && Live.playing.isPlaying) R.drawable.ic_pause else R.drawable.ic_play, true, Modifier.weight(1f)) { if (isMine) Playback.toggle() else Playback.play(listOf(song), title = "По ссылке") }
                RoundButton(if (isFavorite) R.drawable.ic_heart_fill else R.drawable.ic_heart, "В избранное", color = if (isFavorite) colors.accent else colors.text, fill = colors.fill, size = 48.dp) { Actions.toggleFavorite(song) }
                RoundButton(R.drawable.ic_download, "Скачать", fill = colors.fill, size = 48.dp) { Downloads.add(listOf(song)) }
                RoundButton(R.drawable.ic_more, "Ещё", fill = colors.fill, size = 48.dp) { Nav.sheet = Sheet.OfSong(song) }
            }
            if (link.playlist != null) {
                Spacer(Modifier.height(8.dp))
                Capsule("Весь плейлист", R.drawable.ic_list, modifier = Modifier.fillMaxWidth()) { Nav.open(Page.YouTubeList(Item(Item.Kind.Playlist, link.playlist, "Плейлист", "По ссылке из YouTube"))) }
            }
        }
    }
}

// MARK: Результаты

private fun LazyListScope.results(found: Finder.Found, kind: Finder.Kind, query: String) {
    val context = "search:$query"
    val title = "Поиск: $query"
    fun videos(list: List<Video>) = list.map { it.song() }
    fun state(kind: Finder.Kind, answer: List<*>?) {
        if (answer != null && answer.isEmpty()) item(key = "empty") { Empty(R.drawable.ic_search, "Ничего не нашлось", "Попробуйте другие слова или вставьте ссылку из YouTube") }
        else if (answer == null && kind in found.failed) item(key = "failed") { Empty(R.drawable.ic_offline, "Каталог не ответил", "Проверьте интернет и попробуйте ещё раз", "Повторить") { Finder.submit(query) } }
        else if (answer == null) item(key = "wait") { Waiting() }
    }
    when (kind) {
        Finder.Kind.Songs -> { state(kind, found.songs); songs(found.songs.orEmpty(), context, title) }
        Finder.Kind.Artists -> { state(kind, found.artists); rows(found.artists.orEmpty()) }
        Finder.Kind.Albums -> { state(kind, found.albums); rows(found.albums.orEmpty()) }
        Finder.Kind.Playlists -> { state(kind, found.playlists); rows(found.playlists.orEmpty()) }
        Finder.Kind.Channels -> { state(kind, found.channels); rows(found.channels.orEmpty()) }
        Finder.Kind.Videos -> {
            state(kind, found.videos)
            songs(videos(found.videos.orEmpty()), "$context video", title)
            if (found.more != null) item(key = "more") { LaunchedEffect(found.more) { Finder.more() }; Waiting() }
        }
        Finder.Kind.All -> {
            val answers = listOf(found.songs, found.artists, found.albums, found.videos, found.playlists)
            if (answers.all { it == null } && found.failed.size >= 5) { state(Finder.Kind.Songs, null); return }
            if (answers.all { it != null && it.isEmpty() }) { state(kind, emptyList<Song>()); return }
            // Искали самого исполнителя — он первым
            val artist = found.artists?.firstOrNull()?.takeIf { Names.artistKey(it.title) == Names.artistKey(query) }
            if (artist != null) item(key = "best") { ItemRow(artist, isLarge = true) }
            val songs = found.songs.orEmpty()
            if (songs.isNotEmpty()) {
                item(key = "songs") { Section("Песни", action = if (songs.size > 6) "Все" else null) { Finder.select(Finder.Kind.Songs) } }
                songs(songs.take(6), context, title)
            } else if (found.songs == null && Finder.Kind.Songs !in found.failed) item(key = "wait") { Waiting() }
            shelf("artists", "Исполнители", found.artists.orEmpty().filter { it != artist }, 104.dp, Finder.Kind.Artists)
            shelf("albums", "Альбомы", found.albums.orEmpty(), 146.dp, Finder.Kind.Albums)
            val videos = videos(found.videos.orEmpty())
            if (videos.isNotEmpty()) {
                item(key = "videos") { Section("Ещё на YouTube", action = "Все") { Finder.select(Finder.Kind.Videos) } }
                songs(videos.take(8), "$context video", title)
            }
            shelf("playlists", "Плейлисты YouTube", found.playlists.orEmpty(), 146.dp, Finder.Kind.Playlists)
        }
    }
}

private fun LazyListScope.shelf(key: String, title: String, items: List<Item>, width: androidx.compose.ui.unit.Dp, kind: Finder.Kind) {
    if (items.isEmpty()) return
    item(key = key) { Section(title, action = if (items.size > 4) "Все" else null) { Finder.select(kind) }; ItemShelf(items.take(15), width) { Nav.open(it) } }
}

fun LazyListScope.rows(items: List<Item>) = items(items.distinctBy { it.listKey }, key = { it.listKey }) { ItemRow(it) }

@Composable
fun ItemRow(item: Item, isLarge: Boolean = false, trailing: @Composable () -> Unit = { Icon(R.drawable.ic_right, colors.third, 20.dp) }) = Row(
    Modifier.fillMaxWidth().padding(horizontal = EDGE - 8.dp).press(RoundedCornerShape(20.dp), 0.98f) { Nav.open(item) }.padding(8.dp), verticalAlignment = Alignment.CenterVertically,
) {
    Box(Modifier.size(if (isLarge) 76.dp else 60.dp)) { Cover(item, Modifier.fillMaxWidth().aspectRatio(1f), 200) }
    Spacer(Modifier.width(14.dp))
    Column(Modifier.weight(1f), Arrangement.spacedBy(2.dp)) {
        Label(item.title, if (isLarge) Type.title else Type.row, lines = 2)
        val about = item.subtitle.ifEmpty { if (item.kind == Item.Kind.Artist) "Исполнитель" else item.artist }
        if (about.isNotEmpty()) Label(about, Type.sub, colors.second, lines = 1)
    }
    trailing()
}
