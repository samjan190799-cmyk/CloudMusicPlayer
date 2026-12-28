package com.samvel.cloudmusicplayer

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Shader
import android.net.ConnectivityManager
import android.os.Looper
import android.view.View
import coil3.ImageLoader
import coil3.SingletonImageLoader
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
import com.samvel.cloudmusicplayer.phone.Connection
import com.samvel.cloudmusicplayer.player.Actions
import com.samvel.cloudmusicplayer.player.Playback
import com.samvel.cloudmusicplayer.ui.Appearance
import com.samvel.cloudmusicplayer.ui.Finder
import com.samvel.cloudmusicplayer.ui.LibraryState
import com.samvel.cloudmusicplayer.ui.Nav
import com.samvel.cloudmusicplayer.ui.Page
import com.samvel.cloudmusicplayer.ui.Sheet
import com.samvel.cloudmusicplayer.ui.Tab
import java.io.File
import java.time.Duration
import kotlinx.coroutines.runBlocking
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowDialog

/**
 * Снимки экранов без эмулятора, за минуту: `./gradlew :app:testDebugUnitTest --tests '*PlayerShots'`, картинки — в app/build/screens.
 * Тени и настоящие обложки видны только на эмуляторе (.github/workflows/android.yml), здесь вместо обложек цветные картинки.
 * Плеер и медиатека — одни на всё приложение, поэтому каждый набор снимков — отдельный класс, а с ним и отдельный процесс
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [36], qualifiers = "ru-rRU-w411dp-h891dp-xhdpi")
abstract class Shots {
    private lateinit var view: View
    private val folder = File("build/screens").apply { mkdirs() }
    protected lateinit var songs: List<Song>
    protected lateinit var ready: List<Song>

    /** Время в приложении идёт, пока мы его двигаем; `Thread.sleep` даёт поработать сети и фоновым потокам */
    protected fun live(ms: Long) { repeat((ms / 50).toInt()) { shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(50)); Thread.sleep(12) } }

    protected fun shot(name: String, after: Long = 1_200) {
        live(after)
        val picture = Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(picture)
        view.draw(canvas)
        ShadowDialog.getLatestDialog()?.takeIf { it.isShowing }?.window?.decorView?.let { canvas.drawColor(0x66000000); it.draw(canvas) }
        File(folder, "$name.png").outputStream().use { picture.compress(Bitmap.CompressFormat.PNG, 100, it) }
    }

    private fun drawn(address: String): Bitmap {
        val picture = Bitmap.createBitmap(300, 300, Bitmap.Config.ARGB_8888)
        val hue = (address.hashCode() and 0xFFFF) % 360f
        val paint = Paint().apply { shader = LinearGradient(0f, 0f, 300f, 300f, Color.HSVToColor(floatArrayOf(hue, 0.7f, 0.9f)), Color.HSVToColor(floatArrayOf((hue + 50) % 360, 0.6f, 0.35f)), Shader.TileMode.CLAMP) }
        Canvas(picture).run { drawPaint(paint); drawCircle(150f, 130f, 70f, Paint().apply { color = Color.HSVToColor(floatArrayOf((hue + 180) % 360, 0.3f, 1f)) }) }
        return picture
    }

    @Before
    fun start() {
        SingletonImageLoader.setUnsafe(ImageLoader.Builder(app).components { add(coil3.intercept.Interceptor { chain -> SuccessResult(drawn("${chain.request.data}").asImage(), chain.request, DataSource.MEMORY) }) }.build())
        StreamFinder.stand = SoundStand()::stream
        Core.prefs.put("region", "ru")
        // YouTube Music с многих адресов на поиск молчит — не спрашиваем его зря
        Core.prefs.put("musicSearchUnavailableUntil", (Core.now() + 3600_000).toString())
        songs = runBlocking { Catalog.chart(Apple.country) }.orEmpty().ifEmpty { List(20) { Song("demo$it", "Песня ${it + 1}", "Исполнитель ${it % 6 + 1}", seconds = 100) } }.take(40)
        // Для плеера — те же песни, но с готовым номером ролика: искать их на YouTube не нужно
        ready = songs.mapIndexed { index, song -> Song.youTube("demo%07d".format(index), song.title, song.artist, 180).copy(cover = song.cover, album = song.album) }
        Connection.isOnline.value
        val network = app.getSystemService(ConnectivityManager::class.java)
        shadowOf(network).networkCallbacks.toList().forEach { it.onAvailable(network.activeNetwork!!) }
        Library.addFavorites(songs.take(14))
        Library.createPlaylist("В дорогу", songs.drop(10).take(12))
        Library.createPlaylist("Для вечера", songs.drop(3).take(8))
        for ((index, song) in songs.take(12).withIndex()) repeat(if (index < 4) 4 else 1) { Library.played(song) }
        view = Robolectric.buildActivity(MainActivity::class.java).setup().get().window.decorView
    }
}

class TabShots : Shots() {
    @Test
    fun tabs() {
        for (theme in listOf(Appearance.Light, Appearance.Dark)) {
            Appearance.current = theme
            val suffix = if (theme == Appearance.Dark) "-dark" else ""
            Nav.select(Tab.Home); shot("home$suffix", 2_500)
            Nav.select(Tab.Search); shot("search$suffix")
            Nav.select(Tab.Assistant); shot("assistant$suffix")
            Nav.select(Tab.Library); LibraryState.kind = LibraryState.Kind.Favorites; shot("library$suffix")
            LibraryState.kind = LibraryState.Kind.Playlists; shot("playlists$suffix")
            Nav.select(Tab.Settings); shot("settings$suffix")
            Nav.open(Page.Equalizer); shot("equalizer$suffix")
            Nav.back()
        }
    }
}

class PlayerShots : Shots() {
    @Test
    fun player() {
        Playback.play(ready, 1, "favorites", "Избранное")
        shot("mini", 2_000)
        Nav.isPlayerOpen = true; shot("player", 2_000)
        Nav.sheet = Sheet.OfSong(ready[1]); shot("menu")
        Nav.sheet = null; live(400)
        Nav.sheet = Sheet.Queue; shot("queue")
        Nav.sheet = null; live(400)
        Nav.sheet = Sheet.Speed; shot("speed")
        Nav.sheet = null; live(400)
        Nav.isLyricsOpen = true; shot("lyrics", 6_000)
    }
}

class PageShots : Shots() {
    @Test
    fun pages() {
        Finder.submit("Zivert"); Nav.select(Tab.Search); shot("results", 9_000)
        Finder.found.artists?.firstOrNull()?.let { Nav.open(it); shot("artist", 8_000); Nav.back() }
        Finder.found.albums?.firstOrNull()?.let { Nav.open(it); shot("album", 6_000); Nav.back() }
        Nav.select(Tab.Library)
        Finder.type("https://www.shazam.com/song/1450695739/bad-guy"); Nav.select(Tab.Search); shot("shazam", 5_000)
        Finder.type("https://open.spotify.com/track/0VjIjW4GlUZAMYd2vXMi3b"); shot("spotify", 1_000)
        Finder.type(""); shot("search-start", 1_000)
        Nav.select(Tab.Library)
        for ((name, page) in listOf("mine" to Page.Mine(Library.playlists.value.last().id), "history" to Page.History, "memory" to Page.Memory, "shortcuts" to Page.Shortcuts, "region" to Page.Region, "licenses" to Page.Licenses)) { Nav.open(page); shot(name); Nav.back() }
    }
}

@Config(qualifiers = "ru-rRU-w360dp-h640dp-xhdpi")
class SmallShots : Shots() {
    @Test
    fun small() {
        Playback.play(ready, 2, "favorites", "Избранное")
        shot("small-home", 2_000)
        Nav.isPlayerOpen = true; shot("small-player", 2_000)
    }
}

@Config(qualifiers = "ru-rRU-w891dp-h411dp-land-xhdpi")
class WideShots : Shots() {
    @Test
    fun wide() {
        Playback.play(ready, 2, "favorites", "Избранное")
        shot("wide-home", 2_000)
        Nav.isPlayerOpen = true; shot("wide-player", 2_000)
    }
}

class ChatShots : Shots() {
    @Test
    fun chat() {
        Core.prefs.put(AIProvider.Gemini.keyName, "проверка")
        AI.stand = { _, _ -> """{"reply":"Собрал спокойные песни из вашего избранного — под вечернюю дорогу.","playlists":[{"name":"Вечерняя дорога","description":"Тихо и без спешки","songs":[1,2,3,4,5,6,7]}],"rest":null,"remember":[{"text":"По вечерам любит спокойное","artist":null,"song":null,"opinion":null}],"forget":[]}""" }
        Nav.select(Tab.Assistant)
        Actions.assistant.send("Собери плейлист для вечерней дороги")
        shot("chat", 8_000)
        Nav.sheet = Sheet.Name("Новый плейлист", "", "Создать") {}; shot("name")
        Nav.sheet = null; live(400)
        Nav.sheet = Sheet.AddTo(songs.take(1)); shot("add-to")
        Nav.sheet = null; live(400)
        Nav.sheet = Sheet.Sleep; shot("sleep")
    }
}
