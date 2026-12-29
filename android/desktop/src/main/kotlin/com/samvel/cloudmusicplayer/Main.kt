package com.samvel.cloudmusicplayer

import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.awt.ComposeWindow
import androidx.compose.ui.graphics.painter.BitmapPainter
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.graphics.toComposeImageBitmap
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Window
import androidx.compose.ui.window.WindowPlacement
import androidx.compose.ui.window.WindowPosition
import androidx.compose.ui.window.WindowState
import androidx.compose.ui.window.application
import coil3.ImageLoader
import coil3.SingletonImageLoader
import coil3.disk.DiskCache
import coil3.disk.directory
import coil3.memory.MemoryCache
import coil3.network.okhttp.OkHttpNetworkFetcherFactory
import coil3.request.crossfade
import com.samvel.cloudmusicplayer.core.Account
import com.samvel.cloudmusicplayer.core.Apple
import com.samvel.cloudmusicplayer.core.Core
import com.samvel.cloudmusicplayer.core.Http
import com.samvel.cloudmusicplayer.core.Library
import com.samvel.cloudmusicplayer.core.OwnJs
import com.samvel.cloudmusicplayer.core.SoundFinder
import com.samvel.cloudmusicplayer.core.YouTubeLinks
import com.samvel.cloudmusicplayer.phone.ComputerFiles
import com.samvel.cloudmusicplayer.phone.ComputerPrefs
import com.samvel.cloudmusicplayer.phone.Connection
import com.samvel.cloudmusicplayer.phone.Journal
import com.samvel.cloudmusicplayer.phone.Machine
import com.samvel.cloudmusicplayer.phone.ThisDevice
import com.samvel.cloudmusicplayer.phone.Windows
import com.samvel.cloudmusicplayer.player.Downloads
import com.samvel.cloudmusicplayer.player.Equalizer
import com.samvel.cloudmusicplayer.player.MediaCard
import com.samvel.cloudmusicplayer.player.Playback
import com.samvel.cloudmusicplayer.player.Volume
import com.samvel.cloudmusicplayer.ui.Charts
import com.samvel.cloudmusicplayer.ui.Colors
import com.samvel.cloudmusicplayer.ui.Finder
import com.samvel.cloudmusicplayer.ui.Keys
import com.samvel.cloudmusicplayer.ui.LibraryState
import com.samvel.cloudmusicplayer.ui.Live
import com.samvel.cloudmusicplayer.ui.Nav
import com.samvel.cloudmusicplayer.ui.Root
import com.samvel.cloudmusicplayer.ui.isNight
import java.awt.AWTEvent
import java.awt.Dimension
import java.awt.GraphicsConfiguration
import java.awt.GraphicsEnvironment
import java.awt.Rectangle
import java.awt.Toolkit
import java.awt.event.WindowEvent
import java.awt.event.WindowFocusListener
import java.io.File
import java.util.Date
import java.util.Locale
import javax.imageio.ImageIO
import javax.swing.SwingUtilities
import kotlin.math.roundToInt
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeoutOrNull

fun main() {
    Thread.setDefaultUncaughtExceptionHandler { thread, error -> Program.broken(thread, error) }
    // Всё, что видят экраны, живёт в потоке окна — как на Android в главном
    SwingUtilities.invokeAndWait { Program.start() }
    application(exitProcessOnExit = false) {
        val state = remember { Program.place() }
        val song = Live.playing.song
        Window({ exitApplication() }, state, title = if (song == null || Live.playing.isLive) "CloudPlayer" else "${song.title} — ${song.artist}", icon = Program.icon, onPreviewKeyEvent = Keys::press) {
            val isNight = isNight()
            LaunchedEffect(Unit) { Program.opened(window) }
            LaunchedEffect(isNight) { Colors(isNight, androidx.compose.ui.graphics.Color.Red).let { Windows.dress(window.windowHandle, isNight, it.card.toArgb(), it.text.toArgb()) } }
            LaunchedEffect(state) { snapshotFlow { listOf(state.placement, state.position, state.size, state.isMinimized) }.collectLatest { delay(500); Program.keep(state) } }
            DisposableEffect(Unit) { onDispose { Program.keep(state) } }
            Root()
        }
    }
    Program.stop()
}

/** Запуск и закрытие программы. У Android то же самое делает `App` */
object Program {
    private lateinit var prefs: ComputerPrefs

    fun start() {
        Core.logger = Journal::add
        Windows.followProxy()
        prefs = ComputerPrefs(Machine.settings)
        Core.prefs = prefs
        Core.files = ComputerFiles(Machine.settings, Machine.cache)
        Core.js = OwnJs()
        Core.released = BuildConfig.RELEASED
        Core.hasOpus = { true }
        Apple.defaultCountry = (Windows.country() ?: Locale.getDefault().country).lowercase(Locale.ROOT).takeIf { it.length == 2 } ?: "us"
        Library.load()
        SoundFinder.load()
        Downloads.load()
        Playback.restore()
        Library.onTasteChanged = { Playback.tasteChanged() }
        Account.me = ThisDevice::describe
        Account.downloads = { Downloads.done.value.map { it.song to it.at } }
        Account.load()
        Account.follow(Downloads.done.flow, Connection.isOnline, isNear) { Playback.state.value.isPlaying }
        // Состояние экранов создаём здесь: появись оно в другом потоке, пока окно рисуется, — программа упадёт
        listOf(Nav, Finder, LibraryState, Charts, Equalizer, Volume)
        Live.start()
        SingletonImageLoader.setSafe { context ->
            ImageLoader.Builder(context)
                .components { add(OkHttpNetworkFetcherFactory(callFactory = { Http.client })) }
                .memoryCache { MemoryCache.Builder().maxSizePercent(context, 0.2).build() }
                .diskCache { DiskCache.Builder().directory(Machine.cache.resolve("covers")).maxSizeBytes(150L shl 20).build() }
                .crossfade(180)
                .build()
        }
        // Программа плеера YouTube готовится пару секунд — начинаем, как только окно открылось
        Playback.scope.launch { delay(1_200); YouTubeLinks.warmUpInBackground() }
    }

    /** Окно перед глазами. Свернули его или полчаса не трогали и музыка молчит — уже нет */
    private val isNear = MutableStateFlow(true)
    private var touched = Machine.clock

    private fun touch() { touched = Machine.clock; isNear.value = true }

    /** Значок окна. Первый — на миг, пока окно открывается, остальные — для каждого места в Windows своего размера */
    val icon by lazy { BitmapPainter(picture(64).toComposeImageBitmap()) }
    private fun picture(size: Int) = javaClass.getResourceAsStream("/icon-$size.png")!!.use(ImageIO::read)

    fun opened(window: ComposeWindow) {
        window.iconImages = listOf(16, 24, 32, 48, 64, 128, 256).map(::picture)
        window.minimumSize = Dimension(620, 520)
        window.addWindowFocusListener(object : WindowFocusListener {
            override fun windowGainedFocus(event: WindowEvent) { touch(); Account.opened() }
            override fun windowLostFocus(event: WindowEvent) { Keys.hover(null) }
        })
        Toolkit.getDefaultToolkit().addAWTEventListener({ touch() }, AWTEvent.MOUSE_EVENT_MASK or AWTEvent.MOUSE_MOTION_EVENT_MASK or AWTEvent.MOUSE_WHEEL_EVENT_MASK or AWTEvent.KEY_EVENT_MASK)
        Playback.scope.launch {
            while (true) {
                delay(10_000)
                isNear.value = !window.isMinimized && (Playback.state.value.isPlaying || Machine.clock - touched < 30 * 60_000)
            }
        }
        MediaCard.open(window.windowHandle)
        Account.opened()
        Downloads.resume()
    }

    // MARK: Окно там же, где его оставили

    private const val WINDOW = "window"

    fun place(): WindowState {
        val saved = Core.prefs.get(WINDOW)?.split(' ')
        val placement = if (saved?.lastOrNull() == "max") WindowPlacement.Maximized else WindowPlacement.Floating
        val screens = GraphicsEnvironment.getLocalGraphicsEnvironment().run { listOf(defaultScreenDevice) + screenDevices }.map { free(it.defaultConfiguration) }
        val at = place(saved?.mapNotNull { it.toFloatOrNull() }.orEmpty(), screens)
            ?: return WindowState(placement, position = WindowPosition(Alignment.Center), size = DpSize(minOf(1240f, screens[0].width * 0.92f).dp, minOf(800f, screens[0].height * 0.92f).dp))
        return WindowState(placement, position = WindowPosition(at.x.dp, at.y.dp), size = DpSize(at.width.dp, at.height.dp))
    }

    /** Экран без панели задач */
    private fun free(screen: GraphicsConfiguration): Rectangle {
        val edges = Toolkit.getDefaultToolkit().getScreenInsets(screen)
        return screen.bounds.run { Rectangle(x + edges.left, y + edges.top, width - edges.left - edges.right, height - edges.top - edges.bottom) }
    }

    /**
     * Где окно было — и так, чтобы сейчас оно помещалось целиком: экран мог стать меньше, а масштаб в Windows — крупнее.
     * Невидимая рамка окна заходит за край экрана на несколько точек, это не считается. null — места нет, или того экрана больше нет
     */
    internal fun place(saved: List<Float>, screens: List<Rectangle>): Rectangle? {
        if (saved.size != 4) return null
        val (x, y, width, height) = saved.map { it.roundToInt() }
        val title = Rectangle(x, y, width, 60)
        val screen = screens.maxBy { it.intersection(title).run { if (isEmpty) 0 else this.width * this.height } }
        if (screen.intersection(title).run { this.width < 120 || this.height < 30 }) return null
        val edge = 10
        val size = Dimension(width.coerceIn(620, maxOf(620, screen.width + edge * 2)), height.coerceIn(520, maxOf(520, screen.height + edge)))
        return Rectangle(
            x.coerceAtMost(screen.x + screen.width + edge - size.width).coerceAtLeast(screen.x - edge),
            y.coerceAtMost(screen.y + screen.height + edge - size.height).coerceAtLeast(screen.y),
            size.width, size.height,
        )
    }

    fun keep(state: WindowState) {
        if (state.isMinimized) return
        val before = Core.prefs.get(WINDOW)?.split(' ').orEmpty()
        val at = state.position
        // Развёрнутое окно помнит, каким было до этого
        if (state.placement != WindowPlacement.Floating) { Core.prefs.put(WINDOW, (before.take(4) + "max").joinToString(" ")); return }
        if (at.isSpecified) Core.prefs.put(WINDOW, listOf(at.x.value, at.y.value, state.size.width.value, state.size.height.value).joinToString(" "))
    }

    // MARK: Закрытие

    fun stop() {
        Playback.close()
        // Поставили ♥ и тут же закрыли программу — он всё равно должен дойти до телефона. Окна уже нет, ждать его никому не нужно
        runBlocking { withTimeoutOrNull(4_000) { Account.send().join() } }
        Library.flush()
        SoundFinder.flush()
        prefs.flush()
        // Файл, который пишут прямо сейчас, допишется: запись держит тот же замок
        synchronized(Core.files) { Runtime.getRuntime().halt(0) }
    }

    /** Ошибка, которой быть не должно: в журнал и в файл рядом с настройками, чтобы её можно было прислать */
    fun broken(thread: Thread, error: Throwable) {
        Core.log("Ошибка в потоке «${thread.name}»: $error")
        runCatching { File(Machine.settings, "errors.txt").apply { if (length() > 200_000) delete() }.appendText("${Date()} · ${BuildConfig.VERSION_NAME} · ${thread.name}\n${error.stackTraceToString()}\n") }
    }
}
