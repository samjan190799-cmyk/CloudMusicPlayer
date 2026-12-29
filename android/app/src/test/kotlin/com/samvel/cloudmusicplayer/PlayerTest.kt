package com.samvel.cloudmusicplayer

import android.app.Application
import android.app.Notification
import android.app.Service
import android.net.ConnectivityManager
import android.os.Looper
import com.samvel.cloudmusicplayer.core.Library
import com.samvel.cloudmusicplayer.phone.Connection
import com.samvel.cloudmusicplayer.phone.Journal
import com.samvel.cloudmusicplayer.player.DownloadService
import com.samvel.cloudmusicplayer.player.Downloads
import com.samvel.cloudmusicplayer.player.Playback
import com.samvel.cloudmusicplayer.player.PlaybackService
import java.time.Duration
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements
import org.robolectric.shadows.ShadowService
import org.robolectric.shadows.ShadowToast

/**
 * Плеер без эмулятора: играет настоящий ExoPlayer, проверки — в `common/test`.
 * `./gradlew :app:testDebugUnitTest --tests '*QueueTest'`
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
abstract class PlayerTest : PlayerCases() {
    override fun idle(milliseconds: Long) = shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(milliseconds))

    /** Приложения на экране здесь нет — за него говорит система */
    override val said: String get() = ShadowToast.getTextOfLatestToast().orEmpty()

    override fun online(isOnline: Boolean) {
        // Первое обращение подписывает приложение на новости о связи
        Connection.isOnline.value
        val manager = app.getSystemService(ConnectivityManager::class.java)
        val network = manager.activeNetwork ?: return
        for (callback in shadowOf(manager).networkCallbacks.toList()) if (isOnline) callback.onAvailable(network) else callback.onLost(network)
    }
}

class QueueTest : PlayerTest() { @Test fun queue() = queueCase() }
class SleepTest : PlayerTest() { @Test fun sleep() = sleepCase() }
class AirTest : PlayerTest() { @Test fun air() = airCase() }
class RadioTest : PlayerTest() {
    override fun everyMoment() = inventVideos()
    @Test fun radio() = radioCase()
}

/** Скачивание и его служба: её создаёт система, поэтому здесь за систему — мы */
class DownloadTest : PlayerTest() {
    private lateinit var service: DownloadService

    @Test
    fun download() = downloadCase(
        one = {
            check("Службу снаружи никто не останавливал", shadowOf(app as Application).nextStoppedService == null, "")
            val late = Robolectric.buildService(DownloadService::class.java).create().startCommand(0, 7).get()
            check("Служба опоздала: показала уведомление и закончила сама", shadowOf(late).lastForegroundNotification != null && shadowOf(late).stopSelfId == 7, "")
        },
        many = {
            service = Robolectric.buildService(DownloadService::class.java).create().startCommand(0, 8).get()
            check("Песни качаются — служба работает", !shadowOf(service).isStoppedBySelf, "${Downloads.loading.value.size} в очереди")
        },
        done = { check("Служба закончила", live(2.0) { shadowOf(service).stopSelfId == 8 }, "") },
    )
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
        // Первая песня: приложение только запустилось, и занятой машине нужно больше времени
        check("«Избранное» играет", isSounding(60.0) && isPlayers && buttons > 2, look)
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
