package com.samvel.cloudmusicplayer.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyGridScope
import androidx.compose.foundation.lazy.grid.LazyHorizontalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Canvas
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.LinearGradientShader
import androidx.compose.ui.graphics.Paint
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import com.samvel.cloudmusicplayer.R
import com.samvel.cloudmusicplayer.core.AirGenre
import com.samvel.cloudmusicplayer.core.Apple
import com.samvel.cloudmusicplayer.core.Catalog
import com.samvel.cloudmusicplayer.core.Core
import com.samvel.cloudmusicplayer.core.LiveRadio
import com.samvel.cloudmusicplayer.core.LiveStation
import com.samvel.cloudmusicplayer.core.RadioStation
import com.samvel.cloudmusicplayer.core.RadioStations
import com.samvel.cloudmusicplayer.core.Song
import com.samvel.cloudmusicplayer.core.Wave
import com.samvel.cloudmusicplayer.core.WaveStyle
import com.samvel.cloudmusicplayer.core.json
import com.samvel.cloudmusicplayer.core.songsCount
import com.samvel.cloudmusicplayer.phone.Messages
import com.samvel.cloudmusicplayer.player.Actions
import com.samvel.cloudmusicplayer.player.Playback
import com.samvel.cloudmusicplayer.player.SoundShaper
import java.time.LocalTime
import kotlin.math.PI
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlinx.coroutines.delay
import kotlinx.serialization.builtins.ListSerializer

@Composable
fun HomeScreen() {
    val list = rememberLazyListState()
    OnTabAgain { list.animateScrollToItem(0) }
    LaunchedEffect(Unit) { Charts.load() }
    val recent = remember(Live.history) { Live.history.map { it.song }.distinctBy { it.id }.take(15) }
    val often = remember(Live.history) { Live.history.filter { it.count >= 3 }.sortedByDescending { it.count }.map { it.song }.take(5) }
    MainList(list)
    LazyColumn(state = list, contentPadding = PaddingValues(bottom = LocalBottomSpace.current)) {
        item(key = "top") {
            TopBar(greeting(), isLarge = true) {
                RoundButton(R.drawable.ic_person, if (Live.account.login == null) "Вход" else "Аккаунт", color = if (Live.account.login == null) colors.text else colors.accent) { Nav.open(Page.Account) }
            }
        }
        item(key = "search") {
            Row(Modifier.padding(horizontal = EDGE, vertical = 6.dp).fillMaxWidth().height(48.dp).press(CircleShape, 0.98f) { Nav.search("") }.background(colors.fill).padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(R.drawable.ic_search, colors.second, 20.dp)
                Spacer(Modifier.width(10.dp))
                Label("Треки, альбомы, исполнители", Type.body, colors.third, lines = 1)
            }
        }
        if (Live.favorites.isEmpty() && Live.playlists.isEmpty()) item(key = "account") { SignInHint() }
        item(key = "wave") { WaveCard(Modifier.padding(top = 8.dp)) }
        item(key = "tiles") {
            Row(Modifier.padding(start = EDGE, end = EDGE, top = 16.dp), Arrangement.spacedBy(10.dp)) {
                Tile("Избранное", if (Live.favorites.isEmpty()) "Ставьте ♥" else songsCount(Live.favorites.size), R.drawable.ic_heart_fill, Color(0xFFF58FA8), Color(0xFFD9577D), Modifier.weight(1f)) { Nav.open(Page.Favorites) }
                val active = Live.downloading.count { it.problem == null }
                Tile("Скачанное", if (active > 0) "Скачиваю: $active" else songsCount(Live.downloaded.size), R.drawable.ic_downloaded, Color(0xFF7FD6B8), Color(0xFF47A3AD), Modifier.weight(1f)) { Nav.open(Page.Downloaded) }
            }
        }
        item(key = "radio") { RadioShelf() }
        if (recent.isNotEmpty()) item(key = "recent") {
            Section("Недавно", action = "Все") { Nav.open(Page.History) }
            Shelf(gap = 12.dp) {
                items(recent, key = { it.id }) { song ->
                    Column(Modifier.width(118.dp).press(PICTURE, onLong = { Nav.sheet = Sheet.OfSong(song) }) { play(recent, recent.indexOf(song), "recent", "Недавно") }.padding(bottom = 4.dp)) {
                        Cover(song, Modifier.fillMaxWidth().aspectRatio(1f), pixels = 300)
                        Label(song.title, Type.chip, modifier = Modifier.padding(top = 7.dp), lines = 1)
                        Label(song.artist, Type.caption, colors.second, lines = 1)
                    }
                }
            }
        }
        if (Live.playlists.isNotEmpty()) item(key = "playlists") {
            Section("Ваши плейлисты", action = "Все") { LibraryState.kind = LibraryState.Kind.Playlists; Nav.select(Tab.Library) }
            Shelf {
                items(Live.playlists.take(12), key = { it.id }) { playlist ->
                    Column(Modifier.width(146.dp).press(PICTURE, onLong = { Nav.sheet = playlistMenu(playlist) }) { Nav.open(Page.Mine(playlist.id)) }.padding(bottom = 4.dp)) {
                        PlaylistCover(playlist.songs, playlist.id, playlist.name, Modifier.fillMaxWidth().aspectRatio(1f))
                        Label(playlist.name, Type.chip, modifier = Modifier.padding(top = 8.dp), lines = 1)
                        Label(songsCount(playlist.songs.size), Type.caption, colors.second)
                    }
                }
            }
        }
        if (Live.follows.isNotEmpty()) item(key = "artists") { Section("Ваши исполнители"); ItemShelf(Live.follows.take(20), 104.dp) { Nav.open(it) } }
        if (often.isNotEmpty()) { item(key = "often") { Section("Часто слушаете") }; songs(often, "often", "Часто слушаете") }
        val chart = Charts.songs
        if (chart.isNotEmpty()) {
            item(key = "chart") { Section("Топ недели", action = "Все") { Nav.open(Page.Chart) } }
            songs(chart.take(8), "chart", "Топ недели", isNumbered = true)
        }
    }
}

private fun greeting() = when (LocalTime.now().hour) { in 5..11 -> "Доброе утро"; in 12..16 -> "Добрый день"; in 17..22 -> "Добрый вечер"; else -> "Доброй ночи" }

/** Чарт страны: прошлый виден сразу, новый приходит на его место */
object Charts {
    var songs by mutableStateOf<List<Song>>(emptyList())
        private set
    private var loaded: Pair<String, Long>? = null

    suspend fun load() {
        val country = Apple.country
        val file = "Chart-$country.json"
        val serializer = ListSerializer(Song.serializer())
        if (loaded?.first != country) songs = Core.files.read(file, cache = true)?.let { runCatching { json.decodeFromString(serializer, it) }.getOrNull() }.orEmpty()
        if (loaded?.let { it.first == country && Core.now() - it.second < 6 * 3600_000 } == true) return
        val fresh = Catalog.chart(country)?.ifEmpty { null } ?: return
        songs = fresh
        loaded = country to Core.now()
        Core.files.write(file, json.encodeToString(serializer, fresh), cache = true)
    }
}

// MARK: Моя волна

@Composable
private fun WaveCard(modifier: Modifier) = Column(modifier) {
    val state = Live.playing
    val isMine = state.context == Wave.CONTEXT
    val isPlaying = isMine && state.isPlaying
    val isLoading = Live.loading == Wave.CONTEXT || (isMine && state.isLoading)
    var style by remember { mutableStateOf(Playback.wave.style) }
    Box(
        Modifier.padding(horizontal = EDGE).fillMaxWidth().height(200.dp).press(RoundedCornerShape(28.dp), 0.98f) { Playback.startWave() }
            .border(1.dp, Color.White.copy(alpha = if (isMine) 0.45f else 0.12f), RoundedCornerShape(28.dp))
            .semantics { contentDescription = if (isPlaying) "Моя волна играет. Пауза" else "Моя волна. Слушать" },
    ) {
        Waves(isPlaying)
        Row(Modifier.align(Alignment.BottomStart).fillMaxWidth().padding(18.dp), Arrangement.spacedBy(12.dp), Alignment.Bottom) {
            Column(Modifier.weight(1f)) {
                Label("Моя волна", Type.large.copy(fontSize = Type.hero.fontSize * 1.1f), Color.White, lines = 1)
                Label(
                    if (isLoading) "Настраиваю волну под вас…" else state.song?.takeIf { isMine }?.let { "${it.artist} — ${it.title}" } ?: style.caption,
                    Type.sub, Color(0xD9FFFFFF), lines = 2,
                )
            }
            Box(Modifier.size(56.dp).background(Color.White, CircleShape), Alignment.Center) {
                if (isLoading) Spinner(Color(0xFF291A47)) else Icon(if (isPlaying) R.drawable.ic_pause else R.drawable.ic_play, Color(0xFF291A47), 30.dp)
            }
        }
    }
    Spacer(Modifier.height(12.dp))
    Chips(WaveStyle.entries, style, { it.title }) { style = it; Playback.startWave(it) }
}

private class Layer(val color: Color, val speed: Float, val height: Float, val phase: Float)

private val layers = listOf(
    Layer(Color(0xFFFA738C), 0.55f, 0.42f, 0f), Layer(Color(0xFF8C6BFA), 0.75f, 0.55f, 1.7f), Layer(Color(0xFF4DC7F2), 0.95f, 0.66f, 3.1f), Layer(Color(0xFFFFB866), 0.40f, 0.30f, 4.4f),
)

/**
 * Медленно «дышат», а когда волна играет — двигаются в такт звуку. Рисуем их крошечными, вместе с фоном, и растягиваем:
 * края сами выходят мягкими. На размытие в полный размер без видеокарты уходило целое ядро процессора
 */
@Composable
private fun Waves(isPlaying: Boolean) {
    var time by remember { mutableFloatStateOf(0f) }
    var level by remember { mutableFloatStateOf(0.15f) }
    // Человек занят другим окном — волна замирает, пока не заиграет
    val isMoving = isPlaying || LocalWindowInfo.current.isWindowFocused
    LaunchedEffect(isPlaying, isMoving) {
        var last = 0L
        while (isMoving) {
            withFrameNanos { now ->
                if (last != 0L) time += (now - last) / 1e9f * if (isPlaying) 1.6f else 0.6f
                last = now
                level += ((if (isPlaying) SoundShaper.level else 0.15f) - level) * if (isPlaying) 0.23f else 0.12f
            }
            delay(if (isPlaying) 20 else 70)
        }
    }
    val small = remember { SmallWaves() }
    Canvas(Modifier.fillMaxSize()) { drawImage(small.draw(time, level, isPlaying), dstSize = IntSize(size.width.roundToInt(), size.height.roundToInt()), filterQuality = FilterQuality.Low) }
}

private class SmallWaves {
    private val image = ImageBitmap(96, 32, hasAlpha = false)
    private val width = image.width.toFloat()
    private val height = image.height.toFloat()
    private val canvas = Canvas(image)
    private val back = Paint().apply { shader = LinearGradientShader(Offset.Zero, Offset(width, height), listOf(Color(0xFF1A1433), Color(0xFF381A52))) }
    /** Внизу темнее: там подпись */
    private val shade = Paint().apply { shader = LinearGradientShader(Offset(0f, height / 2), Offset(0f, height), listOf(Color.Transparent, Color(0x59000000))) }
    private val paint = Paint()
    private val path = Path()

    fun draw(time: Float, level: Float, isPlaying: Boolean): ImageBitmap {
        canvas.drawRect(0f, 0f, width, height, back)
        // Каждую волну кладём пять раз, понемногу сдвигая: вместе они дают нужную плотность, а край — растушёван
        val alpha = 1 - (1 - (if (isPlaying) 0.75f else 0.6f)).pow(0.2f)
        for ((index, layer) in layers.withIndex()) {
            val t = time * layer.speed + layer.phase
            val amplitude = height * (0.08f + 0.14f * level) * (1 + 0.25f * sin(t * 0.7f))
            paint.color = layer.color.copy(alpha = alpha)
            for (shift in -2..2) {
                path.reset()
                path.moveTo(0f, height)
                for (step in 0..48) {
                    val place = step / 48f
                    path.lineTo(width * place, height * (1 - layer.height) + shift * 1.4f + amplitude * sin(place * PI.toFloat() * 2 * (1.2f + index * 0.3f) + t) + amplitude * 0.4f * sin(place * PI.toFloat() * 5 - t * 1.3f))
                }
                path.lineTo(width, height)
                path.close()
                canvas.drawPath(path, paint)
            }
        }
        canvas.drawRect(0f, 0f, width, height, shade)
        return image
    }
}

@Composable
private fun Tile(title: String, subtitle: String, icon: Int, top: Color, bottom: Color, modifier: Modifier, onClick: () -> Unit) = Row(
    modifier.press(RoundedCornerShape(20.dp), onClick = onClick).background(colors.card).padding(10.dp), verticalAlignment = Alignment.CenterVertically,
) {
    Box(Modifier.size(44.dp).background(Brush.linearGradient(listOf(top, bottom)), RoundedCornerShape(13.dp)), Alignment.Center) { Icon(icon, Color.White) }
    Spacer(Modifier.width(10.dp))
    Column { Label(title, Type.chip, lines = 1); Label(subtitle, Type.caption, colors.second, lines = 1) }
}

// MARK: Радио

private enum class RadioKind(val title: String) { Genre("По жанру"), Mood("Под настроение"), Air("Эфир") }

@Composable
private fun RadioShelf() = Column {
    var kind by rememberSaveable { mutableStateOf(RadioKind.Genre) }
    Section("Радио", action = if (kind == RadioKind.Air) "Что играло" else null) { Nav.open(Page.AirLog) }
    Chips(RadioKind.entries, kind, { it.title }) { kind = it }
    Spacer(Modifier.height(12.dp))
    when (kind) {
        RadioKind.Genre -> Stations(Live.account.ordered("radio.genres", RadioStations.visibleGenres()) { it.id })
        RadioKind.Mood -> Stations(Live.account.ordered("radio.moods", RadioStations.moods) { it.id })
        RadioKind.Air -> AirShelf()
    }
}

@Composable
private fun Stations(stations: List<RadioStation>) = Grid(182.dp) {
    items(stations, key = { it.id }) { station ->
        val isMine = Live.playing.context == station.context
        Box(
            Modifier.width(142.dp).height(86.dp).press(RoundedCornerShape(20.dp), onLong = {
                Nav.sheet = Sheet.Menu("Радио «${station.title}»", listOf(
                    Sheet.Row("Слушать", R.drawable.ic_play) { if (!isMine) Playback.startRadio(station) },
                    Sheet.Row("Забыть, что звучало", R.drawable.ic_history) { Playback.forget(station); Messages.show("«${station.title}» начнёт с чистого листа", R.drawable.ic_radio) },
                ))
            }) { Playback.startRadio(station) }.background(Brush.linearGradient(listOf(Color(0xFF000000 or station.top), Color(0xFF000000 or station.bottom)))).padding(12.dp),
        ) {
            Label(station.title, Type.headline, Color.White, Modifier.align(Alignment.BottomStart), 2)
            if (Live.loading == station.context) Spinner(Color.White, 20.dp, Modifier.align(Alignment.TopEnd)) else if (isMine) Bars(Live.playing.isPlaying, modifier = Modifier.align(Alignment.TopEnd).size(18.dp))
        }
    }
}

/** Станции в два ряда */
@Composable
private fun Grid(height: Dp, content: LazyGridScope.() -> Unit) {
    val grid = rememberLazyGridState()
    Sideways(grid) {
        LazyHorizontalGrid(
            GridCells.Fixed(2), Modifier.fillMaxWidth().height(height), grid, PaddingValues(horizontal = EDGE), horizontalArrangement = Arrangement.spacedBy(10.dp), verticalArrangement = Arrangement.spacedBy(10.dp), content = content,
        )
    }
}

/** Настоящие радиостанции в прямом эфире */
@Composable
private fun AirShelf() = Column {
    val favorites = AirGenre("favorites", "Мои станции")
    val genres = Live.account.ordered("live.genres", (if (Live.stations.isEmpty()) emptyList() else listOf(favorites)) + remember(Apple.country) { LiveRadio.genres(Apple.country) }) { it.id }
    // Жанр ещё не выбирали — первый. Любимые станции пришли с другого устройства — первыми станут они
    var chosen by rememberSaveable { mutableStateOf(Core.prefs.get("liveRadioGenre")) }
    val genre = genres.firstOrNull { it.id == chosen } ?: genres.first()
    var attempt by remember { mutableIntStateOf(0) }
    var found by remember { mutableStateOf<Pair<String, List<LiveStation>?>?>(null) }
    LaunchedEffect(genre.id, attempt) { if (genre.id != favorites.id) { found = null; found = genre.id to LiveRadio.stations(genre) } }
    val stations = if (genre.id == favorites.id) Live.stations else found?.takeIf { it.first == genre.id }?.second?.let { all -> Live.account.ordered("live.stations.${genre.id}", all) { it.id } }
    Chips(genres, genre, { it.title }) { chosen = it.id; Core.prefs.put("liveRadioGenre", it.id) }
    Spacer(Modifier.height(12.dp))
    when {
        genre.id != favorites.id && found?.first != genre.id -> Box(Modifier.fillMaxWidth().height(172.dp), Alignment.Center) { Spinner() }
        stations == null -> Empty(R.drawable.ic_live, "Каталог радиостанций не ответил", "Проверьте интернет", "Повторить") { attempt += 1 }
        stations.isEmpty() -> Empty(R.drawable.ic_live, "В этом жанре пока нет станций")
        else -> Grid(158.dp) { items(stations, key = { it.id }) { StationCard(it, stations, Modifier.width(236.dp)) } }
    }
}

@Composable
fun StationCard(station: LiveStation, stations: List<LiveStation>, modifier: Modifier) {
    val isMine = Live.playing.station?.id == station.id
    Row(
        modifier.height(74.dp).press(RoundedCornerShape(20.dp), onLong = { openStationMenu(station) }) { if (isMine) Playback.toggle() else Playback.playLive(station, stations) }
            .background(if (isMine) colors.fill else colors.card).padding(10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.size(54.dp)) {
            Cover(station.song, Modifier.fillMaxSize())
            if (isMine) Box(Modifier.fillMaxSize().clip(RoundedCornerShape(14.dp)).background(Color(0x73000000)), Alignment.Center) { if (Live.playing.isLoading) Spinner(Color.White, 20.dp) else Bars(Live.playing.isPlaying) }
        }
        Spacer(Modifier.width(10.dp))
        Column(Modifier.weight(1f)) {
            Label(station.name, Type.chip, lines = 2)
            Label(if (isMine && Live.playing.air != null) Live.playing.air!! else station.subtitle, Type.caption, colors.second, lines = 1)
        }
        if (Live.stations.any { it.id == station.id }) Icon(R.drawable.ic_star_fill, colors.accent, 16.dp)
    }
}

fun openStationMenu(station: LiveStation) {
    val isStar = LiveRadio.isFavorite(station.id)
    Nav.sheet = Sheet.Menu(station.name, listOf(
        Sheet.Row(if (isStar) "Убрать из любимых станций" else "В любимые станции", if (isStar) R.drawable.ic_star_fill else R.drawable.ic_star) { LiveRadio.toggleFavorite(station) },
        Sheet.Row("Что играло", R.drawable.ic_history) { Nav.open(Page.AirLog) },
    ) + if (Live.playing.station?.id == station.id && Live.playing.air != null) listOf(Sheet.Row("Песню из эфира — в избранное", R.drawable.ic_heart) { Actions.saveFromAir(Live.playing.air) }) else emptyList())
}
