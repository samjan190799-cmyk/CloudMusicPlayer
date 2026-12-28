package com.samvel.cloudmusicplayer.player

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import com.samvel.cloudmusicplayer.MainActivity
import com.samvel.cloudmusicplayer.R
import com.samvel.cloudmusicplayer.core.Core
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * Пока песни скачиваются, система не останавливает приложение, а человек видит, сколько осталось.
 * Снаружи службу не останавливать: только что прозвучавшая песня берётся из временной памяти за миг, а если службу
 * остановить раньше, чем она показала уведомление, Android закроет приложение как сломанное
 */
class DownloadService : Service() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main + Core.safety)
    private var lastStart = 0

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(NotificationChannel(CHANNEL, getString(R.string.channel_downloads), NotificationManager.IMPORTANCE_LOW))
        scope.launch {
            while (true) {
                delay(700)
                if (Downloads.isOver) end() else runCatching { manager.notify(NOTIFICATION, notification()) }
            }
        }
    }

    /** С номером последнего запуска: если уже попросили скачать ещё, система службу не остановит */
    private fun end() = stopSelf(lastStart)

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // Шесть часов в сутки, отведённые системой на скачивание, могли кончиться — тогда качаем без уведомления
        runCatching { ServiceCompat.startForeground(this, NOTIFICATION, notification(), if (Build.VERSION.SDK_INT >= 29) ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC else 0) }
            .onFailure { Core.log("Скачивание: уведомление не показалось — ${it.message}") }
        lastStart = startId
        if (Downloads.isOver) end()
        return START_NOT_STICKY
    }

    private fun notification(): Notification {
        val tasks = Downloads.loading.value.filter { it.problem == null }
        val finished = Downloads.finishedCount
        val total = tasks.size + finished
        val progress = finished + tasks.sumOf { it.progress.toDouble() }
        val open = PendingIntent.getActivity(this, 1, MainActivity.openDownloads(this), PendingIntent.FLAG_IMMUTABLE)
        return NotificationCompat.Builder(this, CHANNEL).setSmallIcon(R.drawable.ic_download).setOngoing(true).setSilent(true).setContentIntent(open)
            .setContentTitle(if (total > 1) "Скачиваю: $finished из $total" else "Скачиваю песню")
            .setContentText(tasks.filter { it.isRunning }.joinToString { it.song.title })
            .setProgress(1000, if (total > 0) (progress / total * 1000).toInt() else 0, tasks.all { it.progress == 0f } && finished == 0)
            .build()
    }

    /** Android ограничивает такую службу шестью часами в сутки. Очередь сохранена и продолжится при следующем открытии */
    override fun onTimeout(startId: Int, type: Int) { stopSelf() }

    override fun onDestroy() {
        scope.cancel()
        super.onDestroy()
    }

    private companion object {
        const val CHANNEL = "downloads"
        const val NOTIFICATION = 1002
    }
}
