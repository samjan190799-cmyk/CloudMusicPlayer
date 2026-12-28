package com.samvel.cloudmusicplayer.player

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Bundle
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import androidx.media3.common.Player
import androidx.media3.session.CommandButton
import androidx.media3.session.DefaultMediaNotificationProvider
import androidx.media3.session.MediaButtonReceiver
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import androidx.media3.session.MediaStyleNotificationHelper
import androidx.media3.session.SessionCommand
import androidx.media3.session.SessionResult
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import com.samvel.cloudmusicplayer.MainActivity
import com.samvel.cloudmusicplayer.R
import com.samvel.cloudmusicplayer.core.Core
import com.samvel.cloudmusicplayer.core.Library
import com.samvel.cloudmusicplayer.core.RadioStations
import com.samvel.cloudmusicplayer.phone.CoverArt

/** Держит музыку, когда приложение свёрнуто или закрыто, и даёт кнопки шторке, экрану блокировки, часам и наушникам */
class PlaybackService : MediaSessionService() {
    private var session: MediaSession? = null

    override fun onCreate() {
        super.onCreate()
        active = this
        createChannel(this)
        setMediaNotificationProvider(
            DefaultMediaNotificationProvider.Builder(this).setNotificationId(NOTIFICATION).setChannelId(CHANNEL).setChannelName(R.string.channel_player).build()
                .apply { setSmallIcon(R.drawable.ic_status) },
        )
        val open = PendingIntent.getActivity(this, 0, MainActivity.openPlayer(this), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val created = MediaSession.Builder(this, Playback.player).setCallback(Buttons).setSessionActivity(open).setBitmapLoader(CoverArt).setMediaButtonPreferences(buttons()).build()
        session = created
        addSession(created)
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaSession? = session

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val action = intent?.action
        if (action != null && action.startsWith(PREFIX)) {
            // Нажали в виджете или в шторке: система ждёт уведомление сразу, а песни ещё подбираются
            runCatching { ServiceCompat.startForeground(this, NOTIFICATION, starting(), if (Build.VERSION.SDK_INT >= 29) ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK else 0) }
                .onFailure { Core.log("Плеер: уведомление не показалось — ${it.message}") }
            perform(action.removePrefix(PREFIX))
            // Музыка уже играет — в шторке снова она со своими кнопками, а не «Подбираю музыку…»
            if (isPlaybackOngoing && Playback.player.playWhenReady) triggerNotificationUpdate()
        }
        super.onStartCommand(intent, flags, startId)
        return START_NOT_STICKY
    }

    /**
     * Пока музыки нет, в шторке «Подбираю музыку…». Это тоже уведомление плеера: стоит простому хоть на миг появиться на его месте,
     * и Android 14 считает плеер закрытым — убирает его из шторки и останавливает музыку
     */
    private fun starting(): Notification = NotificationCompat.Builder(this, CHANNEL).setSmallIcon(R.drawable.ic_status)
        .setContentTitle(getString(R.string.starting_music)).setSilent(true).setOngoing(true)
        .apply { session?.let { setStyle(MediaStyleNotificationHelper.MediaStyle(it)) } }.build()

    override fun onTaskRemoved(rootIntent: Intent?) {
        // Приложение смахнули: музыка играет дальше, а на паузе держать службу незачем
        if (!Playback.state.value.isPlaying) pauseAllPlayersAndStopSelf()
    }

    override fun onDestroy() {
        active = null
        session?.release()
        session = null
        super.onDestroy()
    }

    /** ♥ и 👎 в шторке */
    private object Buttons : MediaSession.Callback {
        override fun onConnect(session: MediaSession, controller: MediaSession.ControllerInfo): MediaSession.ConnectionResult =
            MediaSession.ConnectionResult.AcceptedResultBuilder(session, controller)
                .setAvailableSessionCommands(MediaSession.ConnectionResult.DEFAULT_SESSION_COMMANDS.buildUpon().add(like).add(dislike).build())
                // Порядок и повтор меняются в самом приложении: там это наша очередь
                .setAvailablePlayerCommands(MediaSession.ConnectionResult.DEFAULT_PLAYER_COMMANDS.buildUpon().remove(Player.COMMAND_SET_SHUFFLE_MODE).build())
                .setMediaButtonPreferences(buttons()).build()

        override fun onCustomCommand(session: MediaSession, controller: MediaSession.ControllerInfo, command: SessionCommand, args: Bundle): ListenableFuture<SessionResult> {
            when (command.customAction) {
                like.customAction -> Actions.toggleFavorite()
                dislike.customAction -> Actions.dislike()
            }
            return Futures.immediateFuture(SessionResult(SessionResult.RESULT_SUCCESS))
        }
    }

    companion object {
        private const val PREFIX = "com.samvel.cloudmusicplayer.do."
        private const val CHANNEL = "player"
        private const val NOTIFICATION = 1001
        private val like = SessionCommand("like", Bundle.EMPTY)
        private val dislike = SessionCommand("dislike", Bundle.EMPTY)
        private var active: PlaybackService? = null

        const val WAVE = "wave"
        const val FAVORITES = "favorites"
        const val PLAY = "play"
        const val NEXT = "next"
        const val RADIO = "radio:"

        private fun buttons(): List<CommandButton> {
            val song = Playback.state.value.song
            val isFavorite = song != null && Library.isFavorite(song)
            return listOf(
                CommandButton.Builder(CommandButton.ICON_THUMB_DOWN_UNFILLED).setDisplayName("Не нравится").setSessionCommand(dislike)
                    .setSlots(CommandButton.SLOT_BACK_SECONDARY, CommandButton.SLOT_OVERFLOW).build(),
                CommandButton.Builder(if (isFavorite) CommandButton.ICON_HEART_FILLED else CommandButton.ICON_HEART_UNFILLED)
                    .setDisplayName(if (isFavorite) "Убрать из избранного" else "В избранное").setSessionCommand(like)
                    .setSlots(CommandButton.SLOT_FORWARD_SECONDARY, CommandButton.SLOT_OVERFLOW).build(),
            )
        }

        fun refreshButtons() { active?.session?.setMediaButtonPreferences(buttons()) }

        private fun createChannel(context: Context) {
            val channel = NotificationChannel(CHANNEL, context.getString(R.string.channel_player), NotificationManager.IMPORTANCE_LOW)
            context.getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
        }

        /** Начать музыку можно и из закрытого приложения: `command` — WAVE, FAVORITES, PLAY, NEXT или RADIO с номером станции */
        fun intent(context: Context, command: String) = Intent(context, PlaybackService::class.java).setAction(PREFIX + command)

        fun start(context: Context, command: String) = ContextCompat.startForegroundService(context, intent(context, command))

        private fun perform(command: String) {
            Core.log("Кнопка: $command")
            val state = Playback.state.value
            when {
                command == WAVE -> if (state.context != "wave" || !state.isPlaying) Playback.startWave()
                command == FAVORITES -> Actions.playFavorites()
                command == NEXT -> Playback.next()
                command == PLAY -> if (state.song == null) Playback.startWave() else if (!state.isPlaying) Playback.toggle()
                command.startsWith(RADIO) -> RadioStations.byContext(command)?.let { if (state.context != it.context || !state.isPlaying) Playback.startRadio(it) }
            }
            if (Playback.loading.value == null && !Playback.state.value.isPlaying) release()
        }

        /** Включить ничего не вышло — «Подбираю музыку…» больше не нужно: в шторке снова песня, которая стояла на паузе, а не было её — ничего */
        fun release() {
            val service = active ?: return
            if (Playback.state.value.isPlaying || Playback.player.playWhenReady) return
            if (Playback.state.value.song != null && service.isPlaybackOngoing) service.triggerNotificationUpdate()
            else ServiceCompat.stopForeground(service, ServiceCompat.STOP_FOREGROUND_REMOVE)
        }

        /** Кто сейчас командует плеером не из приложения: шторка, наушники, часы, сама система. Без этого в журнале не видно, почему музыка встала */
        val commander: String? get() = active?.session?.controllerForCurrentRequest?.packageName
    }
}

/** «Играть» на наушниках или в машине, когда приложение уже закрыто: продолжается последняя очередь. Продолжать нечего — службу не будим */
class HeadsetButton : MediaButtonReceiver() {
    override fun shouldStartForegroundService(context: Context, intent: Intent): Boolean = Playback.state.value.song != null
}

/** Кнопки виджета и шторки, которым музыку запускать не нужно: ♥, 👎 и пауза */
class QuickReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        Core.log("Кнопка: ${intent.action}")
        when (intent.action) {
            LIKE -> Actions.toggleFavorite()
            DISLIKE -> Actions.dislike()
            PAUSE -> Playback.pause()
        }
    }

    companion object {
        const val LIKE = "like"
        const val DISLIKE = "dislike"
        const val PAUSE = "pause"
        /** Человек нажал и ждёт: без этой отметки система может придержать нажатие, пока приложение в фоне */
        fun intent(context: Context, action: String) = Intent(context, QuickReceiver::class.java).setAction(action).addFlags(Intent.FLAG_RECEIVER_FOREGROUND)
    }
}
