package com.samvel.cloudmusicplayer.player

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.res.Configuration
import android.graphics.Bitmap
import android.os.Build
import android.os.Bundle
import android.util.SizeF
import android.view.View
import android.widget.RemoteViews
import com.samvel.cloudmusicplayer.MainActivity
import com.samvel.cloudmusicplayer.R
import com.samvel.cloudmusicplayer.app
import com.samvel.cloudmusicplayer.core.Library
import com.samvel.cloudmusicplayer.phone.CoverArt
import com.samvel.cloudmusicplayer.phone.drawnCover
import com.samvel.cloudmusicplayer.ui.Accent
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Плеер на главном экране телефона: обложка, ♥ и 👎, пауза и следующая песня. Музыка включается, не открывая приложение */
class PlayerWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) = refresh()
    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle) = refresh()

    companion object {
        private var job: Job? = null
        private var cover: Pair<String, Bitmap>? = null

        fun refresh() {
            val manager = AppWidgetManager.getInstance(app) ?: return
            val ids = manager.getAppWidgetIds(ComponentName(app, PlayerWidget::class.java))
            if (ids.isEmpty()) return
            job?.cancel()
            job = Playback.scope.launch {
                delay(50)
                val song = Playback.state.value.song
                val key = song?.let { "${it.id} ${it.cover}" }
                // Название и кнопки меняются сразу, обложка догоняет
                if (cover?.first != key) cover = null
                for (id in ids) manager.updateAppWidget(id, views(manager, id))
                if (song == null || cover != null) return@launch
                val picture = withContext(Dispatchers.IO) { CoverArt.rounded(CoverArt.load(song.cover, 300) ?: song.drawnCover.bitmap(300), 0.13f) }
                cover = Pair(key!!, picture)
                for (id in ids) manager.updateAppWidget(id, views(manager, id))
            }
        }

        private fun views(manager: AppWidgetManager, id: Int): RemoteViews {
            if (Build.VERSION.SDK_INT >= 31) return RemoteViews(
                mapOf(
                    SizeF(120f, 40f) to R.layout.widget_strip, SizeF(120f, 120f) to R.layout.widget_small,
                    SizeF(250f, 100f) to R.layout.widget_medium, SizeF(250f, 180f) to R.layout.widget_large,
                ).mapValues { fill(RemoteViews(app.packageName, it.value)) },
            )
            val options = manager.getAppWidgetOptions(id)
            val width = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH)
            val height = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT)
            val layout = when {
                height in 1 until 100 -> R.layout.widget_strip
                width in 1 until 230 -> R.layout.widget_small
                height >= 180 -> R.layout.widget_large
                else -> R.layout.widget_medium
            }
            return fill(RemoteViews(app.packageName, layout))
        }

        private fun fill(views: RemoteViews): RemoteViews = views.apply {
            val state = Playback.state.value
            val song = state.song
            val isLoading = state.isLoading || Playback.loading.value != null
            val isNight = app.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES
            val isFavorite = song != null && Library.isFavorite(song)
            setTextViewText(R.id.title, state.air ?: song?.title ?: app.getString(R.string.app_name))
            setTextViewText(R.id.artist, if (state.air != null) song?.title else song?.artist ?: app.getString(R.string.widget_empty))
            cover.let { if (it != null) setImageViewBitmap(R.id.cover, it.second) else setImageViewResource(R.id.cover, if (song == null) R.drawable.logo else R.drawable.widget_tile) }
            setViewVisibility(R.id.bars, if (state.isPlaying && !isLoading) View.VISIBLE else View.GONE)
            setImageViewResource(R.id.toggle_icon, if (state.isPlaying) R.drawable.ic_pause else R.drawable.ic_play)
            setContentDescription(R.id.toggle, app.getString(if (state.isPlaying) R.string.pause else R.string.play))
            setViewVisibility(R.id.toggle_icon, if (isLoading) View.INVISIBLE else View.VISIBLE)
            setViewVisibility(R.id.loading, if (isLoading) View.VISIBLE else View.GONE)
            color(R.id.circle, Accent.current.day, Accent.current.night, isNight)
            setImageViewResource(R.id.like, if (isFavorite) R.drawable.ic_heart_fill else R.drawable.ic_heart)
            setContentDescription(R.id.like, app.getString(if (isFavorite) R.string.remove_favorite else R.string.add_favorite))
            if (isFavorite) color(R.id.like, Accent.current.day, Accent.current.night, isNight) else color(R.id.like, app.getColor(R.color.widget_text), app.getColor(R.color.widget_text), isNight)
            // Ставить ♥ и 👎 пока нечему
            for (button in listOf(R.id.like, R.id.dislike, R.id.next)) setViewVisibility(button, if (song == null || (button == R.id.dislike && state.isLive)) View.INVISIBLE else View.VISIBLE)
            setOnClickPendingIntent(R.id.root, PendingIntent.getActivity(app, 0, MainActivity.openPlayer(app), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))
            setOnClickPendingIntent(R.id.toggle, if (state.isPlaying) quick(QuickReceiver.PAUSE) else music(PlaybackService.PLAY))
            setOnClickPendingIntent(R.id.next, music(PlaybackService.NEXT))
            setOnClickPendingIntent(R.id.like, quick(QuickReceiver.LIKE))
            setOnClickPendingIntent(R.id.dislike, quick(QuickReceiver.DISLIKE))
            setOnClickPendingIntent(R.id.wave, music(PlaybackService.WAVE))
            setOnClickPendingIntent(R.id.favorites, music(PlaybackService.FAVORITES))
        }

        private fun RemoteViews.color(view: Int, day: Int, night: Int, isNight: Boolean) {
            if (Build.VERSION.SDK_INT >= 31) setColorInt(view, "setColorFilter", day, night) else setInt(view, "setColorFilter", if (isNight) night else day)
        }

        private fun quick(action: String): PendingIntent = PendingIntent.getBroadcast(app, 0, QuickReceiver.intent(app, action), PendingIntent.FLAG_IMMUTABLE)
        private fun music(command: String): PendingIntent = PendingIntent.getForegroundService(app, 0, PlaybackService.intent(app, command), PendingIntent.FLAG_IMMUTABLE)
    }
}
