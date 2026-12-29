package com.samvel.cloudmusicplayer

import android.app.NotificationManager
import android.appwidget.AppWidgetHost
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Intent
import android.graphics.Bitmap
import android.os.Build
import android.os.Bundle
import android.os.Debug
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.LinearLayout
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.node.RootForTest
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.core.app.NotificationCompat
import androidx.media3.common.Timeline
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.runner.lifecycle.ActivityLifecycleMonitorRegistry
import androidx.test.runner.lifecycle.Stage
import androidx.test.uiautomator.By
import androidx.test.uiautomator.BySelector
import androidx.test.uiautomator.Configurator
import androidx.test.uiautomator.UiDevice
import androidx.test.uiautomator.Until
import com.samvel.cloudmusicplayer.core.AI
import com.samvel.cloudmusicplayer.core.AIProvider
import com.samvel.cloudmusicplayer.core.Account
import com.samvel.cloudmusicplayer.core.Apple
import com.samvel.cloudmusicplayer.core.Catalog
import com.samvel.cloudmusicplayer.core.Core
import com.samvel.cloudmusicplayer.core.Http
import com.samvel.cloudmusicplayer.core.Item
import com.samvel.cloudmusicplayer.core.JsSession
import com.samvel.cloudmusicplayer.core.Library
import com.samvel.cloudmusicplayer.core.LiveRadio
import com.samvel.cloudmusicplayer.core.LiveStation
import com.samvel.cloudmusicplayer.core.RadioStations
import com.samvel.cloudmusicplayer.core.Song
import com.samvel.cloudmusicplayer.core.StreamFinder
import com.samvel.cloudmusicplayer.core.YouTubeLinks
import com.samvel.cloudmusicplayer.core.get
import com.samvel.cloudmusicplayer.core.str
import com.samvel.cloudmusicplayer.phone.Connection
import com.samvel.cloudmusicplayer.phone.Journal
import com.samvel.cloudmusicplayer.phone.Messages
import com.samvel.cloudmusicplayer.phone.ThisDevice
import com.samvel.cloudmusicplayer.player.Actions
import com.samvel.cloudmusicplayer.player.Downloads
import com.samvel.cloudmusicplayer.player.Playback
import com.samvel.cloudmusicplayer.player.PlayerWidget
import com.samvel.cloudmusicplayer.player.SoundCheck
import com.samvel.cloudmusicplayer.ui.Appearance
import com.samvel.cloudmusicplayer.ui.Finder
import com.samvel.cloudmusicplayer.ui.LibraryState
import com.samvel.cloudmusicplayer.ui.Nav
import com.samvel.cloudmusicplayer.ui.Page
import com.samvel.cloudmusicplayer.ui.Sheet
import com.samvel.cloudmusicplayer.ui.Tab
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.regex.Pattern
import kotlin.concurrent.thread
import kotlin.math.abs
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeoutOrNull
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.FixMethodOrder
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.MethodSorters

/**
 * Проверка на эмуляторе: обходит экраны и снимает их, слушает музыку в приложении и в фоне, радио, скачивание, виджет.
 * Каталоги и поиск — настоящие, звук отдаёт `SoundStand`. Итог — строками «WALK» в журнале телефона
 */
@RunWith(AndroidJUnit4::class)
@FixMethodOrder(MethodSorters.NAME_ASCENDING)
class WalkTest {
    private val tools = InstrumentationRegistry.getInstrumentation()
    private val device = UiDevice.getInstance(tools)
    private var failed = 0

    private fun say(text: String) { Log.i("WALK", text) }
    private fun check(name: String, isGood: Boolean, detail: Any = ""): Boolean {
        say((if (isGood) "OK    " else "НЕТ   ") + name + if ("$detail".isEmpty()) "" else " — $detail")
        if (isGood) return true
        failed += 1
        say("       журнал: " + Journal.text.lines().takeLast(6).joinToString(" | "))
        return false
    }
    /** В главном потоке; если мы уже в нём — сразу */
    private fun <T> main(work: () -> T): T {
        if (Looper.myLooper() == Looper.getMainLooper()) return work()
        var result: Result<T>? = null
        tools.runOnMainSync { result = runCatching(work) }
        return result!!.getOrThrow()
    }
    private fun pause(ms: Long) = SystemClock.sleep(ms)

    private fun wait(seconds: Int, isReady: () -> Boolean): Boolean {
        val end = SystemClock.elapsedRealtime() + seconds * 1000L
        while (SystemClock.elapsedRealtime() < end) { if (isReady()) return true; pause(100) }
        return isReady()
    }

    private fun shell(command: String): String = device.executeShellCommand(command)

    private fun shot(name: String, after: Long = 1_300) {
        pause(after)
        val picture = tools.uiAutomation.takeScreenshot() ?: return say("снимок $name не вышел")
        val width = if (picture.width > picture.height) 900 else 480
        val small = Bitmap.createScaledBitmap(picture.copy(Bitmap.Config.ARGB_8888, false), width, width * picture.height / picture.width, true)
        folder.mkdirs()
        File(folder, "$name.jpg").outputStream().use { small.compress(Bitmap.CompressFormat.JPEG, 80, it) }
    }

    /** Между «нашли» и «нажали» экран мог смениться — тогда ищем заново */
    private fun tap(what: BySelector, seconds: Int = 5): Boolean = wait(seconds) { runCatching { device.findObject(what)?.click() }.getOrNull() != null }

    /** Где на экране кнопка с этой надписью. Если их несколько — самая нижняя: мини-плеер, а не строка списка */
    private fun spot(about: String): Offset? = main {
        fun views(view: View): Sequence<View> = sequence { yield(view); if (view is ViewGroup) for (index in 0 until view.childCount) yieldAll(views(view.getChildAt(index))) }
        fun nodes(node: SemanticsNode): Sequence<SemanticsNode> = sequence { yield(node); for (child in node.children) yieldAll(nodes(child)) }
        fun words(node: SemanticsNode) = node.config.getOrNull(SemanticsProperties.ContentDescription).orEmpty() + node.config.getOrNull(SemanticsProperties.Text).orEmpty().map { it.text }
        activity()?.takeIf { it.hasWindowFocus() }?.window?.decorView?.let(::views).orEmpty().filterIsInstance<RootForTest>().flatMap { nodes(it.semanticsOwner.rootSemanticsNode) }
            .filter { SemanticsActions.OnClick in it.config && about in words(it) }.map { it.boundsInWindow }.filterNot { it.isEmpty }.maxByOrNull { it.top }?.center
    }

    /**
     * Нажатие пальцем: место кнопки говорит само приложение. Поиск снаружи (`tap`) перебирает весь список и на новых Android
     * идёт секундами: подсказка с кнопкой за это время исчезает. Он остаётся для шторки, виджета и чужих окон.
     * Пока экран открывается или кнопка едет, нажатие пропало бы — ждём, чтобы она постояла на месте
     */
    private fun press(about: String, seconds: Int = 5): Boolean {
        var place: Offset? = null
        return wait(seconds) { val before = place; place = spot(about); place != null && place == before } && place!!.run { device.click(x.toInt(), y.toInt()) }
    }

    @Volatile private var isWatching = true

    /** Экран замер дольше секунды — записываем, на чём: человек увидел бы это как зависание */
    private fun watch() = thread(isDaemon = true) {
        val screen = Handler(Looper.getMainLooper())
        while (isWatching) {
            val asked = SystemClock.elapsedRealtime()
            val answer = CountDownLatch(1)
            screen.post(answer::countDown)
            if (!answer.await(1, TimeUnit.SECONDS)) {
                val place = Looper.getMainLooper().thread.stackTrace.take(16).joinToString(" < ") { "${it.className.substringAfterLast('.')}.${it.methodName}" }
                answer.await()
                say("Экран замер на ${SystemClock.elapsedRealtime() - asked} мс: $place")
            }
            pause(300)
        }
    }

    /** Сколько длится кадр. Видеокарты у эмулятора нет, поэтому важны не сами числа, а сравнение экранов между собой */
    private fun frames(name: String) {
        shell("dumpsys gfxinfo ${app.packageName} reset")
        pause(2_000)
        val report = shell("dumpsys gfxinfo ${app.packageName}").lines().map { it.trim() }
        fun line(start: String) = report.firstOrNull { it.startsWith(start) }?.substringAfter(": ") ?: "?"
        say("Кадры, $name: за 2 секунды ${line("Total frames rendered")}, половина быстрее ${line("50th percentile")}, 90% быстрее ${line("90th percentile")}")
    }

    /** Интернет телефона целиком. До Android 9 оболочке это не позволено, а суперпользователю — можно */
    private fun internet(isOn: Boolean) {
        val word = if (isOn) "enable" else "disable"
        for (part in listOf("wifi", "data")) shell((if (Build.VERSION.SDK_INT < 28) "su 0 " else "") + "svc $part $word")
    }

    private fun open() {
        app.startActivity(Intent(app, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        device.wait(Until.hasObject(By.pkg(app.packageName)), 10_000)
    }

    private fun activity(): MainActivity? = main { ActivityLifecycleMonitorRegistry.getInstance().getActivitiesInStage(Stage.RESUMED).filterIsInstance<MainActivity>().firstOrNull() }
    private val state get() = Playback.state.value
    private val position get() = main { Playback.position }
    private fun isSounding(seconds: Int = 12): Boolean = wait(seconds) { state.isPlaying && !state.isLoading && position > 700 }
    /** Сколько эфира прозвучало. У эфира кусками начало списка всё время сдвигается, поэтому считаем от начала связи */
    private val aired get() = main { Playback.player.run { if (currentTimeline.isEmpty) 0 else currentPosition - currentTimeline.getPeriod(currentPeriodIndex, Timeline.Period()).positionInWindowMs } }
    private fun isOnAir(seconds: Int): Boolean {
        if (!wait(seconds) { state.isLive && state.isPlaying && !state.isLoading }) return false
        val before = aired
        return wait(8) { aired - before > 3_000 }
    }
    private fun home() = main { Nav.isPlayerOpen = false; Nav.isLyricsOpen = false; Nav.sheet = null; while (Nav.pages.isNotEmpty()) Nav.back(); Nav.select(Tab.Home) }

    @Before
    fun start() {
        Configurator.getInstance().waitForIdleTimeout = 300
        Journal.isLoud = true
        StreamFinder.stand = stand::stream
        seed()
        open()
        home()
        watch()
    }

    @After
    fun end() {
        isWatching = false
        val surprises = Journal.text.lines().filter { Core.UNEXPECTED in it }
        check("Неожиданных ошибок в журнале нет", surprises.isEmpty(), surprises.joinToString("; "))
        assertEquals("Не прошло проверок", 0, failed)
    }

    /** Медиатека с настоящими песнями из чарта */
    private fun seed() {
        if (songs.isNotEmpty()) return
        Core.prefs.put("askedNotifications", "true")
        Core.prefs.put(Actions.AUTO_DOWNLOAD, "false")
        Core.prefs.put("region", "ru")
        songs = runBlocking { Catalog.chart(Apple.country) }.orEmpty().ifEmpty { List(20) { Song("demo$it", "Песня ${it + 1}", "Исполнитель ${it % 6 + 1}", seconds = 100) } }.take(40)
        say("Android ${Build.VERSION.RELEASE} (${Build.VERSION.SDK_INT}), песен из чарта: ${songs.size}, первая: ${songs[0].title} — ${songs[0].artist}")
        // Каждая часть проверки — новый запуск приложения, а медиатека у них общая
        val isNew = Library.playlists.value.isEmpty()
        if (isNew) main {
            Library.addFavorites(songs.take(14))
            Library.createPlaylist("В дорогу", songs.drop(10).take(12))
            Library.createPlaylist("Для вечера", songs.drop(3).take(8))
            for ((index, song) in songs.take(12).withIndex()) repeat(if (index < 4) 4 else 1) { Library.played(song) }
        }
        runBlocking {
            Catalog.artists("Zivert")?.firstOrNull()?.let { artist = it }
            Catalog.albums("Zivert")?.firstOrNull()?.let { album = it }
        }
        if (isNew) main { artist?.let(Library::toggleFollow); album?.let(Library::toggleAlbum) }
    }

    // MARK: Экраны

    @Test
    fun a_screens() {
        shot("01-home", 4_000)
        val long = app.resources.displayMetrics.run { maxOf(widthPixels, heightPixels) / density }
        say("Экран ${device.displayWidth}×${device.displayHeight}, в длину $long dp, приложение крупнее в ${ThisDevice.zoom}")
        if (long > 1_600) check("Большой экран машины: приложение крупное и почти во всю ширину", ThisDevice.zoom > 1.5f && spot("Вход").let { it != null && it.x > device.displayWidth * 0.85f }, spot("Вход") ?: "кнопки «Вход» не видно")
        frames("главная")
        // У магнитолы экран низкий: радио там ниже, до него листают
        val isLow = device.displayWidth > device.displayHeight
        check("Главная: волна и радио на экране", device.hasObject(By.textContains("Моя волна")) && (isLow || device.hasObject(By.text("Радио"))))
        repeat(2) { device.swipe(device.displayWidth / 2, device.displayHeight * 3 / 4, device.displayWidth / 2, device.displayHeight / 4, 20) }
        shot("02-home-below")
        check("Вкладка «Поиск» нажимается", tap(By.desc("Поиск")) && wait(3) { Nav.tab == Tab.Search })
        shot("03-search")
        main { Finder.submit("Zivert") }
        check("Поиск нашёл песни", wait(25) { !Finder.found.songs.isNullOrEmpty() }, "песен ${Finder.found.songs?.size}, исполнителей ${Finder.found.artists?.size}, альбомов ${Finder.found.albums?.size}")
        check("Поиск YouTube ответил", wait(15) { !Finder.found.videos.isNullOrEmpty() }, "видео ${Finder.found.videos?.size}, плейлистов ${Finder.found.playlists?.size}")
        main { activity()?.currentFocus?.clearFocus() }
        device.pressBack()
        main { Nav.select(Tab.Search) }
        shot("04-results", 2_500)
        artist?.let { main { Nav.open(Page.Artist(it)) }; shot("05-artist", 5_000); main { Nav.back() } }
        album?.let { main { Nav.open(Page.Album(it)) }; shot("06-album", 4_000); main { Nav.back() } }
        main { Nav.select(Tab.Library); LibraryState.kind = LibraryState.Kind.Favorites }
        shot("07-library")
        main { LibraryState.kind = LibraryState.Kind.Playlists }
        shot("08-playlists")
        main { Nav.open(Page.Mine(Library.playlists.value.last().id)) }
        shot("09-playlist")
        main { Nav.back(); Nav.select(Tab.Settings) }
        shot("10-settings")
        main { Nav.open(Page.Equalizer) }
        shot("11-equalizer", 800)
        main { Nav.open(Page.Shortcuts) }
        shot("12-shortcuts", 800)
        // Ответ самого `pressBack` не важен: он говорит лишь, успел ли экран за секунду перерисоваться
        device.pressBack()
        check("«Назад» закрывает страницу", wait(6) { Nav.pages.toList() == listOf(Page.Equalizer) }, "${Nav.tab} ${Nav.pages.toList()}")
        main { Nav.select(Tab.Assistant) }
        shot("13-assistant", 1_000)
        assistant()
    }

    private fun assistant() {
        Core.prefs.put(AIProvider.Gemini.keyName, "проверка")
        AI.stand = { _, _ -> """{"reply":"Собрал спокойные песни из вашего избранного — под вечернюю дорогу.","playlists":[{"name":"Вечерняя дорога","description":"Тихо и без спешки","songs":[1,2,3,4,5,6,7]}],"rest":null,"remember":[{"text":"По вечерам любит спокойное","artist":null,"song":null,"opinion":null}],"forget":[]}""" }
        main { Actions.assistant.send("Собери плейлист для вечерней дороги") }
        val answer = wait(20) { Actions.assistant.messages.value.lastOrNull()?.list?.isResolved == true }
        check("Ассистент собрал плейлист", answer, Actions.assistant.messages.value.lastOrNull()?.let { "${it.text.take(40)}… песен ${it.list?.songs?.size}" } ?: "")
        shot("14-chat", 2_000)
        main { Nav.open(Page.Memory) }
        shot("15-memory", 800)
        AI.stand = null
        Core.prefs.put(AIProvider.Gemini.keyName, null)
        home()
    }

    // MARK: Музыка

    @Test
    fun b_music() {
        val list = songs.take(12)
        main { Nav.select(Tab.Library); LibraryState.kind = LibraryState.Kind.Favorites }
        val started = SystemClock.elapsedRealtime()
        val isOn = check("Нажали на песню — играет", press(Library.favorites.value[0].title) && isSounding(30), "${SystemClock.elapsedRealtime() - started} мс, ${state.song?.title}, ошибка: ${state.problem}")
        // Остальное проверяем в любом случае
        if (!isOn) { main { Playback.play(list, 0, "favorites", "Избранное") }; isSounding(30) }
        val before = position
        pause(3_000)
        check("Время идёт", position - before in 2_300..3_900, "${position - before} мс за 3 секунды")
        check("Длина песни известна", abs(main { Playback.duration } - SoundStand.SECONDS * 1000) < 1500, main { Playback.duration })
        frames("медиатека, играет песня")
        // Мини-плеер — одна большая кнопка с названием песни; в настройках других таких надписей нет
        val title = main { Nav.select(Tab.Settings); state.song!!.title }
        pause(1_000)
        check("Мини-плеер открывает плеер", press(title) && wait(3) { Nav.isPlayerOpen })
        main { Nav.select(Tab.Library); Nav.isPlayerOpen = true }
        shot("20-player", 2_500)
        frames("плеер")
        main { Playback.seek(50_000) }
        check("Перемотка", wait(6) { position in 50_300..58_000 && state.isPlaying }, position)
        val first = state.song
        check("Кнопка «Следующая»", tap(By.desc("Следующая песня")) && wait(4) { state.song != first } && isSounding(), state.song?.title ?: "")
        main { Playback.previous() }
        check("Предыдущая", wait(5) { state.song == first } && isSounding(), state.song?.title ?: "")
        main { Playback.seek((SoundStand.SECONDS - 3) * 1000L) }
        check("Песня кончилась — началась следующая", wait(12) { state.song != first } && isSounding(), state.song?.title ?: "")
        check("Пауза кнопкой", tap(By.desc("Пауза")) && wait(3) { !state.isPlaying })
        // Звук доигрывает то, что уже ушло в колонки: на медленном эмуляторе это доли секунды
        pause(600)
        val stopped = position
        pause(1_200)
        check("На паузе время стоит", abs(position - stopped) < 150, "сдвинулось на ${position - stopped} мс")
        check("Дальше кнопкой", tap(By.desc("Играть")) && isSounding())
        check("♥ в плеере", main { val was = Library.isFavorite(state.song!!); Actions.toggleFavorite(); val now = Library.isFavorite(state.song!!); Actions.toggleFavorite(); was != now })
        check("Подсказка появилась и исчезла сама", Messages.current.value != null && wait(8) { Messages.current.value == null }, Messages.current.value?.text ?: "")
        val order = state.queue.map { it.id }
        main { Playback.toggleShuffle() }
        check("Перемешать: играет та же песня, порядок другой", state.song != null && state.queue.map { it.id } != order && state.isShuffled && state.queue.size == order.size)
        main { Playback.toggleShuffle() }
        check("Вернуть порядок", state.queue.map { it.id } == order)
        main { Playback.changeRepeat(); Playback.changeRepeat(); Playback.seek((SoundStand.SECONDS - 2) * 1000L) }
        val repeated = state.song
        check("Повтор песни", wait(8) { position in 100..8_000 } && state.song == repeated, "${state.repeat} ${state.song?.title}")
        main { Playback.changeRepeat() }
        main { Nav.sheet = Sheet.Queue }
        shot("21-queue", 1_800)
        main { Nav.sheet = null; Nav.sheet = Sheet.OfSong(state.song!!) }
        shot("22-menu", 1_800)
        main { Nav.sheet = null; Nav.isLyricsOpen = true }
        shot("23-lyrics", 6_000)
        main { Nav.isLyricsOpen = false; Nav.isPlayerOpen = false }
        // Плеер ещё уезжает вниз, а на нём такая же кнопка
        wait(5) { spot("Свернуть плеер") == null }
        val bad = state.song!!
        // Всё вместе: на миг песня уже новая, а из очереди старую ещё не убрали
        fun isGone() = state.song != bad && Library.isDisliked(bad) && state.queue.none { it.song.id == bad.id }
        val asked = SystemClock.elapsedRealtime()
        check("👎 в мини-плеере: играет следующая", press("Не нравится") && wait(8, ::isGone), "${state.song?.title}, ${SystemClock.elapsedRealtime() - asked} мс")
        // Сразу: подсказка с кнопкой живёт шесть секунд, а снимок на медленном эмуляторе может идти дольше
        check("«Вернуть» снимает 👎 и возвращает песню", press("Вернуть") && wait(5) { !Library.isDisliked(bad) && state.song == bad }, state.song?.title ?: "")
        // Ещё раз — для снимка. Два 👎 подряд приложение считает двойным нажатием
        pause(1_000)
        press("Не нравится")
        wait(5, ::isGone)
        val message = Messages.current.value
        shot("24-disliked", 500)
        main { message?.action?.invoke(); Messages.hide(message) }
        main { Playback.playNext(listOf(songs[30 % songs.size])) }
        check("«Играть следующей»", state.upcoming.firstOrNull()?.song?.id == songs[30 % songs.size].id)
        main { Appearance.current = Appearance.Dark; home() }
        shot("25-home-dark", 2_500)
        main { Nav.isPlayerOpen = true }
        shot("26-player-dark", 1_500)
        main { Nav.isPlayerOpen = false; Nav.select(Tab.Library) }
        shot("27-library-dark")
        main { Nav.select(Tab.Settings) }
        shot("28-settings-dark")
        main { Appearance.current = Appearance.System; Nav.select(Tab.Home) }
        check("Список доиграет дальше", list.isNotEmpty() && state.queue.size > 5, "в очереди ${state.queue.size}")
    }

    // MARK: Фон, шторка, экран блокировки

    @Test
    fun c_background() {
        main { Playback.play(songs.take(10), 0, "favorites", "Избранное") }
        check("Играет", isSounding(30), state.song?.title ?: state.problem ?: "")
        device.pressHome()
        pause(6_000)
        val before = position
        pause(4_000)
        check("Свернули — музыка идёт", position - before > 3_000 && state.isPlaying, position)
        device.openNotification()
        val isShown = device.wait(Until.hasObject(By.text(state.song!!.title)), 8_000)
        check("Плеер в шторке", isShown == true)
        shot("30-shade", 1_500)
        val current = state.song
        val next = tap(By.desc("Следующая песня"), 2) || tap(By.descContains("Next"), 2) || tap(By.descContains("next"), 1)
        check("«Следующая» из шторки", next && wait(6) { state.song != current }, state.song?.title ?: "")
        val liked = state.song!!
        val was = Library.isFavorite(liked)
        val heart = tap(By.desc(app.getString(if (was) R.string.remove_favorite else R.string.add_favorite)), 4)
        check("♥ из шторки", heart && wait(4) { Library.isFavorite(liked) != was }, "кнопка найдена: $heart")
        val disliked = state.song!!
        val thumb = tap(By.desc(app.getString(R.string.dislike)), 4)
        check("👎 из шторки", thumb && wait(5) { state.song != disliked && Library.isDisliked(disliked) }, "кнопка найдена: $thumb")
        main { Library.undoDislike(disliked) }
        shot("31-shade-after", 1_500)
        device.pressBack()
        device.sleep()
        pause(12_000)
        val dark = position
        pause(3_000)
        check("Экран погас — музыка идёт", state.isPlaying && position != dark, state.song?.title ?: "")
        device.wakeUp()
        shot("32-lock", 1_500)
        shell("wm dismiss-keyguard")
        device.pressHome()
        app.startActivity(MainActivity.openPlayer(app).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        check("Уведомление открывает плеер", wait(6) { Nav.isPlayerOpen })
        main { Playback.pause() }
    }

    // MARK: Радио

    @Test
    fun d_radio() {
        val station = RadioStations.visibleGenres().first { it.id == "rrupop" }
        main { Playback.startRadio(station) }
        val started = SystemClock.elapsedRealtime()
        check("Радио «${station.title}» заиграло", isSounding(60), "${SystemClock.elapsedRealtime() - started} мс, ${state.song?.title} — ${state.song?.artist}, ошибка: ${state.problem}")
        val heard = mutableListOf(state.song)
        var least = 99
        for (step in 1..30) {
            val current = state.entry?.id
            main { Playback.next() }
            if (!wait(25) { state.entry?.id != current && state.isPlaying && !state.isLoading }) { check("Песня $step после «Следующая»", false, "${state.waiting} ${state.problem}"); break }
            heard += state.song
            least = minOf(least, state.upcoming.size)
            pause(350)
        }
        check("Тридцать песен подряд без остановки", heard.size == 31, "разных ${heard.mapNotNull { it?.id }.toSet().size}, впереди всегда хотя бы $least")
        say("Звучало: " + heard.joinToString("; ") { "${it?.artist} — ${it?.title}" })
        main { Nav.isPlayerOpen = true }
        shot("40-radio", 2_000)
        main { Nav.isPlayerOpen = false; Playback.startWave() }
        check("«Моя волна» заиграла", wait(60) { state.context == "wave" && state.isPlaying && !state.isLoading }, "${state.song?.artist} — ${state.song?.title}, впереди ${state.upcoming.size}, ${state.problem}")
        shot("41-wave", 2_000)
        main { Playback.playLive(LiveStation("pieces", "Эфир кусками", stand.pieces)) }
        check("Эфир кусками по списку (HLS) играет", isOnAir(25) && wait(20) { aired > 14_000 }, "$aired мс, ${state.problem}")
        val stations = runBlocking { LiveRadio.stations(LiveRadio.genres("ru").first()) }
        check("Каталог радиостанций ответил", !stations.isNullOrEmpty(), "станций ${stations?.size}")
        if (stations.isNullOrEmpty()) return
        // Одна станция может молчать — это не поломка приложения, поэтому пробуем до трёх каждого вида
        val (pieces, whole) = stations.partition { it.isHls }
        for ((kind, list) in listOf("кусками (HLS)" to pieces, "сплошным потоком" to whole)) {
            val tried = list.take(3).map { station -> main { Playback.playLive(station, stations) }; station to isOnAir(20) }
            say("Станции $kind: ${list.size}. " + tried.joinToString("; ") { (station, isOn) -> "${station.name} ${if (isOn) "играет" else "молчит"}" })
            if (list.isNotEmpty()) check("Настоящая станция $kind играет", tried.any { it.second }, "${state.station?.name}, песня: ${state.air}, ${state.problem}")
        }
        main { Nav.isPlayerOpen = true }
        shot("42-live", 2_000)
        main { Playback.pause(); Playback.closeProblem() }
    }

    // MARK: Скачивание и жизнь без интернета

    @Test
    fun e_downloads() {
        val chosen = songs.drop(20).take(4)
        main { Downloads.add(chosen); Nav.select(Tab.Library); LibraryState.kind = LibraryState.Kind.Downloaded }
        shot("50-downloading", 300)
        check("Четыре песни скачались", wait(90) { chosen.all { Downloads.find(it) != null } }, "готово ${chosen.count { Downloads.find(it) != null }}, ошибки: ${Downloads.loading.value.mapNotNull { it.problem }}")
        shot("51-downloaded")
        val file = Downloads.find(chosen[0])
        check("Файл целый", file?.bytes == SoundStand.SIZE, "${file?.bytes} из ${SoundStand.SIZE}")
        internet(false)
        stand.isOffline = true
        check("Приложение видит, что сети нет", wait(15) { !Connection.isOnline.value })
        main { Playback.play(chosen, 0, "downloaded", "Скачанное") }
        check("Скачанное играет без сети", isSounding(10), state.problem ?: state.song?.title ?: "")
        shot("52-offline")
        main { Playback.play(songs.drop(32).take(3), 0, "favorites", "Избранное") }
        check("Песни нет на телефоне — ждёт сеть", wait(20) { state.waiting != null || state.problem != null }, "${state.waiting} ${state.problem}")
        stand.isOffline = false
        internet(true)
        check("Сеть вернулась — заиграло само", isSounding(60), "${state.waiting} ${state.problem} ${state.song?.title}")
        main { Playback.pause(); Downloads.delete(chosen) }
        check("Удаление", wait(5) { chosen.all { Downloads.find(it) == null } })
        // ♥ песне, которая только что прозвучала: она берётся из памяти за миг, и служба скачивания не успевает даже начаться
        Core.prefs.put(Actions.AUTO_DOWNLOAD, "true")
        val heard = songs.last()
        main { Playback.play(listOf(heard), 0, "favorites", "Избранное") }
        check("Прозвучавшая песня целиком в памяти", isSounding(30) && wait(30) { Downloads.isReady(heard) }, state.problem ?: "")
        var quick = 0
        repeat(6) {
            main { Actions.toggleFavorite(heard) }
            if (wait(10) { Downloads.find(heard) != null }) quick += 1
            main { Actions.toggleFavorite(heard); Downloads.delete(listOf(heard)) }
            pause(1_500)
        }
        Core.prefs.put(Actions.AUTO_DOWNLOAD, "false")
        main { Playback.pause() }
        check("♥ шесть раз подряд — каждый раз скачалась, приложение живо", quick == 6, quick)
    }

    // MARK: Ссылки, поворот, крупный текст, виджет

    @Test
    fun f_links() {
        fun share(text: String) = app.startActivity(Intent(Intent.ACTION_SEND).setClass(app, MainActivity::class.java).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        share("Смотри https://youtu.be/dQw4w9WgXcQ?si=abc")
        val isOpen = wait(20) { Finder.link is Finder.Link.OfSong }
        // Серверу GitHub YouTube порой отказывает: это его защита, а не наша поломка
        val refusal = Journal.text.lines().lastOrNull { "YouTube: " in it && "HTTP 403" in it }
        if (!isOpen && refusal != null) say("«Поделиться» из YouTube: YouTube серверу отказал — $refusal")
        else check("«Поделиться» из YouTube открывает песню", isOpen, (Finder.link as? Finder.Link.OfSong)?.song?.let { "${it.artist} — ${it.title}" } ?: "${Finder.link}")
        shot("60-link", 2_500)
        share("I used Shazam to discover bad guy by Billie Eilish. https://www.shazam.com/song/1450695739/bad-guy")
        check("«Поделиться» из Shazam открывает песню", wait(25) { (Finder.link as? Finder.Link.OfSong)?.song?.title == "bad guy" }, (Finder.link as? Finder.Link.OfSong)?.song?.let { "${it.artist} — ${it.title}" } ?: (Finder.link as? Finder.Link.Problem)?.text ?: "${Finder.link}")
        shot("61-shazam", 2_000)
        main { Finder.type("") }
        home()
    }

    @Test
    fun g_shapes() {
        main { Playback.play(songs.take(10), 0, "favorites", "Избранное") }
        isSounding(20)
        shell("settings put system font_scale 1.3")
        shot("70-large-text-home", 3_000)
        main { Nav.isPlayerOpen = true }
        shot("71-large-text-player", 1_500)
        shell("settings put system font_scale 1.0")
        // На Android 14 эмулятор такой поворот пропускал, и снимки «лёжа» были снимками стоя: тогда поворачиваем через настройки телефона
        fun isWide() = device.displayWidth > device.displayHeight
        device.setOrientationLeft()
        if (!wait(8, ::isWide)) { shell("settings put system accelerometer_rotation 0"); shell("settings put system user_rotation 1") }
        check("Телефон лежит на боку", wait(8, ::isWide), "${device.displayWidth}×${device.displayHeight}")
        shot("72-wide-player", 3_000)
        main { Nav.isPlayerOpen = false }
        shot("73-wide-home", 1_500)
        shell("settings put system user_rotation 0")
        device.setOrientationNatural()
        device.unfreezeRotation()
        pause(1_500)
        check("Поворот не сбил музыку", state.isPlaying)
    }

    @Test
    fun h_widget() {
        shell("appwidget grantbind --package ${app.packageName} --user 0")
        val activity = activity() ?: run { check("Экран открыт", false); return }
        val host = AppWidgetHost(app, 77)
        val manager = AppWidgetManager.getInstance(app)
        val scale = app.resources.displayMetrics.density
        main { Playback.play(songs.take(10), 0, "favorites", "Избранное") }
        isSounding(20)
        val views = main {
            val board = LinearLayout(activity).apply { orientation = LinearLayout.VERTICAL; setBackgroundColor(0xFF8FA7C4.toInt()); setPadding(40, 160, 40, 40) }
            for ((width, height) in listOf(300 to 60, 160 to 160, 320 to 120, 320 to 200)) {
                val id = host.allocateAppWidgetId()
                val options = Bundle().apply {
                    putInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, width); putInt(AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH, width)
                    putInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, height); putInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, height)
                }
                if (!manager.bindAppWidgetIdIfAllowed(id, ComponentName(app, PlayerWidget::class.java), options)) { say("виджет привязать не дали"); continue }
                val view = host.createView(activity, id, manager.getAppWidgetInfo(id))
                view.setAppWidget(id, manager.getAppWidgetInfo(id))
                board.addView(view, LinearLayout.LayoutParams((width * scale).toInt(), (height * scale).toInt()).apply { bottomMargin = 30 })
            }
            host.startListening()
            activity.addContentView(board, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
            PlayerWidget.refresh()
            board
        }
        shot("80-widget", 4_000)
        check("Виджет показывает песню", device.hasObject(By.text(state.song!!.title)), "видов ${main { views.childCount }}")
        check("«Следующая» на виджете", tap(By.res(app.packageName, "next")) && wait(8) { state.song?.id == songs[1].id } && isSounding(20), state.song?.title ?: "")
        // Здесь Android 14 считал плеер закрытым и через миг останавливал музыку
        pause(4_000)
        check("«Следующая» на виджете: музыка не встала", state.isPlaying && state.song?.id == songs[1].id, state.song?.title ?: "")
        check("Пауза на виджете", state.isPlaying && tap(By.res(app.packageName, "toggle")) && wait(8) { !state.isPlaying })
        shot("81-widget-paused", 1_500)
        check("Играть на виджете", !state.isPlaying && tap(By.res(app.packageName, "toggle")) && wait(8) { state.isPlaying } && isSounding(20))
        pause(4_000)
        check("Играть на виджете: музыка не встала", state.isPlaying && state.song?.id == songs[1].id, state.song?.title ?: "")
        checkDismissal()
        main { host.stopListening(); host.deleteHost(); (views.parent as ViewGroup).removeView(views); Playback.pause() }
    }

    /**
     * Почему «Подбираю музыку…» — тоже уведомление плеера. Ставим на его место простое и тут же возвращаем настоящее:
     * Android 14 после этого останавливает музыку. Ничего не проверяет, только записывает, как ведёт себя эта система
     */
    private fun checkDismissal() {
        val plain = NotificationCompat.Builder(app, "player").setSmallIcon(R.drawable.ic_status).setContentTitle("Простое уведомление").setSilent(true).build()
        app.getSystemService(NotificationManager::class.java).notify(1001, plain)
        // Сердечко в шторке меняется — плеер показывает своё уведомление заново
        main { Actions.toggleFavorite() }
        pause(4_000)
        say("Простое уведомление на месте плеера: музыка ${if (state.isPlaying) "играет дальше" else "встала"}; журнал: ${Journal.text.lines().takeLast(3).joinToString(" | ")}")
        main { Actions.toggleFavorite() }
    }

    // MARK: Настоящий YouTube

    private fun prepare(name: String) {
        val started = SystemClock.elapsedRealtime()
        runBlocking { YouTubeLinks.warmUp(isUrgent = true) }
        val memory = Debug.MemoryInfo().also(Debug::getMemoryInfo).totalPss / 1024
        val text = "${SystemClock.elapsedRealtime() - started} мс, память приложения $memory МБ, ${YouTubeLinks.problem ?: "готова"}"
        if (isRefused(YouTubeLinks.problem.orEmpty())) say("$name: YouTube программу не дал — $text") else check(name, YouTubeLinks.isReady, text)
    }

    /** Серверу GitHub YouTube может не отдать и саму программу: это его защита, а не наша поломка */
    private fun isRefused(problem: String) = listOf(YouTubeLinks.OFFLINE, "не открылась", "не скачалась").any { it in problem }

    /** Программа плеера YouTube должна заработать на любом Android: JavaScript у приложения свой. Сам звук серверам GitHub обычно не дают — это не поломка */
    @Test
    fun i_youtube() {
        StreamFinder.stand = null
        prepare("Программа плеера YouTube готова")
        for (id in listOf("dQw4w9WgXcQ", "kJQP7kiw5Fk", "9bZkp7q19f0")) {
            val at = SystemClock.elapsedRealtime()
            val stream = runBlocking { StreamFinder.stream(id) }
            say("Ссылка на звук $id: " + (stream?.let { "есть, ${it.mime}, ${it.length} байт" } ?: "нет — ${YouTubeLinks.reasons[id]}") + ", ${SystemClock.elapsedRealtime() - at} мс")
            if (stream != null) {
                main { Playback.play(listOf(Song.youTube(id, "Проверка", "YouTube", stream.seconds ?: 0))) }
                check("Настоящий звук YouTube играет", isSounding(20), "${state.problem}")
                YouTubeLinks.releaseMemory()
                // Саму песню YouTube серверу может и не дать — важно, что программа вернулась с диска
                val next = runBlocking { StreamFinder.stream("fJ9rUzIMcZQ") }
                check("Программу выгрузили из памяти — вернулась сама", YouTubeLinks.isReady, "ссылка на следующую песню: ${if (next != null) "есть" else YouTubeLinks.reasons["fJ9rUzIMcZQ"]}")
                break
            }
        }
        main { Playback.pause() }
        // Запасной путь: однажды YouTube поменяет программу сильнее обычного, и она пойдёт в разбор целиком
        YouTubeLinks.releaseMemory()
        Core.files.delete("YouTubeProgram.json", cache = true)
        YouTubeLinks.isThorough = true
        prepare("Программа плеера разобрана целиком")
        YouTubeLinks.isThorough = false
        say("Журнал приложения:\n" + Journal.text.lines().takeLast(120).joinToString("\n"))
    }

    /** Свой JavaScript: текст доходит без потерь, зависший прерывается, закрытый не роняет приложение */
    @Test
    fun j_memory() {
        fun ask(session: JsSession, code: String = "String(40 + 2)") = runBlocking { withTimeoutOrNull(15_000) { runCatching { session.eval(code) } } }
        val session = runBlocking { Core.js!!.open() }
        check("JavaScript отвечает", ask(session)?.getOrNull() == "42")
        val text = "Привет «ёж» 🎵 \\ Ընկեր \u2028 " + "я".repeat(300_000)
        runBlocking { session.set("текст", text) }
        check("Текст доходит без потерь", ask(session, "globalThis['текст']")?.getOrNull() == text)
        val problem = ask(session, "нетТакого.поля")?.exceptionOrNull()
        check("Ошибка JavaScript — обычная ошибка", problem is Exception, "$problem")
        check("Бесконечная вложенность не роняет приложение", ask(session, "(function f() { return f() + 1 })()")?.isFailure == true)
        check("Зависший прерывается", runBlocking { withTimeoutOrNull(500) { session.eval("for (;;) {}") } } == null && ask(session)?.getOrNull() == "42")
        session.close()
        check("Закрытый отвечает ошибкой", ask(session)?.isFailure == true)
        check("Открылся заново", ask(runBlocking { Core.js!!.open() })?.getOrNull() == "42")
    }

    /** «Проверка звука» — та самая, что покажет причину на магнитоле. На серверах GitHub песню даёт стенд, остальное настоящее */
    @Test
    fun k_check() {
        main { Nav.select(Tab.Settings); Nav.open(Page.SoundCheck) }
        val isDone = wait(120) { SoundCheck.report.value.verdict != null }
        shot("85-check", 500)
        val report = SoundCheck.report.value
        val text = report.steps.joinToString("; ") { "${it.title}: ${it.state} ${it.about}" } + "; ${report.verdict}"
        if (isDone && !YouTubeLinks.isReady && isRefused(report.steps[2].about)) say("Проверка звука: YouTube программу не дал — $text") else check("Проверка звука дошла до конца", isDone && report.isGood, text)
        home()
    }

    /** Вход и общие песни. Сервер запущен на компьютере с эмулятором, второе устройство — запросы прямо к нему */
    @Test
    fun l_account() {
        val address = "http://10.0.2.2:8790"
        if (runBlocking { Http.get("$address/") }.status != 200) return say("Сервер аккаунтов не запущен — вход не проверен")
        fun ask(request: String, body: String = "{}", token: String? = null) =
            runBlocking { Http.post("$address/api/v1/$request", body, if (token != null) mapOf("Authorization" to "Bearer $token") else emptyMap()) }.json
        Account.server = address
        val own = Library.favorites.value.size
        main { Nav.select(Tab.Settings); Nav.open(Page.Account) }
        shot("90-account")
        press("Создать аккаунт")
        pause(500)
        device.findObjects(By.clazz("android.widget.EditText")).zip(listOf("walk ${SystemClock.elapsedRealtime()}", "очень тайный пароль")).forEach { (field, text) -> field.text = text }
        pause(500)
        check("Аккаунт создан", press("Создать аккаунт") && wait(20) { Account.isIn }, device.findObjects(By.clazz("android.widget.EditText")).size)
        check("Первая сверка прошла", wait(20) { Account.state.value.at > 0 && !Account.state.value.isBusy }, "${Account.state.value.problem}")
        shot("91-account-in")

        val asked = ask("link/start", """{"device":{"name":"Другое устройство","kind":"car","key":"walk"}}""")
        val claim = """{"code":"${asked["code"].str}","secret":"${asked["secret"].str}"}"""
        shell("am start -a android.intent.action.VIEW -d cloudplayer-link://connect?code=${asked["code"].str}")
        check("Ссылка с кодом спрашивает, подключать ли", wait(20) { spot("Подключить") != null })
        shot("92-account-ask", 500)
        press("Подключить")
        var token: String? = null
        check("Другое устройство вошло", wait(20) { token = ask("link/claim", claim)["token"].str; token != null })
        val change = """{"favorites":{"add":[{"video":"dQw4w9WgXcQ","title":"Песня с другого устройства","artist":"Проверка","seconds":213,"at":${System.currentTimeMillis()}}]}}"""
        ask("sync", """{"have":"","now":${System.currentTimeMillis()},"changes":$change}""", token)
        main { Nav.back(); Account.syncSoon() }
        check("♥ с другого устройства пришёл", wait(20) { Library.favorites.value.size == own + 1 }, "было $own, стало ${Library.favorites.value.size}")
        shot("93-account-devices")

        runBlocking { Account.signOut(keeps = true) }
        // На широком экране код виден сразу
        if (device.displayWidth < device.displayHeight) press("Войти по коду")
        val shown = Pattern.compile("\\d{4}\\u00A0\\d{4}")
        check("Код для входа на экране", wait(20) { device.hasObject(By.text(shown)) })
        shot("94-account-code", 500)
        val digits = device.findObject(By.text(shown))?.text.orEmpty().filter(Char::isDigit)
        ask("link/confirm", """{"code":"$digits"}""", token)
        check("Вошли по коду", wait(20) { Account.isIn && Account.state.value.at > 0 })
        check("Песни не раздвоились", Library.favorites.value.size == own + 1, Library.favorites.value.size)
        val problem = runBlocking { Account.delete(keeps = true) }
        check("Аккаунт удалён", problem == null && !Account.isIn, "$problem")
        main { Library.favorites.value.firstOrNull { it.title == "Песня с другого устройства" }?.let(Library::toggleFavorite) }
        Account.server = Account.SERVER
        home()
    }

    private companion object {
        val stand = SoundStand()
        var songs: List<Song> = emptyList()
        var artist: Item? = null
        var album: Item? = null
        val folder: File get() = File(app.getExternalFilesDir(null), "walk")
    }
}
