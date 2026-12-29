package com.samvel.cloudmusicplayer.ui

import androidx.annotation.DrawableRes
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import com.samvel.cloudmusicplayer.R
import com.samvel.cloudmusicplayer.core.Account
import com.samvel.cloudmusicplayer.core.Item
import com.samvel.cloudmusicplayer.core.Library
import com.samvel.cloudmusicplayer.core.LiveRadio
import com.samvel.cloudmusicplayer.core.Mark
import com.samvel.cloudmusicplayer.core.Played
import com.samvel.cloudmusicplayer.core.Playlist
import com.samvel.cloudmusicplayer.core.Song
import com.samvel.cloudmusicplayer.player.Downloaded
import com.samvel.cloudmusicplayer.player.Downloads
import com.samvel.cloudmusicplayer.player.Loading
import com.samvel.cloudmusicplayer.player.Playback
import com.samvel.cloudmusicplayer.player.Playing
import kotlinx.coroutines.launch

enum class Tab(val title: String, @param:DrawableRes val icon: Int) {
    Home("Главная", R.drawable.ic_home), Search("Поиск", R.drawable.ic_search), Assistant("Ассистент", R.drawable.ic_sparkles),
    Library("Медиатека", R.drawable.ic_library), Settings("Настройки", R.drawable.ic_settings),
}

/** Страница поверх вкладки */
sealed interface Page {
    data class Album(val item: Item) : Page
    data class Artist(val item: Item) : Page
    data class Mine(val id: String) : Page
    data class YouTubeList(val item: Item) : Page
    data class Channel(val item: Item) : Page
    data class Similar(val song: Song) : Page
    data object Favorites : Page
    data object Downloaded : Page
    data object History : Page
    data object Chart : Page
    data object Disliked : Page
    data object AirLog : Page
    data object Stations : Page
    data object Memory : Page
    data object Equalizer : Page
    data object Region : Page
    data object Journal : Page
    data object SoundCheck : Page
    data object Shortcuts : Page
    data object Licenses : Page
    data object Account : Page
    data object Connect : Page
    /** Скачанное на другом устройстве */
    data class Elsewhere(val id: String) : Page
    /** Альбом или плейлист, который открывается только на iPhone: его песни лежат на сервере */
    data class Shared(val item: Item) : Page
}

/** Лист снизу */
sealed interface Sheet {
    /** `playlist` — открыт из этого плейлиста: можно убрать песню из него */
    data class OfSong(val song: Song, val playlist: String? = null) : Sheet
    data class AddTo(val songs: List<Song>) : Sheet
    data class Name(val title: String, val text: String, val button: String, val hint: String = "Название", val isSecret: Boolean = false, val onDone: (String) -> Unit) : Sheet
    data class Ask(val title: String, val text: String, val button: String, val onYes: () -> Unit) : Sheet
    data class Menu(val title: String, val rows: List<Row>) : Sheet
    data object Queue : Sheet
    data object Sleep : Sheet
    data object Speed : Sheet

    class Row(val title: String, @param:DrawableRes val icon: Int, val isDanger: Boolean = false, val onClick: () -> Unit)
}

/** Где мы: вкладка, страницы поверх неё, плеер и лист */
object Nav {
    var tab by mutableStateOf(Tab.Home)
        private set
    private val stacks = Tab.entries.associateWith { mutableStateListOf<Page>() }
    var isPlayerOpen by mutableStateOf(false)
    var isLyricsOpen by mutableStateOf(false)
    var sheet by mutableStateOf<Sheet?>(null)
    /** Ссылка или слова, с которыми открыть поиск */
    var searchFor by mutableStateOf<String?>(null)
    /** Код нового устройства, с которым открыли приложение */
    var code by mutableStateOf<String?>(null)
    /** Сколько раз нажимали на открытую вкладку ещё раз: `OnTabAgain` */
    var tops by mutableIntStateOf(0)
        private set

    val pages: List<Page> get() = stacks.getValue(tab)

    fun select(chosen: Tab) {
        if (tab == chosen) { if (pages.isEmpty()) tops += 1 else stacks.getValue(tab).clear() }
        tab = chosen
        isPlayerOpen = false
    }

    fun open(page: Page) {
        val stack = stacks.getValue(tab)
        if (stack.lastOrNull() != page) stack += page
        isPlayerOpen = false
        isLyricsOpen = false
        sheet = null
    }

    fun open(item: Item) = open(
        if (Account.songs(item) != null) Page.Shared(item) else when (item.kind) {
            Item.Kind.Album -> Page.Album(item)
            Item.Kind.Artist -> Page.Artist(item)
            Item.Kind.Playlist -> Page.YouTubeList(item)
            Item.Kind.Channel -> Page.Channel(item)
        },
    )

    /** Сразу к избранному, скачанному или плейлисту: из бокового меню компьютера */
    fun jump(page: Page) { stacks.getValue(Tab.Library).clear(); tab = Tab.Library; open(page) }

    /** Подключить новое устройство. Ещё не вошли — сначала вход, а код подождёт */
    fun connect(code: String?) {
        this.code = code?.filter(Char::isDigit)?.takeIf { it.length == 8 }
        stacks.getValue(Tab.Settings).clear()
        tab = Tab.Settings
        open(Page.Account)
        if (Account.isIn) open(Page.Connect)
    }

    fun search(text: String) { searchFor = text; stacks.getValue(Tab.Search).clear(); tab = Tab.Search; isPlayerOpen = false }

    val canGoBack: Boolean get() = isPlayerOpen || pages.isNotEmpty() || tab != Tab.Home

    fun back() {
        when {
            isLyricsOpen && isPlayerOpen -> isLyricsOpen = false
            isPlayerOpen -> isPlayerOpen = false
            pages.isNotEmpty() -> stacks.getValue(tab).apply { removeAt(lastIndex) }
            else -> tab = Tab.Home
        }
    }
}

/** Нажали на открытую вкладку ещё раз — экран уезжает наверх. Нажатия до того, как экран открылся, — не его: иначе вкладки забывали бы своё место */
@Composable
fun OnTabAgain(work: suspend () -> Unit) {
    val before = remember { Nav.tops }
    LaunchedEffect(Nav.tops) { if (Nav.tops != before) work() }
}

/** Плеер и медиатека для экранов: прочитал — экран сам обновится, когда изменится */
object Live {
    var playing by mutableStateOf(Playing())
        private set
    var loading by mutableStateOf<String?>(null)
        private set
    var favorites by mutableStateOf<List<Song>>(emptyList())
        private set
    var playlists by mutableStateOf<List<Playlist>>(emptyList())
        private set
    var history by mutableStateOf<List<Played>>(emptyList())
        private set
    var follows by mutableStateOf<List<Item>>(emptyList())
        private set
    var albums by mutableStateOf<List<Item>>(emptyList())
        private set
    var dislikes by mutableStateOf<List<Mark>>(emptyList())
        private set
    var downloaded by mutableStateOf<List<Downloaded>>(emptyList())
        private set
    var downloading by mutableStateOf<List<Loading>>(emptyList())
        private set
    var stations by mutableStateOf(LiveRadio.favorites.value)
        private set
    var account by mutableStateOf(Account.State())
        private set

    fun start() {
        fun <T> follow(flow: kotlinx.coroutines.flow.Flow<T>, keep: (T) -> Unit) { Playback.scope.launch { flow.collect { keep(it) } } }
        follow(Playback.state) { playing = it }
        follow(Playback.loading) { loading = it }
        follow(Library.favorites.flow) { favorites = it }
        follow(Library.playlists.flow) { playlists = it }
        follow(Library.history.flow) { history = it }
        follow(Library.follows.flow) { follows = it }
        follow(Library.albums.flow) { albums = it }
        follow(Library.dislikes.flow) { dislikes = it }
        follow(Downloads.done.flow) { downloaded = it }
        follow(Downloads.loading) { downloading = it }
        follow(LiveRadio.favorites.flow) { stations = it }
        follow(Account.state) { account = it }
    }
}
