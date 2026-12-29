package com.samvel.cloudmusicplayer.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.samvel.cloudmusicplayer.R
import com.samvel.cloudmusicplayer.core.Account
import com.samvel.cloudmusicplayer.core.Apple
import com.samvel.cloudmusicplayer.core.Catalog
import com.samvel.cloudmusicplayer.core.Core
import com.samvel.cloudmusicplayer.core.Item
import com.samvel.cloudmusicplayer.core.Library
import com.samvel.cloudmusicplayer.core.LiveRadio
import com.samvel.cloudmusicplayer.core.Names
import com.samvel.cloudmusicplayer.core.Playlist
import com.samvel.cloudmusicplayer.core.RUSSIAN
import com.samvel.cloudmusicplayer.core.Similar
import com.samvel.cloudmusicplayer.core.Song
import com.samvel.cloudmusicplayer.core.Video
import com.samvel.cloudmusicplayer.core.YouTube
import com.samvel.cloudmusicplayer.core.songsCount
import com.samvel.cloudmusicplayer.phone.Messages
import com.samvel.cloudmusicplayer.phone.Words
import com.samvel.cloudmusicplayer.player.Actions
import com.samvel.cloudmusicplayer.player.Playback
import java.text.Collator
import java.text.DateFormat
import java.util.Date
import java.util.Locale
import kotlinx.coroutines.launch

@Composable
fun PageView(page: Page) = when (page) {
    is Page.Album -> AlbumPage(page.item)
    is Page.Artist -> ArtistPage(page.item)
    is Page.Mine -> MyPlaylistPage(page.id)
    is Page.YouTubeList -> YouTubeListPage(page.item)
    is Page.Channel -> ChannelPage(page.item)
    is Page.Similar -> SimilarPage(page.song)
    Page.Favorites -> Frame("Избранное") { favorites(Live.favorites) }
    Page.Downloaded -> Frame("Скачанное") { downloaded(Live.downloaded.map { it.song }) }
    Page.History -> HistoryPage()
    Page.Chart -> ChartPage()
    Page.Disliked -> DislikedPage()
    Page.AirLog -> AirLogPage()
    Page.Stations -> StationsPage()
    Page.Memory -> MemoryPage()
    Page.Equalizer -> EqualizerPage()
    Page.Region -> RegionPage()
    Page.Journal -> JournalPage()
    Page.SoundCheck -> SoundCheckPage()
    Page.Licenses -> LicensesPage()
    Page.Shortcuts -> ShortcutsPage()
    Page.Account -> AccountPage()
    Page.Connect -> ConnectPage()
    is Page.Elsewhere -> ElsewherePage(page.id)
    is Page.Shared -> SharedPage(page.item)
}

// MARK: Общее

/** Ответ каталога для страницы. Уже полученный остаётся: вернулись назад — страница на месте */
class Answer<T : Any>(val value: T?, val isLoading: Boolean, val retry: () -> Unit)

private val answers = object : LinkedHashMap<Any, Any>(16, 0.75f, true) {
    override fun removeEldestEntry(eldest: MutableMap.MutableEntry<Any, Any>?) = size > 40
}

@Composable
fun <T : Any> answer(key: Any, load: suspend () -> T?): Answer<T> {
    var attempt by remember(key) { mutableIntStateOf(0) }
    @Suppress("UNCHECKED_CAST") var value by remember(key) { mutableStateOf(answers[key] as T?) }
    var isLoading by remember(key) { mutableStateOf(value == null) }
    LaunchedEffect(key, attempt) {
        if (value != null) return@LaunchedEffect
        isLoading = true
        value = load()?.also { answers[key] = it }
        isLoading = false
    }
    return Answer(value, isLoading) { attempt += 1 }
}

/** Ждём, не загрузилось или пусто */
fun LazyListScope.status(answer: Answer<*>, isEmpty: Boolean = false, empty: String = "Здесь пока пусто") {
    if (answer.value == null && answer.isLoading) item(key = "wait") { Waiting() }
    else if (answer.value == null) item(key = "failed") { Empty(R.drawable.ic_offline, "Не загрузилось", "Проверьте интернет и попробуйте ещё раз", "Повторить", onClick = answer.retry) }
    else if (isEmpty) item(key = "empty") { Empty(R.drawable.ic_note, empty) }
}

/** Страница со стрелкой «назад». С большой шапкой название появляется сверху, когда шапка уехала */
@Composable
fun Frame(title: String, hasHero: Boolean = false, list: LazyListState = rememberLazyListState(), buttons: @Composable RowScope.() -> Unit = {}, content: LazyListScope.() -> Unit) {
    val isTitleShown by remember(hasHero) { derivedStateOf { !hasHero || list.firstVisibleItemIndex > 0 } }
    Column(Modifier.fillMaxSize().background(colors.background)) {
        TopBar(if (isTitleShown) title else "", onBack = Nav::back, buttons = buttons)
        MainList(list)
        LazyColumn(Modifier.fillMaxSize(), list, PaddingValues(bottom = LocalBottomSpace.current)) { if (!hasHero) top(); content() }
    }
}

@Composable
private fun Hero(title: String, subtitle: String, note: String = "", isRound: Boolean = false, onSubtitle: (() -> Unit)? = null, cover: @Composable (Modifier) -> Unit) = Column(
    Modifier.fillMaxWidth().padding(horizontal = EDGE).padding(bottom = 14.dp), horizontalAlignment = Alignment.CenterHorizontally,
) {
    Box(Modifier.size(if (isRound) 168.dp else 208.dp).lifted(22.dp, if (isRound) CircleShape else RoundedCornerShape(14.dp), colors.shadow)) { cover(Modifier.fillMaxSize()) }
    Spacer(Modifier.height(18.dp))
    Label(title, Type.hero, align = TextAlign.Center)
    if (subtitle.isNotEmpty()) Label(subtitle, Type.row, if (onSubtitle != null) colors.accent else colors.second, Modifier.padding(top = 3.dp).press(CircleShape, isEnabled = onSubtitle != null) { onSubtitle?.invoke() }.padding(horizontal = 8.dp, vertical = 2.dp), align = TextAlign.Center)
    if (note.isNotEmpty()) Label(note, Type.sub, colors.second, Modifier.padding(top = 3.dp), align = TextAlign.Center)
}

private fun listMenu(title: String, songs: List<Song>, vararg more: Sheet.Row) = Sheet.Menu(
    title, listOf(
        Sheet.Row("Играть следующими", R.drawable.ic_play_next) { Playback.playNext(songs) },
        Sheet.Row("В очередь", R.drawable.ic_queue) { Playback.addToQueue(songs) },
        Sheet.Row("Добавить в плейлист", R.drawable.ic_playlist_add) { Nav.sheet = Sheet.AddTo(songs) },
    ) + more,
)

// MARK: Альбом и исполнитель

@Composable
private fun AlbumPage(item: Item) {
    val answer = answer("album ${item.id}") { Catalog.album(item.id) }
    val page = answer.value
    val shown = page?.item?.let { it.copy(cover = it.cover ?: item.cover, artist = it.artist.ifEmpty { item.artist }) } ?: item
    val songs = page?.songs.orEmpty()
    val context = "album:${item.id}"
    val isSaved = Live.albums.any { it.id == item.id }
    Frame(shown.title, true, buttons = {
        RoundButton(if (isSaved) R.drawable.ic_check_circle else R.drawable.ic_add, if (isSaved) "Убрать из медиатеки" else "В медиатеку", color = if (isSaved) colors.accent else colors.text) { saveAlbum(shown) }
        if (songs.isNotEmpty()) RoundButton(R.drawable.ic_more, "Ещё") { Nav.sheet = listMenu(shown.title, songs) }
    }) {
        item(key = "hero") {
            Hero(shown.title, Names.primary(shown.artist), page?.note ?: "", onSubtitle = { Nav.open(Page.Artist(Item(Item.Kind.Artist, shown.artistId ?: "", Names.primary(shown.artist)))) }.takeIf { shown.artist.isNotEmpty() }) { Cover(shown.cover, shown.id, shown.title, it, pixels = 600) }
        }
        status(answer, songs.isEmpty(), "В этом альбоме нет песен, которые можно включить")
        if (songs.isEmpty()) return@Frame
        item(key = "buttons") { PlayButtons(songs, context, shown.title) }
        item(key = "download") { DownloadBar(songs, Modifier.padding(vertical = 10.dp)) }
        songs(songs, context, shown.title, isNumbered = true)
    }
}

/** Альбом или плейлист, который сохранили на iPhone, а в каталогах для Android его нет: песни прислал сервер */
@Composable
private fun SharedPage(item: Item) {
    val songs = remember(Live.account) { Account.songs(item).orEmpty() }
    val context = "shared:${item.id}"
    val isSaved = Live.albums.any { it.id == item.id }
    Frame(item.title, true, buttons = {
        RoundButton(if (isSaved) R.drawable.ic_check_circle else R.drawable.ic_add, if (isSaved) "Убрать из медиатеки" else "В медиатеку", color = if (isSaved) colors.accent else colors.text) { saveAlbum(item) }
        if (songs.isNotEmpty()) RoundButton(R.drawable.ic_more, "Ещё") { Nav.sheet = listMenu(item.title, songs) }
    }) {
        item(key = "hero") { Hero(item.title, Names.primary(item.artist), if (songs.isEmpty()) "" else songsCount(songs.size)) { Cover(item.cover ?: songs.firstOrNull()?.cover, item.id, item.title, it, pixels = 600) } }
        if (songs.isEmpty()) { item { Empty(R.drawable.ic_album, "Песен пока нет", "Они придут со следующей синхронизацией") }; return@Frame }
        item(key = "buttons") { PlayButtons(songs, context, item.title) }
        item(key = "download") { DownloadBar(songs, Modifier.padding(vertical = 10.dp)) }
        songs(songs, context, item.title)
    }
}

private fun saveAlbum(item: Item) {
    val isSaved = Library.toggleAlbum(item)
    Messages.show(if (isSaved) "«${item.title}» — в медиатеке" else "«${item.title}» убран из медиатеки", if (isSaved) R.drawable.ic_check_circle else R.drawable.ic_album)
}

@Composable
private fun ArtistPage(item: Item) {
    val answer = answer("artist ${item.id} ${item.title}") { Catalog.artist(item) }
    val page = answer.value
    val shown = page?.item ?: item
    val songs = page?.songs.orEmpty()
    val context = "artist:${Names.artistKey(item.title)}"
    var isWhole by rememberSaveable { mutableStateOf(false) }
    val isFollowed = Live.follows.any { Names.artistKey(it.title) == Names.artistKey(item.title) }
    val own = remember(Live.favorites) { Live.favorites.filter { Names.artistKey(it.artist) == Names.artistKey(item.title) } }
    Frame(shown.title, true, buttons = { if (songs.isNotEmpty()) RoundButton(R.drawable.ic_more, "Ещё") { Nav.sheet = listMenu(shown.title, songs) } }) {
        item(key = "hero") {
            Hero(shown.title, shown.subtitle, isRound = true) { Cover(shown.copy(kind = Item.Kind.Artist), it, 600) }
            Row(Modifier.fillMaxWidth().padding(bottom = 12.dp), Arrangement.Center) {
                Capsule(if (isFollowed) "Вы подписаны" else "Подписаться", if (isFollowed) R.drawable.ic_followed else R.drawable.ic_follow) { Actions.follow(shown) }
            }
        }
        status(answer, songs.isEmpty() && page?.albums.isNullOrEmpty(), "В каталогах нет песен этого исполнителя")
        if (songs.isNotEmpty()) {
            item(key = "buttons") { PlayButtons(songs, context, shown.title) }
            item(key = "songs") { Section("Популярное", action = if (songs.size > 5) (if (isWhole) "Свернуть" else "Все") else null) { isWhole = !isWhole } }
            songs(if (isWhole) songs else songs.take(5), context, shown.title, isNumbered = true)
        }
        if (page != null && page.albums.isNotEmpty()) item(key = "albums") { Section("Альбомы"); ItemShelf(page.albums) { Nav.open(it) } }
        if (own.isNotEmpty()) { item(key = "own") { Section("В избранном") }; songs(own, "$context own", shown.title) }
        if (page != null && page.similar.isNotEmpty()) item(key = "similar") { Section("Похожие исполнители"); ItemShelf(page.similar, 104.dp) { Nav.open(it) } }
    }
}

// MARK: YouTube

/** Список, который догружается, пока его листают */
private class Portions<T>(private val key: (T) -> Any) {
    var items by mutableStateOf<List<T>>(emptyList())
    var next by mutableStateOf<String?>(null)
    fun add(more: List<T>, following: String?) {
        val known = items.map(key).toSet()
        val fresh = more.filter { key(it) !in known }.distinctBy(key)
        items = items + fresh
        next = following.takeIf { fresh.isNotEmpty() }
    }
}

private fun LazyListScope.more(portions: Portions<*>, load: suspend (String) -> Unit) {
    val next = portions.next ?: return
    item(key = "more") { LaunchedEffect(next) { load(next) }; Waiting() }
}

@Composable
private fun YouTubeListPage(item: Item) {
    val answer = answer("list ${item.id}") {
        YouTube.playlist(item.id).takeIf { it.isClosed || it.item != null }?.let { found -> found to Portions(Video::id).apply { add(found.videos, found.next) } }
    }
    val found = answer.value?.first
    val portions = answer.value?.second
    val shown = found?.item?.let { it.copy(title = if (item.title == "Плейлист") it.title else item.title) } ?: item
    val songs = remember(portions?.items) { portions?.items.orEmpty().map { it.song() } }
    val context = "youtube:${item.id}"
    val isSaved = Live.albums.any { it.id == item.id }
    Frame(shown.title, true, buttons = {
        if (songs.isNotEmpty()) {
            RoundButton(if (isSaved) R.drawable.ic_check_circle else R.drawable.ic_add, if (isSaved) "Убрать из медиатеки" else "В медиатеку", color = if (isSaved) colors.accent else colors.text) { saveAlbum(shown) }
            RoundButton(R.drawable.ic_more, "Ещё") { Nav.sheet = listMenu(shown.title, songs, Sheet.Row("Сохранить своим плейлистом", R.drawable.ic_library) { Library.createPlaylist(shown.title, songs).let { Messages.show("Плейлист «${it.name}» — в медиатеке", R.drawable.ic_playlist_add) } }) }
        }
    }) {
        item(key = "hero") { Hero(shown.title, shown.subtitle, if (songs.isEmpty()) "" else songsCount(songs.size) + if (portions?.next != null) ", листайте дальше" else "") { Cover(shown.cover ?: songs.firstOrNull()?.cover, shown.id, shown.title, it, pixels = 600) } }
        status(answer, songs.isEmpty(), if (found?.isClosed == true) "Плейлист удалён или открыт только владельцу" else "В этом плейлисте нет песен")
        if (songs.isEmpty()) return@Frame
        item(key = "buttons") { PlayButtons(songs, context, shown.title) }
        item(key = "download") { DownloadBar(songs, Modifier.padding(vertical = 10.dp)) }
        songs(songs, context, shown.title)
        if (portions != null) more(portions) { next -> YouTube.playlist(item.id, next).let { portions.add(it.videos, it.next) } }
    }
}

private enum class ChannelTab(val title: String) { Videos("Видео"), Releases("Альбомы"), Playlists("Плейлисты") }

@Composable
private fun ChannelPage(item: Item) {
    var tab by rememberSaveable { mutableStateOf(ChannelTab.Videos) }
    val main = answer("channel ${item.id}") { YouTube.channelVideos(item.id)?.let { page -> page.info to Portions(Video::id).apply { add(page.videos, page.next) } } }
    val lists = answer("channel ${item.id} $tab") {
        when (tab) { ChannelTab.Videos -> null; ChannelTab.Releases -> YouTube.channelReleases(item.id); ChannelTab.Playlists -> YouTube.channelPlaylists(item.id) }
            ?.let { found -> Portions(Item::id).apply { add(found.items, found.next) } }
    }
    val info = main.value?.first
    val title = info?.title?.ifEmpty { null } ?: item.title
    val videos = main.value?.second
    val songs = remember(videos?.items) { videos?.items.orEmpty().map { it.song() } }
    val shown = Item(Item.Kind.Channel, item.id, title, info?.subscribers ?: item.subtitle, info?.avatar ?: item.cover)
    Frame(title, true) {
        item(key = "hero") { Hero(title, shown.subtitle, isRound = true) { Cover(shown, it, 600) } }
        item(key = "tabs") { Chips(ChannelTab.entries, tab, { it.title }, Modifier.padding(bottom = 10.dp)) { tab = it } }
        if (tab == ChannelTab.Videos) {
            status(main, songs.isEmpty(), "На канале нет видео")
            if (songs.isNotEmpty()) item(key = "buttons") { PlayButtons(songs, "channel:${item.id}", title, Modifier.padding(bottom = 8.dp)) }
            songs(songs, "channel:${item.id}", title)
            if (videos != null) more(videos) { next -> YouTube.channelVideos(item.id, title, next)?.let { videos.add(it.videos, it.next) } ?: run { videos.next = null } }
        } else {
            val found = lists.value
            status(lists, found?.items?.isEmpty() == true, if (tab == ChannelTab.Releases) "Альбомов на канале нет" else "Плейлистов на канале нет")
            rows(found?.items.orEmpty())
            if (found != null) more(found) { next ->
                val more = if (tab == ChannelTab.Releases) YouTube.channelReleases(item.id, next) else YouTube.channelPlaylists(item.id, next)
                if (more != null) found.add(more.items, more.next) else found.next = null
            }
        }
    }
}

// MARK: Свой плейлист

@Composable
private fun MyPlaylistPage(id: String) {
    val playlist = Live.playlists.firstOrNull { it.id == id }
    if (playlist == null) { Frame("Плейлист") { item { Empty(R.drawable.ic_playlist_add, "Плейлист удалён") } }; return }
    var isEditing by rememberSaveable { mutableStateOf(false) }
    val songs = playlist.songs
    val list = rememberLazyListState()
    val carrier = rememberCarrier(list) { from, to ->
        val now = Library.playlists.value.firstOrNull { it.id == id }?.songs.orEmpty()
        val start = now.indexOfFirst { "edit ${it.id}" == from }
        val end = now.indexOfFirst { "edit ${it.id}" == to }
        (start >= 0 && end >= 0).also { if (it) Library.moveInPlaylist(id, start, end) }
    }
    val context = "playlist:$id"
    Frame(playlist.name, true, list, {
        if (isEditing) Capsule("Готово", isMain = true) { isEditing = false }
        else RoundButton(R.drawable.ic_more, "Ещё") { Nav.sheet = playlistMenu(playlist) { isEditing = true } }
    }) {
        item(key = "hero") { Hero(playlist.name, if (songs.isEmpty()) "" else songsCount(songs.size)) { PlaylistCover(songs, id, playlist.name, it) } }
        if (songs.isEmpty()) { item(key = "empty") { Empty(R.drawable.ic_playlist_add, "Здесь пока пусто", "${Words.HOLD} песню в любом списке и нажмите «Добавить в плейлист»", "Найти музыку") { Nav.search("") } }; return@Frame }
        if (isEditing) {
            items(songs.distinctBy { it.id }, key = { "edit ${it.id}" }) { song ->
                val key = "edit ${song.id}"
                Box((if (carrier.key == key) Modifier else Modifier.animateItem()).then(carrier.row(key)).background(colors.background)) {
                    SongRow(song, trailing = {
                        RoundButton(R.drawable.ic_close, "Убрать из плейлиста", color = colors.danger, size = 40.dp, iconSize = 18.dp) { Library.removeFromPlaylist(id, song) }
                        Icon(R.drawable.ic_drag, colors.second, 24.dp, Modifier.padding(horizontal = 8.dp).then(carrier.handle(key)), Words.CARRY)
                    }) {}
                }
            }
            return@Frame
        }
        item(key = "buttons") { PlayButtons(songs, context, playlist.name) }
        item(key = "download") { DownloadBar(songs, Modifier.padding(vertical = 10.dp)) }
        songs(songs, context, playlist.name, playlist = id)
    }
}

/** `edit` — начать перестановку: только с открытой страницы плейлиста */
fun playlistMenu(playlist: Playlist, edit: (() -> Unit)? = null) = listMenu(
    playlist.name, playlist.songs,
    *listOfNotNull(edit?.let { Sheet.Row("Изменить порядок", R.drawable.ic_drag, onClick = it) }).toTypedArray(),
    Sheet.Row("Переименовать", R.drawable.ic_edit) { Nav.sheet = Sheet.Name("Название плейлиста", playlist.name, "Сохранить") { Library.renamePlaylist(playlist.id, it) } },
    Sheet.Row("Удалить плейлист", R.drawable.ic_trash, true) {
        Nav.sheet = Sheet.Ask("Удалить «${playlist.name}»?", "Песни останутся в избранном и в других плейлистах, скачанные файлы — ${Words.HERE}.", "Удалить") {
            if (Nav.pages.lastOrNull() == Page.Mine(playlist.id)) Nav.back()
            Library.deletePlaylist(playlist.id)
            Messages.show("Плейлист удалён", R.drawable.ic_trash, "Вернуть") { Library.playlists.update { listOf(playlist) + it } }
        }
    },
)

// MARK: Похожие, история, чарт

@Composable
private fun SimilarPage(song: Song) {
    val answer = answer("similar ${song.id}") { Similar.find(song).ifEmpty { null } }
    val songs = answer.value.orEmpty()
    Frame("Похожее на «${song.title}»") {
        status(answer)
        if (songs.isEmpty()) return@Frame
        item(key = "buttons") { PlayButtons(songs, "similar:${song.id}", "Похожее на «${song.title}»", Modifier.padding(vertical = 8.dp)) }
        songs(songs, "similar:${song.id}", "Похожее на «${song.title}»")
    }
}

@Composable
private fun HistoryPage() {
    val songs = remember(Live.history) { Live.history.map { it.song } }
    Frame("История", buttons = {
        if (songs.isNotEmpty()) RoundButton(R.drawable.ic_trash, "Очистить историю", color = colors.second) { askToClearHistory() }
    }) {
        if (songs.isEmpty()) item { Empty(R.drawable.ic_history, "История пуста", "Здесь будут песни, которые вы слушали") }
        songs(songs, "recent", "Недавно")
    }
}

fun askToClearHistory() {
    val where = if (Account.isIn) " на всех ваших устройствах" else ""
    Nav.sheet = Sheet.Ask("Очистить историю прослушиваний?", "Разделы «Недавно» и «Часто слушаете» начнутся заново$where.", "Очистить") { Library.history.update { emptyList() } }
}

@Composable
private fun ChartPage() {
    LaunchedEffect(Unit) { Charts.load() }
    val songs = Charts.songs
    Frame("Топ недели", buttons = { Capsule(countryName(Apple.country), R.drawable.ic_globe) { Nav.open(Page.Region) } }) {
        if (songs.isEmpty()) { item { Waiting() }; return@Frame }
        item(key = "buttons") { PlayButtons(songs, "chart", "Топ недели", Modifier.padding(vertical = 8.dp)) }
        songs(songs, "chart", "Топ недели", isNumbered = true)
    }
}

@Composable
private fun DislikedPage() = Frame("Не нравится") {
    if (Live.dislikes.isEmpty()) item { Empty(R.drawable.ic_thumb_down, "Здесь пусто", "Песни с 👎 сами больше не включаются. Передумали — снимите отметку здесь.") }
    items(Live.dislikes.distinctBy { it.song.id }, key = { it.song.id }) { mark ->
        SongRow(mark.song, trailing = { RoundButton(R.drawable.ic_refresh, "Снять отметку", color = colors.accent) { Actions.dislike(mark.song) } }) { Playback.play(listOf(mark.song)) }
    }
}

/** Любимые радиостанции (★) в своём порядке */
@Composable
private fun StationsPage() {
    val stations = Live.stations
    Frame("Мои станции", buttons = { RoundButton(R.drawable.ic_history, "Что играло") { Nav.open(Page.AirLog) } }) {
        if (stations.isEmpty()) item { Empty(R.drawable.ic_live, "Пока ничего", "Станции — на главной, в разделе «Радио → Эфир». Любимые отметьте ★ в меню станции") }
        items(stations, key = { it.id }) { StationCard(it, stations, Modifier.padding(horizontal = EDGE, vertical = 4.dp).fillMaxWidth()) }
    }
}

/** Песни, которые называли радиостанции */
@Composable
private fun AirLogPage() {
    val played by produceState(LiveRadio.played.value) { LiveRadio.played.flow.collect { value = it } }
    val time = remember { DateFormat.getDateTimeInstance(DateFormat.SHORT, DateFormat.SHORT, RUSSIAN) }
    Frame("Что играло в эфире") {
        if (played.isEmpty()) item { Empty(R.drawable.ic_live, "Пока ничего", "Включите станцию на главной в разделе «Радио → Эфир» — здесь появятся песни, которые она называла.") }
        items(played.distinct(), key = { "${it.at} ${it.station} ${it.text}" }) { song ->
            MenuRow(song.text, R.drawable.ic_search, "${song.station} · ${time.format(Date(song.at))}", trailing = {
                RoundButton(R.drawable.ic_heart, "Найти и добавить в избранное", color = colors.accent) { Actions.saveFromAir(song.text) }
            }) { Nav.search(song.text) }
        }
    }
}

// MARK: Регион

fun countryName(code: String): String = Locale.Builder().setRegion(code.uppercase(Locale.ROOT)).build().getDisplayCountry(RUSSIAN).ifEmpty { code.uppercase(Locale.ROOT) }

@Composable
private fun RegionPage() {
    var filter by remember { mutableStateOf("") }
    val countries = remember {
        val collator = Collator.getInstance(RUSSIAN)
        val near = listOf("am", "ru", "by", "kz", "ge", "ua", "us", "gb", "de", "fr")
        Locale.getISOCountries().map { it.lowercase(Locale.ROOT) }.map { it to countryName(it) }.sortedWith { first, second -> collator.compare(first.second, second.second) }
            .let { all -> near.mapNotNull { code -> all.firstOrNull { it.first == code } } + all.filter { it.first !in near } }
    }
    fun choose(code: String?) { Core.prefs.put("region", code); Nav.back(); Playback.scope.launch { Charts.load() } }
    Frame("Мой регион") {
        item(key = "filter") { Box(Modifier.padding(horizontal = EDGE, vertical = 8.dp)) { Field(filter, { filter = it }, "Найти страну", icon = R.drawable.ic_search) } }
        if (filter.isEmpty()) item(key = "auto") {
            MenuRow("Автоматически", null, "По сим-карте: ${countryName(Apple.defaultCountry)}", trailing = { if (Core.prefs.get("region") == null) Icon(R.drawable.ic_check, colors.accent) }) { choose(null) }
            Line(Modifier.padding(horizontal = EDGE))
        }
        items(countries.filter { it.second.contains(filter.trim(), ignoreCase = true) }, key = { it.first }) { (code, name) ->
            MenuRow(name, trailing = { if (Core.prefs.get("region") == code) Icon(R.drawable.ic_check, colors.accent) }) { choose(code) }
        }
    }
}
