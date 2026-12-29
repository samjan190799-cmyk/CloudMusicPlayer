package com.samvel.cloudmusicplayer

import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.ImageComposeScene
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.pointer.PointerButton
import androidx.compose.ui.input.pointer.PointerEventType
import androidx.compose.ui.unit.Density
import coil3.ImageLoader
import coil3.PlatformContext
import coil3.SingletonImageLoader
import coil3.annotation.DelicateCoilApi
import coil3.asImage
import coil3.decode.DataSource
import coil3.request.SuccessResult
import com.samvel.cloudmusicplayer.core.AI
import com.samvel.cloudmusicplayer.core.AIProvider
import com.samvel.cloudmusicplayer.core.Apple
import com.samvel.cloudmusicplayer.core.Catalog
import com.samvel.cloudmusicplayer.core.Core
import com.samvel.cloudmusicplayer.core.Library
import com.samvel.cloudmusicplayer.core.Song
import com.samvel.cloudmusicplayer.core.StreamFinder
import com.samvel.cloudmusicplayer.core.YouTubeLinks
import com.samvel.cloudmusicplayer.phone.Messages
import com.samvel.cloudmusicplayer.player.Actions
import com.samvel.cloudmusicplayer.player.Playback
import com.samvel.cloudmusicplayer.ui.Appearance
import com.samvel.cloudmusicplayer.ui.Finder
import com.samvel.cloudmusicplayer.ui.LibraryState
import com.samvel.cloudmusicplayer.ui.Nav
import com.samvel.cloudmusicplayer.ui.Page
import com.samvel.cloudmusicplayer.ui.Root
import com.samvel.cloudmusicplayer.ui.Sheet
import com.samvel.cloudmusicplayer.ui.Tab
import java.awt.Color
import java.io.File
import kotlinx.coroutines.runBlocking
import org.jetbrains.skia.Bitmap
import org.jetbrains.skia.Canvas
import org.jetbrains.skia.Paint
import org.junit.Test

/**
 * Снимки программы без самого окна: `./gradlew :desktop:test --tests '*TabShots'`, картинки — в desktop/build/screens.
 * Вместо обложек — цветные картинки. Как программа выглядит на настоящей Windows, показывает .github/workflows/windows.yml
 */
@OptIn(ExperimentalComposeUiApi::class, DelicateCoilApi::class)
abstract class Shots(private val width: Int = 1240, private val height: Int = 800, private val density: Float = 1f) {
    private val stage = launchProgram()
    private val folder = File("build/screens").apply { mkdirs() }
    protected val songs: List<Song>
    protected val ready: List<Song>

    init {
        SingletonImageLoader.setUnsafe(ImageLoader.Builder(PlatformContext.INSTANCE).components { add(coil3.intercept.Interceptor { chain -> SuccessResult(drawn("${chain.request.data}").asImage(), chain.request, DataSource.MEMORY) }) }.build())
        StreamFinder.stand = SoundStand()::stream
        Core.prefs.put("region", "ru")
        Core.prefs.put("musicSearchUnavailableUntil", (Core.now() + 3600_000).toString())
        songs = runBlocking { Catalog.chart(Apple.country) }.orEmpty().ifEmpty { List(20) { Song("demo$it", "Песня ${it + 1}", "Исполнитель ${it % 6 + 1}", seconds = 100) } }.take(40)
        ready = songs.mapIndexed { index, song -> Song.youTube("demo%07d".format(index), song.title, song.artist, 180).copy(cover = song.cover, album = song.album) }
        Library.addFavorites(songs.take(14))
        Library.createPlaylist("В дорогу", songs.drop(10).take(12))
        Library.createPlaylist("Для вечера", songs.drop(3).take(8))
        for ((index, song) in songs.take(12).withIndex()) repeat(if (index < 4) 4 else 1) { Library.played(song) }
    }

    private val scene = ImageComposeScene((width * density).toInt(), (height * density).toInt(), Density(density), stage) { Root() }

    private fun drawn(address: String): Bitmap {
        val hue = (address.hashCode() and 0xFFFF) % 360 / 360f
        return Bitmap().apply {
            allocN32Pixels(300, 300)
            Canvas(this).run { clear(Color.HSBtoRGB(hue, 0.65f, 0.75f)); drawCircle(150f, 130f, 70f, Paint().apply { color = Color.HSBtoRGB(hue + 0.5f, 0.3f, 1f) }) }
            setImmutable()
        }
    }

    /** Время идёт, пока мы его двигаем; `Thread.sleep` даёт поработать сети и фоновым потокам */
    protected fun live(milliseconds: Long) { repeat((milliseconds / 50).toInt()) { stage.idle(50); scene.render(stage.now * 1_000_000); Thread.sleep(8) } }

    protected fun shot(name: String, after: Long = 1_200) {
        live(after)
        File(folder, "$name.png").writeBytes(scene.render(stage.now * 1_000_000).encodeToData()!!.bytes)
    }

    /** Указатель мыши — в точках окна */
    protected fun point(x: Float, y: Float) { scene.sendPointerEvent(PointerEventType.Move, Offset(x, y) * density); live(50) }
    protected fun click(x: Float, y: Float, button: PointerButton = PointerButton.Primary) {
        point(x, y)
        scene.sendPointerEvent(PointerEventType.Press, Offset(x, y) * density, button = button); live(50)
        scene.sendPointerEvent(PointerEventType.Release, Offset(x, y) * density, button = button); live(100)
    }
    protected fun wheel(x: Float, y: Float, steps: Float) { point(x, y); scene.sendPointerEvent(PointerEventType.Scroll, Offset(x, y) * density, Offset(0f, steps)); live(300) }
}

class TabShots : Shots() {
    @Test
    fun tabs() {
        Playback.play(ready, 1, "favorites", "Избранное")
        for (theme in listOf(Appearance.Light, Appearance.Dark)) {
            Appearance.current = theme
            val suffix = if (theme == Appearance.Dark) "-dark" else ""
            Nav.select(Tab.Home); shot("home$suffix", 2_500)
            Nav.select(Tab.Search); shot("search$suffix")
            Nav.select(Tab.Assistant); shot("assistant$suffix")
            Nav.select(Tab.Library); LibraryState.kind = LibraryState.Kind.Favorites; shot("library$suffix")
            LibraryState.kind = LibraryState.Kind.Playlists; shot("playlists$suffix")
            Nav.select(Tab.Settings); shot("settings$suffix")
            Nav.isPlayerOpen = true; shot("player$suffix"); Nav.isPlayerOpen = false; live(400)
        }
    }
}

class PageShots : Shots() {
    @Test
    fun pages() {
        Playback.play(ready, 1, "favorites", "Избранное")
        Finder.submit("Zivert"); Nav.select(Tab.Search); shot("results", 6_000)
        Finder.found.artists?.firstOrNull()?.let { Nav.open(it); shot("artist", 6_000); Nav.back() }
        Finder.found.albums?.firstOrNull()?.let { Nav.open(it); shot("album", 5_000); Nav.back() }
        Nav.jump(Page.Mine(Library.playlists.value.last().id)); shot("mine")
        Nav.select(Tab.Settings)
        for ((name, page) in listOf("equalizer" to Page.Equalizer, "shortcuts" to Page.Shortcuts, "account" to Page.Account, "memory" to Page.Memory)) { Nav.open(page); shot(name); Nav.back() }
        Nav.select(Tab.Home); live(600)
        point(600f, 400f); Nav.sheet = Sheet.OfSong(ready[1]); shot("menu", 500); Nav.sheet = null; live(300)
        Nav.sheet = Sheet.Queue; shot("queue", 500); Nav.sheet = null; live(300)
        Nav.sheet = Sheet.Name("Новый плейлист", "", "Создать") {}; shot("name", 500); Nav.sheet = null; live(300)
        Nav.isPlayerOpen = true; live(500); Nav.isLyricsOpen = true; shot("lyrics", 4_000)
    }
}

/** Узкое окно и крупный масштаб экрана, как на небольших ноутбуках */
class SmallShots : Shots(640, 560, 1.5f) {
    @Test
    fun small() {
        Playback.play(ready, 2, "favorites", "Избранное")
        shot("small-home", 2_000)
        Nav.isPlayerOpen = true; shot("small-player", 2_000)
    }
}

class ChatShots : Shots() {
    @Test
    fun chat() {
        Core.prefs.put(AIProvider.Gemini.keyName, "проверка")
        AI.stand = { _, _ -> """{"reply":"Собрал спокойные песни из вашего избранного — под вечернюю дорогу.","playlists":[{"name":"Вечерняя дорога","description":"Негромко и без спешки","songs":[{"title":"${songs[0].title}","artist":"${songs[0].artist}"},{"title":"${songs[1].title}","artist":"${songs[1].artist}"},{"title":"${songs[2].title}","artist":"${songs[2].artist}"}]}]}""" }
        Nav.select(Tab.Assistant)
        Actions.assistant.send("Собери плейлист для вечерней дороги")
        shot("chat", 6_000)
        // Песня не включилась: поле ввода остаётся видно
        StreamFinder.stand = { id -> YouTubeLinks.reasons[id] = "LOGIN_REQUIRED"; null }
        Playback.play(ready, 1, "favorites", "Избранное")
        shot("chat-problem", 1_500)
        Messages.show("Плейлист сохранён"); shot("chat-message", 500)
    }
}
