package com.samvel.cloudmusicplayer

import android.app.Application
import android.app.Notification
import android.app.Service
import android.net.ConnectivityManager
import android.os.Looper
import com.samvel.cloudmusicplayer.core.Core
import com.samvel.cloudmusicplayer.core.Library
import com.samvel.cloudmusicplayer.core.LiveStation
import com.samvel.cloudmusicplayer.core.RadioStations
import com.samvel.cloudmusicplayer.core.Song
import com.samvel.cloudmusicplayer.core.SoundFinder
import com.samvel.cloudmusicplayer.core.StreamFinder
import com.samvel.cloudmusicplayer.core.YouTube
import com.samvel.cloudmusicplayer.core.key
import com.samvel.cloudmusicplayer.phone.Connection
import com.samvel.cloudmusicplayer.phone.Journal
import com.samvel.cloudmusicplayer.player.Actions
import com.samvel.cloudmusicplayer.player.DownloadService
import com.samvel.cloudmusicplayer.player.Downloads
import com.samvel.cloudmusicplayer.player.Playback
import com.samvel.cloudmusicplayer.player.PlaybackService
import com.samvel.cloudmusicplayer.player.Repeat
import com.samvel.cloudmusicplayer.player.SleepTimer
import com.samvel.cloudmusicplayer.player.Waiting
import java.time.Duration
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements
import org.robolectric.shadows.ShadowService

/**
 * Плеер без эмулятора: настоящий ExoPlayer играет мелодии `SoundStand`, время двигаем сами. Радио берёт песни из настоящих каталогов.
 * `./gradlew :app:testDebugUnitTest --tests '*PlayerTest'`
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
abstract class PlayerTest {
    protected val stand = SoundStand()
    private var failed = 0
    protected val songs = List(8) { Song.youTube("demo%07d".format(it), "Песня ${it + 1}", "Исполнитель ${it + 1}", SoundStand.SECONDS) }
    protected val state get() = Playback.state.value
    protected val now get() = "${state.song?.title}, ${Playback.position / 1000} с, ${if (state.isPlaying) "играет" else "стоит"}${if (state.isLoading) ", грузится" else ""}${state.waiting?.let { ", ждёт $it" } ?: ""}${state.problem?.let { ", $it" } ?: ""}"

    /** Песни, которых в памяти телефона ещё нет: их надо загружать. `word` — четыре буквы */
    protected fun fresh(word: String) = List(4) { Song.youTube("$word%07d".format(it), "$word ${it + 1}", "Исполнитель", SoundStand.SECONDS) }

    protected fun check(name: String, isGood: Boolean, detail: Any = now) {
        println((if (isGood) "OK    " else "НЕТ   ") + name + " — $detail")
        if (isGood) return
        failed += 1
        println(Journal.text.lines().takeLast(8).joinToString("\n") { "         $it" })
    }

    /** Время в приложении идёт, пока мы его двигаем; `rest` — сколько каждые 50 мс даём поработать звуку и сети: с настоящими каталогами нужно больше */
    protected fun live(seconds: Double, rest: Long = 4, isReady: () -> Boolean = { false }): Boolean {
        repeat((seconds * 20).toInt()) { if (isReady()) return true; everyMoment(); shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(50)); Thread.sleep(rest) }
        return isReady()
    }

    protected open fun everyMoment() = Unit
    protected fun isSounding(seconds: Double = 15.0): Boolean { val from = Playback.position; return live(seconds) { state.isPlaying && !state.isLoading && Playback.position > from + 500 } }

    protected fun online(isOnline: Boolean) {
        // Первое обращение подписывает приложение на новости о связи
        Connection.isOnline.value
        val manager = app.getSystemService(ConnectivityManager::class.java)
        val network = manager.activeNetwork ?: return
        for (callback in shadowOf(manager).networkCallbacks.toList()) if (isOnline) callback.onAvailable(network) else callback.onLost(network)
    }

    @Before
    fun start() {
        StreamFinder.stand = stand::stream
        // Тот же YouTube по другому адресу: из песочницы, где пишется приложение, открыт только он
        YouTube.host = "youtubei.googleapis.com"
        Core.prefs.put(Actions.AUTO_DOWNLOAD, "false")
        Core.prefs.put("region", "ru")
        Core.prefs.put("musicSearchUnavailableUntil", (Core.now() + 3600_000).toString())
        online(true)
    }

    protected fun end() {
        val surprises = Journal.text.lines().filter { Core.UNEXPECTED in it }
        check("Неожиданных ошибок в журнале нет", surprises.isEmpty(), surprises.joinToString("; "))
        assertEquals("Не прошло проверок", 0, failed)
    }
}

class QueueTest : PlayerTest() {
    @Test
    fun queue() {
        Playback.play(songs, 2, "album:1", "Альбом")
        check("Песня играет", isSounding() && state.song == songs[2])
        Playback.next()
        check("Следующая", isSounding() && state.song == songs[3])
        Playback.seek(1_000)
        Playback.previous()
        check("Назад в начале песни — прошлая", isSounding() && state.song == songs[2])
        Playback.seek(50_000)
        Playback.previous()
        check("Назад посреди песни — она же с начала", state.song == songs[2] && Playback.position < 1_000)

        val twice = listOf(songs[0], songs[1], songs[0], songs[2])
        Playback.play(twice, 2)
        check("Песня стоит в списке дважды — играет та, на которую нажали", isSounding() && state.index == 2 && state.upcoming.map { it.song } == listOf(songs[2]))

        Playback.play(songs, 0)
        isSounding()
        Playback.playNext(listOf(songs[6]))
        check("«Сыграть следующей»", state.upcoming.first().song == songs[6] && state.queue.size == 9)
        Actions.dislike(songs[0])
        check("👎 — играет следующая, песня ушла из очереди", isSounding() && state.song == songs[6] && state.queue.none { it.song == songs[0] })
        Playback.play(songs, 0)
        check("Песню с 👎 включили сами — играет", isSounding() && state.song == songs[0])
        Library.undoDislike(songs[0])

        // Обрыв посреди песни: продолжаем её же, а не следующую
        val road = fresh("road")
        stand.limit = SoundStand.SIZE / 2
        Playback.play(road, 0)
        check("Связь пропала посреди песни — ждём на ней же", live(60.0) { state.waiting == Waiting.Network } && state.song == road[0] && Playback.position > 10_000)
        val place = Playback.position
        stand.limit = Long.MAX_VALUE
        check("Связь вернулась — та же песня с того же места", live(30.0) { state.song == road[0] && state.isPlaying && !state.isLoading && Playback.position > place + 500 })

        // Въехали в тоннель, песня не догрузилась, нажали паузу и убрали телефон. Связь вернулась — молчим, пока не нажмут «Играть»
        val tunnel = fresh("dark")
        stand.isBroken = true
        Playback.play(tunnel, 1)
        live(0.3)
        Playback.pause()
        live(25.0)
        stand.isBroken = false
        check("Пауза, пока песня грузилась, — сама музыка не включится", !live(40.0) { state.isPlaying } && state.problem == null && state.song == tunnel[1])
        Playback.toggle()
        check("«Играть» — та же песня", isSounding() && state.song == tunnel[1])
        Playback.pause()
        val (undo, _) = Playback.dislike(tunnel[1])
        val isNext = state.song == tunnel[2]
        undo()
        check("👎 и «Вернуть» на паузе — песня на месте, музыка молчит", isNext && !live(3.0) { state.isPlaying } && state.song == tunnel[1])
        Playback.play(songs.drop(3), 0)
        isSounding()

        // Очередь переживает перезапуск
        live(3.0)
        val saved = Core.files.read("Queue.json").orEmpty()
        check("Очередь сохранена", songs[3].title in saved && songs[7].title in saved, "${saved.length} знаков")
        end()
    }
}

class SleepTest : PlayerTest() {
    @Test
    fun sleep() {
        Playback.play(songs, 0)
        isSounding()
        SleepTimer.setAfterSong()
        Playback.seek(97_000)
        check("Таймер «после этой песни»", live(12.0) { !state.isPlaying } && SleepTimer.until.value == null && state.song == songs[1])

        Playback.play(songs, 0)
        isSounding()
        Playback.changeRepeat(); Playback.changeRepeat()
        SleepTimer.setAfterSong()
        Playback.seek(97_000)
        check("То же, когда песня на повторе", state.repeat == Repeat.One && live(12.0) { !state.isPlaying } && SleepTimer.until.value == null)
        Playback.changeRepeat()

        Playback.play(songs, 7)
        isSounding()
        SleepTimer.setAfterSong()
        Playback.seek(97_000)
        check("То же на последней песне", live(12.0) { !state.isPlaying } && SleepTimer.until.value == null)

        Playback.play(songs, 0)
        isSounding()
        SleepTimer.set(1)
        check("Таймер на минуту", live(75.0) { !state.isPlaying } && SleepTimer.until.value == null && Playback.player.volume == 1f)

        Playback.toggle()
        SleepTimer.set(1)
        live(2.0)
        Playback.pause()
        live(200.0)
        Playback.toggle()
        check("Таймер вышел на паузе — музыку не глушит", isSounding() && !live(5.0) { !state.isPlaying })
        end()
    }
}

class AirTest : PlayerTest() {
    @Test
    fun air() {
        val stations = listOf(LiveStation("1", "Первая", stand.live), LiveStation("2", "Вторая", stand.live + "2"))
        Playback.playLive(stations[0], stations)
        check("Эфир играет", isSounding() && state.isLive)
        stand.isBroken = true
        check("Эфир оборвался — на соседнюю станцию не ушёл", live(130.0) { state.waiting == Waiting.Network || state.problem != null } && state.station == stations[0])
        stand.isBroken = false
        check("И подключился снова сам", live(30.0) { state.isPlaying && !state.isLoading && Playback.position in 500..90_000 } && state.station == stations[0])
        Playback.next()
        check("«Вперёд» — соседняя станция", isSounding() && state.station == stations[1])
        stand.isBroken = true
        Playback.playLive(stations[0])
        check("Станция молчит — плеер сдаётся и говорит об этом", live(60.0) { state.problem != null } && !state.isPlaying)
        // Въехали в тоннель: пробуем снова, только когда связь вернётся
        stand.isBroken = false
        Playback.playLive(stations[0])
        isSounding()
        stand.isBroken = true
        online(false)
        check("Связь пропала — ждём", live(130.0) { state.waiting == Waiting.Network } && !live(60.0) && state.problem == null)
        stand.isBroken = false
        online(true)
        check("Связь вернулась — эфир снова играет", live(20.0) { state.isPlaying && !state.isLoading && Playback.position in 500..90_000 })
        // Звук HLS здесь раскодировать нечем (это проверяет эмулятор), но куски эфира плеер попросить обязан
        Playback.playLive(LiveStation("3", "Кусками", stand.pieces))
        check("Эфир кусками (HLS): плеер понял список и просит куски", live(15.0, rest = 20) { stand.asked.any { it.endsWith(".aac") } }, stand.asked.filter { "pieces" in it })
        stand.asked.clear()
        Playback.playLive(LiveStation("4", "Кусками, но по адресу не видно", stand.pieces.replace("index.m3u8", "radio?list=.m3u8"), isHls = true))
        check("О том же говорит каталог, а не адрес", live(15.0, rest = 20) { stand.asked.any { it.endsWith(".aac") } }, stand.asked.toList())
        // Очередь сохраняется не сразу
        live(2.0)
        Playback.pause()
        Playback.restore()
        stand.asked.clear()
        Playback.toggle()
        check("Приложение открыли заново — тот же эфир", live(15.0, rest = 20) { stand.asked.any { it.endsWith(".aac") } } && state.isLive, stand.asked.toList())
        Playback.playLive(LiveStation("5", "Незнакомый вид потока", stand.live + ".mpd"))
        check("Незнакомый вид потока приложение не закрывает", isSounding() && state.isLive)
        end()
    }
}

/** Скачивание и его служба: её создаёт система, поэтому здесь за систему — мы */
class DownloadTest : PlayerTest() {
    @Test
    fun download() {
        Core.prefs.put(Actions.AUTO_DOWNLOAD, "true")
        Playback.play(songs, 0)
        check("Песня прозвучала — она целиком в памяти", isSounding() && live(20.0, rest = 20) { Downloads.isReady(songs[0]) })
        Actions.toggleFavorite(songs[0])
        check("♥ — песня скачалась сразу", live(5.0, rest = 20) { Downloads.find(songs[0]) != null }, "${Downloads.find(songs[0])?.bytes} байт")
        check("Службу снаружи никто не останавливал", shadowOf(app as Application).nextStoppedService == null, "")
        val late = Robolectric.buildService(DownloadService::class.java).create().startCommand(0, 7).get()
        check("Служба опоздала: показала уведомление и закончила сама", shadowOf(late).lastForegroundNotification != null && shadowOf(late).stopSelfId == 7, "")

        val more = songs.drop(3).take(4)
        Downloads.add(more)
        val service = Robolectric.buildService(DownloadService::class.java).create().startCommand(0, 8).get()
        check("Песни качаются — служба работает", !shadowOf(service).isStoppedBySelf, "${Downloads.loading.value.size} в очереди")
        check("Четыре песни скачались", live(60.0, rest = 20) { more.all { Downloads.find(it)?.bytes == SoundStand.SIZE } }, "ошибки: ${Downloads.loading.value.mapNotNull { it.problem }}")
        check("Служба закончила", live(2.0) { shadowOf(service).stopSelfId == 8 }, "")
        Actions.toggleFavorite(songs[0])
        check("♥ снят — скачанное остаётся", Downloads.find(songs[0]) != null && !Library.isFavorite(songs[0]), "")
        Downloads.delete(more)
        check("Удаление", more.all { Downloads.find(it) == null })
        end()
    }
}

/** Настоящая станция: песни — из каталогов, ролики и звук — со стенда */
class RadioTest : PlayerTest() {
    private var numbers = 0
    /** На YouTube не ходим: у каждой песни свой выдуманный ролик */
    override fun everyMoment() { for (entry in state.queue) if (SoundFinder.known(entry.song) == null) SoundFinder.remember(entry.song, "radio%06d".format(numbers++), SoundStand.SECONDS) }
    private fun isOther(than: Song) = live(60.0, rest = 30) { state.song?.key != than.key && state.isPlaying && !state.isLoading && Playback.position > 500 }

    @Test
    fun radio() {
        val station = RadioStations.byContext("radio:rrupop")!!
        Playback.startRadio(station)
        check("Радио играет", live(30.0, rest = 50) { state.song != null } && isSounding(30.0), "$now, впереди ${state.upcoming.size}")
        val first = state.song ?: return end()

        // Впереди ничего нет, а на песню поставили 👎: ждём новые и продолжаем с них
        Playback.replaceUpcoming(emptyList(), station.context)
        Actions.dislike()
        println("👎 на последней: $now, впереди ${state.upcoming.size}")
        check("После 👎 на последней песне играет другая", isOther(first), "$now, впереди ${state.upcoming.size}")

        val second = state.song!!
        Playback.replaceUpcoming(emptyList(), station.context)
        Playback.next()
        println("«вперёд» на последней: $now, впереди ${state.upcoming.size}")
        check("«Вперёд» на последней песне — тоже", isOther(second), "$now, впереди ${state.upcoming.size}")

        val heard = mutableListOf<String>()
        repeat(30) { live(10.0, rest = 20) { state.waiting == null && !state.isLoading }; heard += state.song!!.key; Playback.next(); live(0.6) }
        check("30 раз «вперёд» — музыка не кончилась и не повторилась", heard.toSet().size == 30 && live(20.0, rest = 20) { state.isPlaying && state.waiting == null }, "$now, разных ${heard.toSet().size}, впереди ${state.upcoming.size}")
        end()
    }
}

/** Всё, что служба показала в шторке. Система замечает и то, что мелькнуло на миг */
@Implements(Service::class)
class Shade : ShadowService() {
    @Implementation(minSdk = 29)
    override fun startForeground(id: Int, notification: Notification, type: Int) {
        shown += notification
        super.startForeground(id, notification, type)
    }

    companion object { val shown = mutableListOf<Notification>() }
}

/**
 * Кнопки виджета и плитки шторки: музыку запускает служба, а не экран. Код — от Android 14: если уведомление плеера хоть на миг сменится простым,
 * эта система считает плеер закрытым и останавливает музыку
 */
@Config(sdk = [34], shadows = [Shade::class])
class ButtonTest : PlayerTest() {
    private val service = Robolectric.buildService(PlaybackService::class.java)
    /** По этим двум отметкам система отличает уведомление плеера от простого */
    private val Notification.isPlayers get() = extras.getString(Notification.EXTRA_TEMPLATE) == Notification.MediaStyle::class.java.name && extras.containsKey(Notification.EXTRA_MEDIA_SESSION)
    private val isPlayers get() = Shade.shown.isNotEmpty() && Shade.shown.all { it.isPlayers }
    /** На что можно нажать в шторке сейчас */
    private val buttons get() = Shade.shown.lastOrNull()?.actions?.size ?: 0
    private val look get() = "$now; в шторке: " + Shade.shown.joinToString(" → ") { "${it.extras.getCharSequence(Notification.EXTRA_TITLE)}${if (it.isPlayers) "" else " (простое!)"}, кнопок ${it.actions?.size ?: 0}" }
    private fun press(command: String) { Shade.shown.clear(); service.withIntent(PlaybackService.intent(app, command)).startCommand(0, 1) }

    private fun dismiss() {
        val calls = shadowOf(app as Application)
        while (calls.nextStartedService != null) Unit
        Shade.shown.last { it.deleteIntent != null }.deleteIntent.send()
        service.withIntent(calls.nextStartedService).startCommand(0, 2)
        live(0.5)
    }

    @Test
    fun buttons() {
        Library.addFavorites(songs)
        service.create()
        press(PlaybackService.FAVORITES)
        check("«Избранное»: в шторке сразу плеер", isPlayers, look)
        check("«Избранное» играет", isSounding() && isPlayers && buttons > 2, look)
        val first = state.song
        press(PlaybackService.NEXT)
        check("«Следующая»: плеер из шторки не пропадал", isPlayers, look)
        check("Играет следующая", isSounding() && state.song != first && isPlayers && buttons > 2, look)
        press(PlaybackService.PLAY)
        check("«Играть», когда уже играет: кнопки в шторке на месте", isPlayers && buttons > 2, look)
        Playback.pause()
        live(1.0)
        press(PlaybackService.PLAY)
        check("«Играть» после паузы", isPlayers && isSounding() && buttons > 2, look)

        // Плеер смахнули из шторки. Так же его закрывает и сама система, поэтому в журнале должно быть видно, почему музыка встала
        val last = state.song
        // Время здесь бежит быстрее настоящего: с середины песня успела бы кончиться
        Playback.seek(1_000)
        dismiss()
        check("Плеер смахнули из шторки — музыка остановилась, в журнале видно кто", !live(2.0) { state.isPlaying } && Journal.text.lines().last { it.isNotEmpty() }.contains("Стоп: "), look)
        press(PlaybackService.PLAY)
        check("«Играть» после этого — та же песня, плеер снова в шторке", isPlayers && isSounding() && buttons > 2 && state.song == last, look)
        press(PlaybackService.NEXT)
        val chosen = state.song
        dismiss()
        check("Смахнули, пока песня загружалась, — сама музыка не включится", !live(8.0) { state.isPlaying } && state.song == chosen, look)
        end()
    }
}
