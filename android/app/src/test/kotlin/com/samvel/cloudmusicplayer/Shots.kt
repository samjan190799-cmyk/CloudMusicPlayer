package com.samvel.cloudmusicplayer

import android.appwidget.AppWidgetManager
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Insets
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Shader
import android.media.AudioManager
import android.net.ConnectivityManager
import android.os.BatteryManager
import android.os.Build
import android.os.Looper
import android.os.SystemClock
import android.util.SizeF
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.RemoteViews
import android.widget.TextView
import androidx.compose.ui.node.RootForTest
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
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
import com.samvel.cloudmusicplayer.core.Http
import com.samvel.cloudmusicplayer.core.Library
import com.samvel.cloudmusicplayer.core.Song
import com.samvel.cloudmusicplayer.core.StreamFinder
import com.samvel.cloudmusicplayer.core.YouTubeLinks
import com.samvel.cloudmusicplayer.phone.Connection
import com.samvel.cloudmusicplayer.phone.Messages
import com.samvel.cloudmusicplayer.phone.ThisDevice
import com.samvel.cloudmusicplayer.player.Actions
import com.samvel.cloudmusicplayer.player.Playback
import com.samvel.cloudmusicplayer.player.PlayerWidget
import com.samvel.cloudmusicplayer.ui.Appearance
import com.samvel.cloudmusicplayer.ui.Finder
import com.samvel.cloudmusicplayer.ui.LibraryState
import com.samvel.cloudmusicplayer.ui.Nav
import com.samvel.cloudmusicplayer.ui.Page
import com.samvel.cloudmusicplayer.ui.Sheet
import com.samvel.cloudmusicplayer.ui.Tab
import java.io.File
import java.io.IOException
import java.time.Duration
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.android.controller.ActivityController
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowChoreographer
import org.robolectric.shadows.ShadowDialog

private fun all(view: View): Sequence<View> = sequence { yield(view); if (view is ViewGroup) for (index in 0 until view.childCount) yieldAll(all(view.getChildAt(index))) }

/** Поле, которое ждёт текст: пока оно есть, система держит на экране клавиатуру */
fun field(view: View, info: EditorInfo = EditorInfo()): InputConnection? = all(view).firstNotNullOfOrNull { it.onCreateInputConnection(info) }

/** Видимые части экрана с их надписями */
fun nodes(view: View): Sequence<SemanticsNode> {
    fun inside(node: SemanticsNode): Sequence<SemanticsNode> = sequence { if (!node.boundsInWindow.isEmpty) yield(node); for (child in node.children) yieldAll(inside(child)) }
    return all(view).filterIsInstance<RootForTest>().flatMap { inside(it.semanticsOwner.unmergedRootSemanticsNode) }
}

val SemanticsNode.words get() = config.getOrNull(SemanticsProperties.Text).orEmpty().map { it.text }
private val SemanticsNode.about get() = config.getOrNull(SemanticsProperties.ContentDescription).orEmpty()

/**
 * Снимки экранов без эмулятора, за минуту: `./gradlew :app:testDebugUnitTest --tests '*PlayerShots'`, картинки — в app/build/screens.
 * Тени и настоящие обложки видны только на эмуляторе (.github/workflows/android.yml), здесь вместо обложек цветные картинки.
 * Плеер и медиатека — одни на всё приложение, поэтому каждый набор снимков — отдельный класс, а с ним и отдельный процесс
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [36], qualifiers = "ru-rRU-w411dp-h891dp-xhdpi")
abstract class Shots {
    protected lateinit var view: View
    protected lateinit var activity: MainActivity
    protected lateinit var screen: ActivityController<MainActivity>
    private val folder = File("build/screens").apply { mkdirs() }
    protected lateinit var songs: List<Song>
    protected lateinit var ready: List<Song>
    /** Что занято сверху и снизу. У телефона это часы и полоска жестов */
    protected open val bars get() = 52 to 40

    /** Каким устройством притворяемся. `ThisDevice` решает это один раз, поэтому — до первого экрана */
    protected open fun prepare() = Unit

    /** Время в приложении идёт, пока мы его двигаем; `Thread.sleep` даёт поработать сети и фоновым потокам */
    protected fun live(ms: Long) { repeat((ms / 50).toInt()) { shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(50)); Thread.sleep(12) } }

    protected fun shot(name: String, after: Long = 1_200) {
        // Новый размер экран узнаёт, когда рисует: без этого анимация началась бы только на самом снимке
        live(100); view.draw(paper)
        live(after); view.draw(paper)
        live(400)
        val picture = Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(picture)
        view.draw(canvas)
        // Часы рисует система, здесь — мы: видно, не заезжает ли под них список
        canvas.drawText("9:41", 48f, 37f, Paint(Paint.ANTI_ALIAS_FLAG).apply { textSize = 28f; color = if (Appearance.current == Appearance.Dark || Nav.isPlayerOpen) Color.WHITE else Color.BLACK })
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
        prepare()
        // Кадры идут по часам, которые двигаем мы. Иначе каждый кадр подгонял бы часы сам и бесконечная анимация не кончилась бы никогда
        ShadowChoreographer.setPaused(true)
        ShadowChoreographer.setFrameDelay(Duration.ofMillis(16))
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
        screen = Robolectric.buildActivity(MainActivity::class.java).setup()
        activity = screen.get()
        view = activity.window.decorView
        // Полоски часов и жестов — как на настоящем телефоне. Сначала экран раскладывает себя сам, иначе его полоски затёрли бы наши
        live(200)
        if (Build.VERSION.SDK_INT >= 30) view.dispatchApplyWindowInsets(WindowInsets.Builder().setInsets(WindowInsets.Type.statusBars(), Insets.of(0, bars.first, 0, 0)).setInsets(WindowInsets.Type.navigationBars(), Insets.of(0, 0, 0, bars.second)).build())
    }

    private val paper by lazy { Canvas(Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)) }

    /** Что на экране можно прочитать. Списки раскладывают строки, только когда экран рисуют */
    protected fun words(): List<String> { view.draw(paper); return nodes(view).flatMap { it.words }.toList() }

    /** Всё, что сейчас на экране. Плеер ложится поверх страницы, и без этого проверка нашла бы и то, что под ним */
    protected fun seen() = nodes(view).map { it.id }.toSet()

    /** Где на экране эта надпись или кнопка */
    protected fun place(text: String, under: Set<Int> = emptySet()) = nodes(view).first { it.id !in under && text in it.words + it.about }.boundsInWindow

    /** Всё, что читают и нажимают, — не ближе стольких точек к краям экрана: там бывает занято */
    protected fun checkInside(name: String, side: Int, above: Int = 0, below: Int = 0, under: Set<Int> = emptySet()) {
        val lost = nodes(view).filter { it.id !in under && (it.words.isNotEmpty() || it.about.isNotEmpty()) }
            .filter { it.boundsInWindow.run { left < side || right > view.width - side || top < above || bottom > view.height - below } }.map { "${it.words + it.about} ${it.boundsInWindow}" }.toList()
        assertTrue("$name: не на месте $lost", lost.isEmpty())
    }

    /** Нажать на надпись. Одинаковых две — `isLast` выбирает нижнюю */
    protected fun tap(text: String, isLast: Boolean = false) {
        view.draw(paper); live(200)
        val found = nodes(view).filter { text in it.words }.toList()
        val place = (if (isLast) found.last() else found.first()).boundsInWindow.center
        touch(MotionEvent.ACTION_DOWN, place.x, place.y); live(50); touch(MotionEvent.ACTION_UP, place.x, place.y)
        live(300)
    }

    /** Палец ведёт по экрану от одной высоты до другой (доли экрана) */
    protected fun swipe(from: Float, to: Float) {
        fun touch(action: Int, place: Float) = touch(action, view.width / 2f, view.height * place)
        touch(MotionEvent.ACTION_DOWN, from)
        for (step in 1..20) { live(50); touch(MotionEvent.ACTION_MOVE, from + (to - from) * step / 20) }
        live(200)
        touch(MotionEvent.ACTION_UP, to)
    }

    private var pressed = 0L
    protected fun touch(action: Int, x: Float, y: Float) {
        if (action == MotionEvent.ACTION_DOWN) pressed = SystemClock.uptimeMillis()
        MotionEvent.obtain(pressed, SystemClock.uptimeMillis(), action, x, y, 0).let { view.dispatchTouchEvent(it); it.recycle() }
    }
}

class TabShots : Shots() {
    @Test
    fun tabs() {
        for (theme in listOf(Appearance.Light, Appearance.Dark)) {
            Appearance.current = theme
            val suffix = if (theme == Appearance.Dark) "-dark" else ""
            Nav.select(Tab.Home); shot("home$suffix", 2_500)
            repeat(2) { swipe(0.8f, 0.3f) }; shot("home-below$suffix"); repeat(3) { swipe(0.3f, 0.9f) }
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

/** «Проверка звука», карточка с причиной и ожидание, пока готовится YouTube */
class CheckShots : Shots() {
    @Test
    fun check() {
        app.getSystemService(AudioManager::class.java).setStreamVolume(AudioManager.STREAM_MUSIC, 7, 0)
        // Ссылку YouTube даст и здесь, а сам звук брать незачем
        Http.gate = { url, _ -> if ("googlevideo" in url.host) throw IOException("в проверке не нужен"); source(url, setOf("похожее с YouTube")) }
        Core.js = FakeJs("Unexpected token '??='")
        Nav.open(Page.SoundCheck); shot("check-bad", 12_000); Nav.back()
        StreamFinder.stand = { id -> YouTubeLinks.reasons[id] = "${YouTubeLinks.NOT_READY} Unexpected token '??='"; null }
        Playback.play(ready, 1, "favorites", "Избранное")
        shot("not-ready", 2_000)
        Nav.isPlayerOpen = true; shot("not-ready-player"); Nav.isPlayerOpen = false
        val stand = SoundStand().apply { isRefused = true }
        StreamFinder.stand = stand::stream
        Playback.play(ready, 3, "favorites", "Избранное")
        shot("refused", 2_000)
        Nav.isPlayerOpen = true; shot("refused-player"); Nav.isPlayerOpen = false
        // Одна песня, и сыграть её нельзя
        StreamFinder.stand = { id -> YouTubeLinks.reasons[id] = "UNPLAYABLE: "; null }
        Playback.play(ready.take(1), 0, "favorites", "Избранное")
        shot("problem", 3_000)
        Nav.isPlayerOpen = true; shot("problem-player"); Nav.isPlayerOpen = false
        Core.js = FakeJs(time = 700)
        StreamFinder.stand = { runBlocking { YouTubeLinks.warmUp(isUrgent = true) }; null }
        Playback.play(ready, 2, "favorites", "Избранное")
        shot("preparing", 3_000)
        Nav.isPlayerOpen = true; shot("preparing-player", 500); Nav.isPlayerOpen = false
        Playback.pause()
        StreamFinder.stand = SoundStand()::stream
        Appearance.current = Appearance.Dark
        Nav.open(Page.SoundCheck); shot("check-running-dark", 1_500); Nav.back()
        Core.js = FakeJs()
        shot("check-left", 500)
        Nav.open(Page.SoundCheck); shot("check-good-dark", 25_000); Nav.back()
        Appearance.current = Appearance.Light
        Core.released = Core.now() + 30 * 86_400_000L
        val network = app.getSystemService(ConnectivityManager::class.java)
        for (callback in shadowOf(network).networkCallbacks.toList()) callback.onLost(network.activeNetwork!!)
        shot("clock")
        Core.released = 0
    }
}

/** Магнитола: экран 1024 × 600, широкий и низкий. Батареи нет — по этому её и узнают */
@Config(qualifiers = "ru-rRU-w1024dp-h600dp-land-mdpi")
class CarShots : Shots() {
    @Suppress("DEPRECATION")
    override fun prepare() = app.sendStickyBroadcast(Intent(Intent.ACTION_BATTERY_CHANGED).putExtra(BatteryManager.EXTRA_PRESENT, false))

    @Test
    fun car() {
        assertTrue("Магнитолу узнали", ThisDevice.isCar)
        app.getSystemService(AudioManager::class.java).setStreamVolume(AudioManager.STREAM_MUSIC, 7, 0)
        Core.js = FakeJs()
        Http.gate = { url, _ -> source(url) }
        Playback.play(ready, 2, "favorites", "Избранное")
        shot("car-home", 2_000)
        assertTrue("Страница почти во всю ширину: ${place("Вход")}", place("Вход").right > 950)
        Nav.isPlayerOpen = true; shot("car-player", 2_000); Nav.isPlayerOpen = false
        Nav.select(Tab.Settings); shot("car-settings")
        Nav.open(Page.SoundCheck); shot("car-check", 25_000)
    }
}

/**
 * Большой экран машины: 1920 × 1080, и для системы каждая точка — целый dp. Без увеличения приложение было мелким столбиком посередине.
 * Сверху часы, снизу климат, а слева поверх приложения — столбик значков машины, до 81-й точки: система о нём не предупреждает
 */
@Config(qualifiers = "ru-rRU-w1920dp-h1080dp-land-mdpi")
class BigCarShots : Shots() {
    override val bars get() = 93 to 96
    private fun look(name: String, after: Long = 1_200, below: Int = 0, under: Set<Int> = emptySet()) { shot(name, after); checkInside(name, 96, below = below, under = under) }

    @Test
    fun big() {
        assertEquals(1.745f, ThisDevice.zoom, 0.001f)
        // Текст LRCLIB «присылает» для той песни, о которой спросили, и той же длины: пока идёт проверка, песни успевают смениться
        Http.gate = { url, _ ->
            fun asked(name: String) = url.queryParameter(name).orEmpty().replace("\\", "\\\\").replace("\"", "\\\"")
            if ("lrclib" !in url.host) source(url) else Http.Answer(200, url.queryParameter("duration")?.let { """{"trackName":"${asked("track_name")}","artistName":"${asked("artist_name")}","duration":$it,"syncedLyrics":"[00:00.00]Первая строка\n[00:30.00]Вторая строка, подлиннее: видно, как она ложится на экран машины\n[00:50.00]Третья строка"}""" } ?: "[]")
        }
        val road = Song.youTube("demo0000099", "Дорога", "Исполнитель", 180)
        Playback.play(ready.take(2) + road + ready.drop(2), 2, "favorites", "Избранное")
        look("big-car-home", 2_000)
        assertTrue("Страница почти во всю ширину: ${place("Вход")}", place("Вход").right > 1_700)
        assertTrue("Вкладки крупные: ${place("Настройки")}", place("Настройки").height > 85)
        Nav.select(Tab.Library); LibraryState.kind = LibraryState.Kind.Favorites; look("big-car-library")
        Nav.open(Page.Mine(Library.playlists.value.last().id)); look("big-car-playlist"); Nav.back()
        Nav.select(Tab.Settings); look("big-car-settings")
        Nav.sheet = Sheet.OfSong(road); look("big-car-menu")
        // Лист — отдельное окно, до него увеличение доходит своим путём
        val menu = nodes(ShadowDialog.getLatestDialog().window!!.decorView).toList()
        fun row(title: String) = menu.first { title in it.words }.boundsInWindow.center.y
        assertEquals("Строки меню крупные", 54 * ThisDevice.zoom, row("В очередь") - row("Играть следующей"), 2f)
        Nav.sheet = null; live(400)
        val page = seen()
        Nav.isPlayerOpen = true; look("big-car-player", 2_000, below = 96, under = page)
        assertTrue("Кнопки плеера крупные: ${place("Следующая песня", page)}", place("Следующая песня", page).height > 95)
        Playback.pause(); Nav.isLyricsOpen = true; look("big-car-lyrics", 6_000, under = page)
        assertTrue("Текст песни на экране: ${words()}", "Первая строка" in words())
        Nav.isLyricsOpen = false; Nav.isPlayerOpen = false; Appearance.current = Appearance.Dark
        Nav.select(Tab.Home); look("big-car-home-dark")
    }
}

/** Длинный низкий экран машины, 1920 × 720: плеер помещается по высоте целиком */
@Config(qualifiers = "ru-rRU-w1920dp-h720dp-land-mdpi")
class LongCarShots : Shots() {
    override val bars get() = 48 to 64

    @Test
    fun long() {
        assertEquals(1.44f, ThisDevice.zoom, 0.001f)
        Http.gate = { url, _ -> source(url) }
        Playback.play(ready, 2, "favorites", "Избранное")
        shot("long-car-home", 2_000); checkInside("Главная", 96)
        val page = seen()
        Nav.isPlayerOpen = true; shot("long-car-player", 2_000); checkInside("Плеер", 96, bars.first, bars.second, page)
        assertEquals("Нижние кнопки плеера не сжаты", 44 * ThisDevice.zoom, place("Скорость", page).height, 1.5f)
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
        // Сообщение не закрывает поле ввода
        Messages.show("Плейлист сохранён"); shot("chat-message", 500)
        Nav.sheet = Sheet.Name("Новый плейлист", "", "Создать") {}; shot("name")
        Nav.sheet = null; live(400)
        Nav.sheet = Sheet.AddTo(songs.take(1)); shot("add-to")
        Nav.sheet = null; live(400)
        Nav.sheet = Sheet.Sleep; shot("sleep")
    }
}

/** Виджет во всех размерах, какие бывают на экране телефона: ничего не обрезано, и система выбирает тот же вид, что и мы для старых Android */
class WidgetShots : Shots() {
    private val sizes = (110..410 step 20).flatMap { width -> (40..320 step 8).map { width to it } }
    private fun drawn(views: RemoteViews, width: Int, height: Int, isBySystem: Boolean = false): View {
        val context = RuntimeEnvironment.getApplication()
        val parent = FrameLayout(context)
        val view = if (!isBySystem) views.apply(context, parent) else RemoteViews::class.java.declaredMethods
            .first { it.name == "apply" && it.parameterTypes.size == 4 && it.parameterTypes[3] == SizeF::class.java }.invoke(views, context, parent, null, SizeF(width.toFloat(), height.toFloat())) as View
        val density = context.resources.displayMetrics.density
        fun exact(size: Int) = View.MeasureSpec.makeMeasureSpec((size * density).toInt(), View.MeasureSpec.EXACTLY)
        view.measure(exact(width), exact(height))
        view.layout(0, 0, view.measuredWidth, view.measuredHeight)
        return view
    }

    private fun parts(view: View): Sequence<View> = sequence { if (view.visibility == View.VISIBLE) { yield(view); if (view is ViewGroup) for (index in 0 until view.childCount) yieldAll(parts(view.getChildAt(index))) } }
    private fun name(view: View) = if (view.id > 0) view.resources.getResourceEntryName(view.id) else view.javaClass.simpleName

    /** Что не поместилось: вылезает за родителя, срезаны строки или значок больше своей кнопки */
    private fun cut(view: View): List<String> = parts(view).filter { it !== view && it.contentDescription?.isEmpty() != true }.mapNotNull { part ->
        val parent = part.parent as View
        when {
            part.left < 0 || part.top < 0 || part.right > parent.width || part.bottom > parent.height -> "${name(part)} вылезает"
            part is TextView && part.text.isNotEmpty() && (part.layout == null || part.layout.height > part.height) -> "${name(part)} срезан"
            part is ImageView && part.scaleType == ImageView.ScaleType.CENTER && part.drawable.intrinsicWidth.let { it > part.width || it > part.height } -> "${name(part)} больше кнопки"
            else -> null
        }
    }.toList()

    @Test
    fun widget() {
        val problems = mutableListOf<String>()
        fun round(about: String) { for ((width, height) in sizes) cut(drawn(PlayerWidget.views(width, height), width, height)).forEach { problems += "$about $width×$height: $it" } }
        fun sheet(file: String, vararg shown: Pair<Int, Int>) {
            val picture = Bitmap.createBitmap(1500, 1760, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(picture).apply { drawColor(0xFF8FA7C4.toInt()) }
            var x = 30f; var y = 30f; var line = 0f
            for ((width, height) in shown) {
                val view = drawn(PlayerWidget.views(width, height), width, height)
                if (x + view.width > picture.width) { x = 30f; y += line + 30; line = 0f }
                canvas.save(); canvas.translate(x, y); view.draw(canvas); canvas.restore()
                x += view.width + 30; line = maxOf(line, view.height.toFloat())
            }
            File("build/screens/$file.png").outputStream().use { picture.compress(Bitmap.CompressFormat.PNG, 100, it) }
        }
        val usual = arrayOf(300 to 48, 344 to 60, 344 to 104, 284 to 104, 304 to 150, 344 to 170, 304 to 184, 380 to 240, 144 to 144, 164 to 176, 150 to 60, 118 to 48)
        shadowOf(AppWidgetManager.getInstance(app)).createWidget(PlayerWidget::class.java, R.layout.widget_card)
        live(500)
        round("пусто")
        sheet("widget-empty", *usual)
        Playback.play(ready, 1, "favorites", "Избранное")
        live(4_000)
        round("песня")
        sheet("widget", *usual)
        val all = PlayerWidget.all()
        for ((width, height) in sizes) if (parts(drawn(PlayerWidget.views(width, height), width, height)).map(::name).toList() != parts(drawn(all, width, height, isBySystem = true)).map(::name).toList())
            problems += "$width×$height: система выбрала другой вид"
        RuntimeEnvironment.setQualifiers("+night")
        sheet("widget-dark", *usual)
        // Крупный текст в настройках телефона
        RuntimeEnvironment.setFontScale(1.3f)
        round("крупный текст")
        sheet("widget-large-text", *usual)
        println("Виджет: размеров ${sizes.size}, не поместилось ${problems.size}")
        problems.take(60).forEach(::println)
        assertTrue(problems.isEmpty())
    }
}
